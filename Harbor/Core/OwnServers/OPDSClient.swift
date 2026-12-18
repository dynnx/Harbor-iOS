import Foundation

/// Any OPDS catalog, by its feed address. Books go to the book reader; comics open in the manga reader, page by page
/// when the server can stream them and as a whole .cbz when it can't.
actor OPDSClient: MangaSourceClient, BookCatalog, OwnServerFiles {
    nonisolated let serverId: String
    private let http: OwnServerHTTP
    private let feedURL: URL
    private let headers: [String: String]
    /// Long random parts of the feed address: somebody's key. They are swapped out of everything that gets saved.
    private let keys: [String]
    private var root: (at: Date, feed: OPDSFeed)?
    private var nextPages: [String: URL] = [:]
    private let cacheFolder: URL

    init(serverId: String, feed: URL, username: String?, secret: OwnServerSecret, cache: URL) {
        self.serverId = serverId
        feedURL = feed
        http = OwnServerHTTP(base: feed)
        headers = username.map { ["Authorization": OwnServerHTTP.basic($0, secret.password ?? "")] } ?? [:]
        let parts = feed.path.split(separator: "/").map(String.init) + (URLComponents(url: feed, resolvingAgainstBaseURL: false)?.queryItems ?? []).compactMap(\.value)
        keys = parts.filter { $0.count >= 16 && $0.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil && $0.contains(where: \.isNumber) }
        cacheFolder = cache
    }

    // MARK: Addresses

    /// What is saved: the address without the server or its key.
    private func pack(_ url: URL) -> String { pack(text: url.absoluteString) }
    private func pack(text: String) -> String {
        var s = text
        let origin = OwnServerHTTP.origin(http.base)
        if s.lowercased().hasPrefix(origin) { s = String(s.dropFirst(origin.count)) }
        for (i, key) in keys.enumerated() { s = s.replacingOccurrences(of: key, with: "{k\(i)}") }
        return s
    }
    private func unpack(_ s: String) -> URL? {
        var t = s
        for (i, key) in keys.enumerated() { t = t.replacingOccurrences(of: "{k\(i)}", with: key) }
        if t.hasPrefix("/") { t = OwnServerHTTP.origin(http.base) + t }
        return OPDSFeed.resolve(t, feedURL)
    }

    // MARK: Feeds

    private func load(_ url: URL) async throws -> OPDSFeed {
        let r = try await http.send(url, headers: headers.merging(["Accept": "application/opds+json;q=0.9, application/atom+xml, application/xml;q=0.8, */*;q=0.5"]) { _, b in b })
        guard (200..<300).contains(r.http.statusCode) else { throw OwnServerError.status(r.http.statusCode) }
        guard let feed = OPDSFeed.parse(r.data, type: r.http.value(forHTTPHeaderField: "Content-Type"), at: r.http.url ?? url) else { throw OwnServerError.wrongServer(.opds) }
        return feed
    }

    private func start(refresh: Bool = false) async throws -> OPDSFeed {
        if !refresh, let root, Date().timeIntervalSince(root.at) < 600 { return root.feed }
        let feed = try await load(feedURL)
        root = (Date(), feed)
        return feed
    }

    func test() async throws -> (name: String?, summary: String) {
        let feed = try await start(refresh: true)
        let shelves = feed.entries.filter { $0.folder != nil }.count, books = feed.entries.filter(\.isPublication).count
        let parts = [shelves > 0 ? (shelves == 1 ? "1 section" : "\(shelves) sections") : nil, books > 0 ? (books == 1 ? "1 title" : "\(books) titles") : nil].compactMap { $0 }
        return (feed.title.nilIfEmpty, parts.isEmpty ? "The feed is empty" : parts.joined(separator: ", "))
    }

    private func find(_ query: String) async throws -> OPDSFeed? {
        guard let link = try await start().search else { return nil }
        var template = link.template, base = feedURL
        if link.type.contains("opensearchdescription") || (!template.contains("{") && !link.type.contains("atom")) {
            let r = try await http.send(link.href, headers: headers.merging(["Accept": "application/opensearchdescription+xml, */*"]) { _, b in b })
            guard (200..<300).contains(r.http.statusCode), let t = OpenSearchReader.template(r.data) else { return nil }
            template = t; base = link.href
        }
        guard let url = OPDSFeed.resolve(OPDSFeed.fill(template, query: query), base) else { return nil }
        return try await load(url)
    }

    private func cover(_ e: OPDSFeed.Entry) -> String? {
        guard let url = e.cover else { return nil }
        // Some feeds carry small pictures inside the feed itself.
        if url.scheme == "data" { return url.absoluteString.count < 60_000 ? url.absoluteString : nil }
        return http.own(url).map { OwnServerImage.url(serverId, pack($0)) }
    }

    // MARK: Manga

    /// What it takes to open a comic, small enough to live in its id.
    private struct Comic: Codable {
        /// Address template and number of pages to stream.
        var s: String?; var c: Int?
        /// A whole file.
        var z: String?
        /// A list of pages.
        var m: String?
        var key: String {
            let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return OwnServerImage.encode((try? e.encode(self)) ?? Data())
        }
        init?(key: String) {
            guard let d = OwnServerImage.data(key), let c = try? JSONDecoder().decode(Comic.self, from: d) else { return nil }
            self = c
        }
        init(s: String? = nil, c: Int? = nil, z: String? = nil, m: String? = nil) { self.s = s; self.c = c; self.z = z; self.m = m }
    }

    private func comic(_ e: OPDSFeed.Entry) -> Comic? {
        if let l = e.stream, let count = l.count, http.own(l.href) != nil {
            return Comic(s: pack(text: l.href.absoluteString.replacingOccurrences(of: "%7B", with: "{").replacingOccurrences(of: "%7D", with: "}")), c: count)
        }
        if let l = e.pageManifest, http.own(l.href) != nil { return Comic(m: pack(l.href)) }
        if e.epub == nil, let l = e.comicFile, http.own(l.href) != nil { return Comic(z: pack(l.href)) }
        return nil
    }

    /// Ids: "<server>~s<address>" is a shelf whose comics are its chapters, "<server>~p<comic>" a comic by itself.
    private func summaries(_ feed: OPDSFeed) -> [MangaSummary] {
        feed.entries.compactMap { e in
            var m: MangaSummary
            if let comic = comic(e) { m = MangaSummary(id: "\(serverId)~p\(comic.key)", title: e.title) }
            else if let url = e.folder.flatMap(http.own) { m = MangaSummary(id: "\(serverId)~s\(OwnServerImage.encode(pack(url)))", title: e.title) }
            else { return nil }
            m.serverId = serverId
            m.cover = cover(e)
            m.author = e.author
            m.description = e.summary
            return m
        }
    }

    func tags() async throws -> [MangaTag] {
        try await start().entries.compactMap { e in
            e.folder.flatMap(http.own).map { MangaTag(id: "feed:" + OwnServerImage.encode(pack($0)), name: e.title, group: "Sections") }
        }
    }

    func browse(_ sourceId: String, _ kind: SuwayomiClient.Kind, offset: Int, query: String) async throws -> [MangaSummary] {
        let key = sourceId + "\u{1}" + query
        let feed: OPDSFeed
        if offset > 0 {
            guard let next = nextPages[key] else { return [] }
            feed = try await load(next)
        } else if !query.isEmpty {
            guard let found = try await find(query) else { throw OwnServerError(kind: .unsupported, message: "This feed has no search.") }
            feed = found
        } else if sourceId.hasPrefix("feed:"), let url = OwnServerImage.decode(String(sourceId.dropFirst(5))).flatMap(unpack) {
            feed = try await load(url)
        } else {
            feed = try await start()
        }
        nextPages[key] = feed.next.flatMap(http.own)
        return summaries(feed)
    }

    func mergedPopular(refresh: Bool) async throws -> [MangaSummary] {
        let feed = try await start(refresh: refresh)
        if feed.entries.contains(where: \.isComic) { return try await browse("", .popular, offset: 0, query: "") }
        // The front page is usually a list of sections; the series are one level down.
        let sections = feed.entries.filter { $0.folder != nil }
        let pick = ["series", "all", "latest", "recent", "new"].lazy.compactMap { word in sections.first { $0.title.lowercased().contains(word) } }.first ?? sections.first
        guard let url = pick?.folder.flatMap(http.own) else { return summaries(feed) }
        return summaries(try await load(url))
    }
    func categoryManga(_ tagId: String, query: String) async throws -> [MangaSummary] { [] }

    func searchEverySource(_ query: String, onChunk: @escaping @Sendable ([MangaSummary]) async -> Void) async throws {
        if let feed = try await find(query) { await onChunk(summaries(feed)) }
    }

    func detail(_ id: String) async throws -> MangaSummary? { nil }

    func chapters(_ id: String, refresh: Bool) async throws -> [MangaChapter] {
        guard let p = SuwayomiID.decodeManga(id) else { return [] }
        let key = String(p.mangaId.dropFirst())
        if p.mangaId.hasPrefix("p") {
            return [MangaChapter(id: SuwayomiID.chapter(serverId, p.mangaId, "1"), chapter: nil, title: "Read", pages: Comic(key: key)?.c ?? 0, language: "")]
        }
        guard let url = OwnServerImage.decode(key).flatMap(unpack) else { return [] }
        let top = try await entries(url)
        var out = chapters(top, of: p.mangaId, group: nil)
        if out.isEmpty {
            // A shelf of shelves: each one's comics, under its name.
            for e in top.prefix(40) {
                guard let inner = e.folder.flatMap(http.own), let list = try? await entries(inner, pages: 3) else { continue }
                out += chapters(list, of: p.mangaId, group: e.title)
            }
        }
        return out
    }

    private func entries(_ url: URL, pages: Int = 12) async throws -> [OPDSFeed.Entry] {
        var out: [OPDSFeed.Entry] = [], next: URL? = url, seen = Set<URL>()
        for _ in 0..<pages {
            guard let at = next, seen.insert(at).inserted else { break }
            let feed = try await load(at)
            out += feed.entries
            next = feed.next.flatMap(http.own)
        }
        return out
    }

    private func chapters(_ entries: [OPDSFeed.Entry], of manga: String, group: String?) -> [MangaChapter] {
        entries.compactMap { e in
            guard let comic = comic(e) else { return nil }
            let number = Self.number(in: e.title)
            var c = MangaChapter(id: SuwayomiID.chapter(serverId, manga, comic.key), chapter: number, title: e.title, pages: comic.c ?? 0, language: "", group: group)
            if let last = e.stream?.lastRead, let count = comic.c, last > 0 {
                c.serverRead = last >= count
                if !c.serverRead { c.serverPage = last }
            }
            return c
        }
    }

    /// "Series #12", "c012", "Chapter 3.5", "Vol. 2"; nil when the title has no clear number.
    static func number(in title: String) -> String? {
        for pattern in ["(?:chapter|chap|ch|c|#|issue)\\.?\\s*0*(\\d+(?:\\.\\d+)?)\\b", "^0*(\\d+(?:\\.\\d+)?)\\b", "\\b0*(\\d+(?:\\.\\d+)?)\\s*$"] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = re.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)), let r = Range(m.range(at: 1), in: title) else { continue }
            return String(title[r])
        }
        return nil
    }

    func pageUrls(_ chapterId: String) async throws -> [String] {
        guard let p = SuwayomiID.decodeChapter(chapterId), let comic = Comic(key: p.mangaId.hasPrefix("p") ? String(p.mangaId.dropFirst()) : p.key) else { return [] }
        if let template = comic.s, let count = comic.c, count < 20_000 {
            return (0..<count).map { n in
                OwnServerImage.url(serverId, template.replacingOccurrences(of: "{pageNumber}", with: String(n)).replacingOccurrences(of: "{maxWidth}", with: "1600"))
            }
        }
        if let m = comic.m, let url = unpack(m) {
            let r = try await http.send(url, headers: headers)
            guard (200..<300).contains(r.http.statusCode) else { throw OwnServerError.status(r.http.statusCode) }
            let manifest = J.object(try? JSONSerialization.jsonObject(with: r.data))
            return J.list(manifest["readingOrder"]).compactMap { l in
                J.text(l["href"]).flatMap { OPDSFeed.resolve($0, r.http.url ?? url) }.flatMap(http.own).map { OwnServerImage.url(serverId, pack($0)) }
            }
        }
        guard let z = comic.z, let url = unpack(z) else { throw OwnServerError.missing }
        return try await unzip(url, as: z)
    }

    /// Downloads a .cbz into the cache and lays its pages out as files. The last few stay for going back.
    private func unzip(_ url: URL, as name: String) async throws -> [String] {
        let files = FileManager.default
        let folder = cacheFolder.appendingPathComponent(ZipArchive.stableName(serverId + name), isDirectory: true)
        func pages() -> [String]? {
            guard files.fileExists(atPath: folder.appendingPathComponent("done").path),
                  let names = try? files.contentsOfDirectory(atPath: folder.path).filter({ $0.hasPrefix("p") }).sorted(), !names.isEmpty else { return nil }
            return names.map { folder.appendingPathComponent($0).absoluteString }
        }
        if let ready = pages() {
            try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
            return ready
        }
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("book.zip")
        defer { try? files.removeItem(at: file) }
        try await http.download(url, headers: headers, to: file)
        guard let zip = ZipArchive(file: file) else { throw OwnServerError(kind: .unsupported, message: "This comic isn't a .cbz file, so it can't be opened here.") }
        let images = zip.names.filter(ZipArchive.isPicture).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for (i, name) in images.prefix(5000).enumerated() {
            try Task.checkCancellation()
            guard let data = zip.data(name, limit: 80 << 20) else { continue }
            try data.write(to: folder.appendingPathComponent(String(format: "p%05d.", i) + (name as NSString).pathExtension.lowercased()))
        }
        files.createFile(atPath: folder.appendingPathComponent("done").path, contents: nil)
        guard let ready = pages() else { throw OwnServerError(kind: .unsupported, message: "There are no pages in this file.") }
        trim(keeping: 6)
        return ready
    }

    private func trim(keeping count: Int) {
        let files = FileManager.default
        guard let all = try? files.contentsOfDirectory(at: cacheFolder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let when = { (u: URL) in (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for old in all.sorted(by: { when($0) > when($1) }).dropFirst(count) { try? files.removeItem(at: old) }
    }

    /// OPDS has no way to hand progress back; servers that stream pages keep track themselves.
    @discardableResult
    func pushProgress(chapterId: String, page: Int, totalPages: Int, completed: Bool?) async -> Bool { false }
    func setLibrary(_ id: String, inLibrary: Bool) async throws {}

    func file(_ path: String) async throws -> Data {
        let r = try await http.send(unpack(path), headers: headers.merging(["Accept": "image/*,*/*"]) { _, b in b }, timeout: 60)
        guard (200..<300).contains(r.http.statusCode) else { throw OwnServerError.status(r.http.statusCode) }
        return r.data
    }

    // MARK: Books

    private func page(_ feed: OPDSFeed) -> BookPage {
        var out = BookPage()
        for e in feed.entries {
            if let epub = e.epub, http.own(epub.href) != nil {
                out.books.append(BookItem(id: "\(serverId)~\(ZipArchive.stableName(pack(epub.href)))", serverId: serverId, title: e.title, author: e.author,
                                          about: e.summary, cover: cover(e), file: pack(epub.href)))
            } else if let url = e.folder.flatMap(http.own) {
                out.folders.append(BookFolder(id: pack(url), title: e.title, detail: e.summary.map { String($0.prefix(90)) }, cover: cover(e)))
            }
        }
        out.next = feed.next.flatMap(http.own).map { pack($0) }
        return out
    }

    func open(_ folder: BookFolder?, next: String?) async throws -> BookPage {
        guard let id = next ?? folder?.id else { return page(try await start()) }
        guard let url = unpack(id) else { throw OwnServerError.missing }
        return page(try await load(url))
    }

    func searchBooks(_ query: String) async throws -> [BookItem] {
        guard let feed = try await find(query) else { throw OwnServerError(kind: .unsupported, message: "This feed has no search.") }
        return page(feed).books
    }

    func download(_ book: BookItem, to file: URL) async throws {
        try await http.download(unpack(book.file), headers: headers, to: file)
    }
}
