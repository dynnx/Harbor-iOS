import Foundation

/// A line in a book's contents.
struct BookEntry: Identifiable, Hashable, Sendable {
    var id: Int
    var title: String
    var level = 0
    var part: Int
    var anchor: String?
}

/// What the reader needs to know of a book, whatever it is made of.
protocol BookText: Sendable {
    /// Parts are read one after another, each on a page of its own.
    var parts: Int { get }
    var contents: [BookEntry] { get }
    /// Safe HTML for a part, and a heading when the part has none of its own.
    func body(_ part: Int) async throws -> (html: String, title: String?)
    func picture(_ path: String) async -> (data: Data, type: String)?
    /// The place in terms of this book's parts, for one that came from a server or an older chapter list.
    func part(of place: BookPlace) -> Int
    func href(_ part: Int) -> String?
}

extension BookText {
    func entry(at part: Int) -> BookEntry? { contents.first { $0.part == part } ?? contents.last { $0.part < part } }
}

struct EpubText: BookText {
    let book: EpubBook
    let contents: [BookEntry]
    init(_ book: EpubBook) {
        self.book = book
        contents = book.chapters.enumerated().map { i, c in BookEntry(id: i, title: c.title, level: c.level, part: c.part, anchor: c.anchor) }
    }
    var parts: Int { book.parts.count }
    func body(_ part: Int) async throws -> (html: String, title: String?) { (book.html(part: part, scheme: BookPaper.scheme), nil) }
    func picture(_ path: String) -> (data: Data, type: String)? { book.picture(path) }
    func part(of place: BookPlace) -> Int { place.href.flatMap(book.partIndex) ?? (book.parts.indices.contains(place.part) ? place.part : 0) }
    func href(_ part: Int) -> String? { book.parts.indices.contains(part) ? book.parts[part].href : nil }
}

/// A novel from a `NovelSource`: one chapter is one part.
actor NovelText: BookText {
    nonisolated let contents: [BookEntry]
    nonisolated let chapters: [NovelChapter]
    private let source: any NovelSource
    private let novel: NovelSummary
    private var fetched: [Int: Task<NovelContent, Error>] = [:]

    init(source: any NovelSource, novel: NovelSummary, chapters: [NovelChapter]) {
        self.source = source
        self.novel = novel
        self.chapters = chapters
        contents = chapters.enumerated().map { i, c in BookEntry(id: i, title: c.title, part: i) }
    }

    nonisolated var parts: Int { chapters.count }
    nonisolated func part(of place: BookPlace) -> Int {
        place.href.flatMap { key in chapters.firstIndex { $0.key == key } } ?? (chapters.indices.contains(place.part) ? place.part : 0)
    }
    nonisolated func href(_ part: Int) -> String? { chapters.indices.contains(part) ? chapters[part].key : nil }

    func body(_ part: Int) async throws -> (html: String, title: String?) {
        let content = try await content(part)
        // The next chapter is fetched while this one is read; only a few are kept.
        if chapters.indices.contains(part + 1) { _ = fetch(part + 1) }
        for key in fetched.keys where abs(key - part) > 2 { fetched[key] = nil }
        let html = Self.page(content, part: part)
        // Most chapters repeat their own name at the top; only the others get a heading.
        let start = BookHTML.plainText(String(html.prefix(1500))).lowercased(), name = chapters[part].title
        return (html.isEmpty ? "<p>This chapter is empty.</p>" : html, start.contains(name.lowercased()) ? nil : name)
    }

    static func page(_ content: NovelContent, part: Int) -> String {
        switch content {
        case .text(let t): BookHTML.paragraphs(t)
        case .html(let h): BookHTML.clean(h, picture: { picturePath($0, part: part).map { "\(BookPaper.scheme)://book/\($0)" } }).html
        }
    }

    /// A web picture as "12/<its address in base64>": the chapter it is in, and what to ask the source for.
    static func picturePath(_ address: String, part: Int) -> String? {
        guard let scheme = URL(string: address)?.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return "\(part)/" + SeanimeMangaClient.encode(address)
    }
    func picture(_ path: String) async -> (data: Data, type: String)? {
        let bits = path.split(separator: "/")
        guard bits.count == 2, let part = Int(bits[0]), chapters.indices.contains(part), let address = SeanimeMangaClient.decode(String(bits[1])),
              let data = await source.picture(address, in: chapters[part]), let type = EpubBook.pictureType(data) else { return nil }
        return (data, type)
    }

    private func fetch(_ part: Int) -> Task<NovelContent, Error> {
        if let t = fetched[part] { return t }
        let source = source, novel = novel, chapter = chapters[part]
        let t = Task { try await source.content(chapter, of: novel) }
        fetched[part] = t
        return t
    }

    private func content(_ part: Int) async throws -> NovelContent {
        guard chapters.indices.contains(part) else { throw OwnServerError.missing }
        do { return try await fetch(part).value } catch { fetched[part] = nil; throw error }
    }
}
