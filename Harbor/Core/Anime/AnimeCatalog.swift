import Foundation

/// One rail of the Anime room, backed by MyAnimeList or AniList. No API key is involved.
/// Same rails and order as the Apple TV app (HarborTV `AnimeRail`).
struct AnimeRail: Hashable, Identifiable {
    /// Rails of one pool don't repeat a franchise among themselves.
    enum Pool: String, Hashable { case general, era, genre }

    enum Query: Hashable {
        /// A MyAnimeList list: path plus query parameters.
        case mal(String, [String: String])
        case hiddenGems
        case anilist(sort: String, count: Int)
    }

    var id: String
    var title: String
    var query: Query
    var ranked = false
    var pool: Pool = .general

    var isPaged: Bool { if case .anilist = query { false } else { true } }

    private static func yearsAgo(_ years: Int) -> String {
        "\(Calendar(identifier: .gregorian).component(.year, from: Date()) - years)-01-01"
    }
    private static func top(_ id: String, _ title: String, _ params: [String: String], ranked: Bool = false) -> AnimeRail {
        AnimeRail(id: id, title: title, query: .mal("/top/anime", params), ranked: ranked)
    }
    private static func best(_ id: String, _ title: String, _ params: [String: String], pool: Pool = .general) -> AnimeRail {
        AnimeRail(id: id, title: title, query: .mal("/anime", params.merging(["order_by": "score", "sort": "desc"]) { a, _ in a }), pool: pool)
    }
    private static func genre(_ id: String, _ title: String, _ genre: Int) -> AnimeRail {
        best(id, title, ["genres": "\(genre)", "min_score": "7"], pool: .genre)
    }
    private static func era(_ id: String, _ title: String, _ start: String, _ end: String) -> AnimeRail {
        best(id, title, ["start_date": start, "end_date": end, "min_score": "7.5"], pool: .era)
    }

    static let all: [AnimeRail] = [
        top("top-airing", "Top 10 Airing Now", ["filter": "airing"], ranked: true),
        AnimeRail(id: "airing", title: "Airing Now", query: .mal("/seasons/now", [:])),
        AnimeRail(id: "anilist-trending", title: "Trending on AniList", query: .anilist(sort: "TRENDING_DESC", count: 40)),
        top("top-tv", "Top 10 Series on MyAnimeList", ["type": "tv"], ranked: true),
        AnimeRail(id: "upcoming", title: "Upcoming Season", query: .mal("/seasons/upcoming", [:])),
        AnimeRail(id: "anilist-top", title: "Top 100 on AniList", query: .anilist(sort: "SCORE_DESC", count: 100)),
        top("top-movies", "Top Movies on MyAnimeList", ["type": "movie"]),
        top("popular", "Most Popular", ["filter": "bypopularity"]),
        top("all-time", "Top Rated", [:]),
        AnimeRail(id: "gems", title: "Hidden Gems", query: .hiddenGems),
        best("recent-best", "Best of the Last Few Years", ["type": "tv", "start_date": yearsAgo(3), "min_score": "8"]),
        AnimeRail(id: "new-movies", title: "New Anime Movies",
                  query: .mal("/anime", ["type": "movie", "start_date": yearsAgo(3), "status": "complete", "order_by": "members", "sort": "desc"])),
        best("ghibli", "Studio Ghibli", ["producers": "21"]),
        era("era-2020s", "2020s Hits", "2020-01-01", "2029-12-31"),
        era("era-2010s", "2010s Classics", "2010-01-01", "2019-12-31"),
        era("era-2000s", "2000s Era", "2000-01-01", "2009-12-31"),
        era("era-1990s", "Foundation Years (90s)", "1990-01-01", "1999-12-31"),
        era("era-classics", "Classics (80s and Earlier)", "1960-01-01", "1989-12-31"),
        best("shounen", "Shounen Hits", ["genres": "27", "type": "tv", "min_score": "7.5"], pool: .genre),
        best("seinen", "Seinen", ["genres": "42", "type": "tv", "min_score": "7.5"], pool: .genre),
        best("shoujo", "Shoujo", ["genres": "25", "type": "tv", "min_score": "7.3"], pool: .genre),
        genre("genre-action", "Action & Adventure", 1),
        genre("genre-romance", "Romance", 22),
        genre("genre-slice", "Slice of Life", 36),
        genre("genre-comedy", "Comedy", 4),
        genre("genre-fantasy", "Fantasy", 10),
        genre("genre-scifi", "Sci-Fi", 24),
        genre("genre-mecha", "Mecha", 18),
        genre("genre-drama", "Drama", 8),
        genre("genre-psych", "Psychological", 40),
        genre("genre-mystery", "Mystery", 7),
        genre("genre-thriller", "Thriller", 41),
        genre("genre-horror", "Horror & Supernatural", 14),
        genre("genre-adventure", "Adventure", 2),
        genre("genre-sports", "Sports", 30),
        genre("genre-music", "Music", 19),
        best("movies-fantasy", "Fantasy Movies", ["type": "movie", "genres": "10", "min_score": "7"]),
        best("movies-scifi", "Sci-Fi Movies", ["type": "movie", "genres": "24", "min_score": "7"]),
        best("movies-romance", "Romance Movies", ["type": "movie", "genres": "22", "min_score": "7"]),
        AnimeRail(id: "kids", title: "Family & Kids", query: .mal("/anime", ["genres": "15", "order_by": "members", "sort": "desc"])),
    ]
}

/// Loads rail pages. Titles carry "kitsu:<id>" ids (what anime stream addons index by) when the entry is mapped,
/// else "mal:<id>" / "anilist:<id>", which the Kitsu title lookup in `AddonStore.meta` also understands.
enum AnimeCatalog {
    static let maxPages = 8
    private static let cacheTTL: TimeInterval = 6 * 3600

    static func load(_ rail: AnimeRail, page: Int = 1) async throws -> [MetaItem] {
        let hideAdult = await AppSettings.shared.hideAdult
        let key = "\(rail.id)-\(page)-\(hideAdult ? "sfw" : "all")"
        if let hit = AnimeDiskCache.load([MetaItem].self, key, maxAge: cacheTTL) { return hit }
        do {
            let items: [MetaItem]
            switch rail.query {
            case .mal(let path, var params):
                if hideAdult || path == "/anime" { params["sfw"] = "true" }
                params["page"] = "\(page)"
                items = await metas(try await MALTransport.shared.list(path, params), hideAdult: hideAdult)
            case .hiddenGems: items = await metas(try await hiddenGems(page: page), hideAdult: hideAdult)
            case .anilist(let sort, let count): items = page == 1 ? try await AniListCharts.browse(sort: sort, count: count) : []
            }
            if !items.isEmpty { AnimeDiskCache.save(items, key) }
            return items
        } catch {
            // Both mirrors down: yesterday's list beats an empty row.
            if let stale = AnimeDiskCache.load([MetaItem].self, key, maxAge: 30 * 86_400) { return stale }
            throw error
        }
    }

    /// Well scored series few people have seen: under 350k members, at least 4k scores, no sequels.
    private static func hiddenGems(page: Int) async throws -> [MALAnime] {
        var rows: [MALAnime] = []
        for p in [page * 2 - 1, page * 2] {
            rows += try await MALTransport.shared.list("/anime", ["order_by": "members", "sort": "asc", "min_score": "7.8",
                                                                  "sfw": "true", "type": "tv", "page": "\(p)"])
        }
        return rows.filter { ($0.members ?? 0) <= 350_000 && ($0.scored_by ?? 0) >= 4_000 && !AnimeText.isSequel($0.bestTitle) }
            .sorted { ($0.score ?? 0) > ($1.score ?? 0) }
    }

    /// One card per franchise (its earliest entry in the page), in list order.
    private static func metas(_ source: [MALAnime], hideAdult: Bool) async -> [MetaItem] {
        let rows = hideAdult ? source.filter { !$0.isAdult } : source
        var anchors: [String: MALAnime] = [:], order: [String] = []
        for a in rows {
            let k = AnimeText.franchiseKey(a.bestTitle)
            if let held = anchors[k] {
                if (a.startYear, a.mal_id) < (held.startYear, held.mal_id) { anchors[k] = a }
            } else { anchors[k] = a; order.append(k) }
        }
        let kept = order.compactMap { anchors[$0] }
        let kitsu = await AnimeKitsuMap.shared.kitsuIDs("myanimelist", kept.map(\.mal_id))
        var seen = Set<String>()
        return kept.map { $0.meta(kitsu: kitsu[$0.mal_id]) }.filter { seen.insert($0.id).inserted }
    }
}

// MARK: - MyAnimeList

/// The parts of a Jikan v4 entry (public MyAnimeList metadata) the rails use.
struct MALAnime: Decodable {
    struct Images: Decodable {
        struct Renditions: Decodable { var image_url: String?; var large_image_url: String? }
        var jpg: Renditions?
        var webp: Renditions?
    }
    struct Named: Decodable { var name: String }
    struct Aired: Decodable { var from: String? }

    var mal_id: Int
    var title: String?
    var title_english: String?
    var type: String?
    var duration: String?
    var rating: String?
    var score: Double?
    var scored_by: Int?
    var members: Int?
    var year: Int?
    var synopsis: String?
    var aired: Aired?
    var images: Images?
    var genres: [Named]?

    var bestTitle: String { title_english?.nilIfEmpty ?? title?.nilIfEmpty ?? "Unknown" }
    var startYear: Int { year ?? aired?.from.flatMap { Int($0.prefix(4)) } ?? 9999 }
    var isAdult: Bool { rating?.hasPrefix("Rx") == true || genres?.contains { $0.name == "Hentai" || $0.name == "Erotica" } == true }

    func meta(kitsu: Int?) -> MetaItem {
        var m = MetaItem(id: kitsu.map { "kitsu:\($0)" } ?? "mal:\(mal_id)", type: type == "Movie" ? "movie" : "series", name: bestTitle,
                         poster: images?.webp?.large_image_url ?? images?.jpg?.large_image_url ?? images?.jpg?.image_url,
                         description: synopsis, releaseInfo: startYear == 9999 ? nil : String(startYear),
                         imdbRating: score.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }, genres: genres?.map(\.name))
        m.released = aired?.from
        m.runtime = duration
        return m
    }
}

/// Jikan-compatible mirrors of MyAnimeList, the same pair Harbor desktop and Apple TV use. One request at a time,
/// spaced to each mirror's limit; a failing mirror sits out so it doesn't add a timeout to every queued row.
actor MALTransport {
    static let shared = MALTransport()

    private struct Mirror {
        var base: String
        var interval: TimeInterval
        var nextStart = Date.distantPast
        var unavailableUntil = Date.distantPast
    }
    struct Unavailable: LocalizedError { var errorDescription: String? { "Anime catalogs are temporarily unavailable." } }
    private struct Page: Decodable { var data: [MALAnime] }

    private var mirrors = [Mirror(base: "https://api.tenrai.org/v1", interval: 0.55),
                           Mirror(base: "https://jikanfortheweebs.midnightignite.me/v4", interval: 1.1)]
    private var tail: Task<Void, Never>?

    struct Episodes: Decodable {
        struct Episode: Decodable { var mal_id: Int; var filler: Bool?; var recap: Bool? }
        struct Pagination: Decodable { var has_next_page: Bool? }
        var data: [Episode]
        var pagination: Pagination?
    }

    func list(_ path: String, _ params: [String: String]) async throws -> [MALAnime] {
        let page: Page = try await queued(path, params.merging(["limit": "25"]) { a, _ in a })
        return page.data
    }
    func episodes(_ id: Int, page: Int) async throws -> Episodes { try await queued("/anime/\(id)/episodes", ["page": "\(page)"]) }

    private func queued<T: Decodable>(_ path: String, _ params: [String: String]) async throws -> T {
        let previous = tail
        let task = Task<T, Error> {
            await previous?.value
            return try await self.attempt(path, params)
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func attempt<T: Decodable>(_ path: String, _ params: [String: String]) async throws -> T {
        var lastError: Error = Unavailable()
        for i in mirrors.indices where mirrors[i].unavailableUntil <= Date() {
            let wait = mirrors[i].nextStart.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            var comps = URLComponents(string: mirrors[i].base + path)!
            comps.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            defer { mirrors[i].nextStart = Date().addingTimeInterval(mirrors[i].interval) }
            do {
                guard let url = comps.url else { throw HTTPError.badURL }
                return try await HTTP.json(T.self, url, headers: ["Accept": "application/json"], timeout: 12)
            } catch {
                lastError = error
                var rest: TimeInterval = 60
                if case HTTPError.status(let code) = error {
                    if code == 429 { rest = 3 }
                    // A bad query says nothing about the mirror's health.
                    if [400, 404, 422].contains(code) { rest = 0 }
                }
                mirrors[i].unavailableUntil = Date().addingTimeInterval(rest)
            }
        }
        throw lastError
    }
}

// MARK: - AniList

/// AniList's public charts, read anonymously.
enum AniListCharts {
    private struct Response: Decodable {
        struct Payload: Decodable { var Page: PageBody }
        struct PageBody: Decodable { var media: [Media] }
        var data: Payload
    }
    private struct Media: Decodable {
        struct Title: Decodable { var romaji: String?; var english: String? }
        struct Cover: Decodable { var extraLarge: String?; var large: String? }
        var id: Int
        var idMal: Int?
        var title: Title
        var coverImage: Cover?
        var format: String?
        var averageScore: Int?
        var seasonYear: Int?
        var status: String?
        var genres: [String]?
        var description: String?
    }

    /// Manga chart, kept a few hours like the anime ones. An unreachable AniList leaves the shelf out.
    @MainActor
    static func manga(_ sort: String, country: String? = nil) async -> [AniListEntry] {
        let key = "manga-\(sort)-\(country ?? "all")"
        if let hit = AnimeDiskCache.load([AniListEntry].self, key, maxAge: 6 * 3600) { return hit }
        guard let items = try? await AniListStore.shared.chart(sort, .manga, country: country), !items.isEmpty else {
            return AnimeDiskCache.load([AniListEntry].self, key, maxAge: 30 * 86_400) ?? []
        }
        AnimeDiskCache.save(items, key)
        return items
    }

    static func browse(sort: String, count: Int) async throws -> [MetaItem] {
        let query = """
        query ($page: Int, $perPage: Int, $sort: [MediaSort]) { Page(page: $page, perPage: $perPage) {
          media(type: ANIME, sort: $sort, isAdult: false) {
            id idMal title { romaji english } coverImage { extraLarge large } format averageScore seasonYear status genres description(asHtml: false)
          } } }
        """
        let perPage = min(50, count)
        var media: [Media] = []
        for page in 1...max(1, (count + perPage - 1) / perPage) {
            let body: [String: Any] = ["query": query, "variables": ["page": page, "perPage": perPage, "sort": [sort]]]
            media += try await HTTP.postJSON(Response.self, URL(string: "https://graphql.anilist.co")!, body: body).data.Page.media
        }
        var franchises = Set<String>()
        media = media.filter {
            $0.status != "NOT_YET_RELEASED" && franchises.insert(AnimeText.franchiseKey($0.title.english ?? $0.title.romaji ?? "\($0.id)")).inserted
        }
        let kitsu = await AnimeKitsuMap.shared.kitsuIDs("anilist", media.map(\.id))
        return media.map { a in
            let id = kitsu[a.id].map { "kitsu:\($0)" } ?? "anilist:\(a.id)"
            return MetaItem(id: id, type: a.format == "MOVIE" ? "movie" : "series", name: a.title.english?.nilIfEmpty ?? a.title.romaji ?? "Unknown",
                            poster: a.coverImage?.extraLarge ?? a.coverImage?.large,
                            description: a.description?.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression),
                            releaseInfo: a.seasonYear.map(String.init),
                            imdbRating: a.averageScore.map { String(format: "%.1f", Double($0) / 10) }, genres: a.genres)
        }
    }
}

// MARK: - Ids

/// MyAnimeList / AniList ids to Kitsu ids through ARM (relations.yuna.moe), a whole page per request.
/// Answers are kept 30 days; a missing mapping is asked again after a day so a new season is picked up.
actor AnimeKitsuMap {
    static let shared = AnimeKitsuMap()
    private struct Entry: Codable { var kitsu: Int?; var at: Date }
    private struct Row: Decodable { var kitsu: Int? }
    private var entries: [String: Entry] = AnimeDiskCache.load([String: Entry].self, "id-map", maxAge: .infinity) ?? [:]

    func kitsuIDs(_ source: String, _ ids: [Int]) async -> [Int: Int] {
        let now = Date()
        let missing = ids.filter { id in
            guard let e = entries["\(source):\(id)"] else { return true }
            return now.timeIntervalSince(e.at) > (e.kitsu == nil ? 86_400 : 30 * 86_400)
        }
        if !missing.isEmpty, let rows = await lookup(source, missing), rows.count == missing.count {
            for (id, row) in zip(missing, rows) { entries["\(source):\(id)"] = Entry(kitsu: row?.kitsu, at: now) }
            AnimeDiskCache.save(entries, "id-map")
        }
        return ids.reduce(into: [:]) { $0[$1] = entries["\(source):\($1)"]?.kitsu }
    }

    /// The batch answer has one row per id in the order asked, null where ARM has no record.
    private func lookup(_ source: String, _ ids: [Int]) async -> [Row?]? {
        var req = URLRequest(url: URL(string: "https://relations.yuna.moe/api/ids")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ids.map { [source: $0] })
        guard let (data, resp) = try? await HTTP.session.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode([Row?].self, from: data)
    }
}

// MARK: - Support

enum AnimeText {
    private static let suffixes: [NSRegularExpression] = [
        #"\s*[-:(]?\s*(?:\d{1,2}(?:st|nd|rd|th)|First|Second|Third|Fourth|Fifth|Sixth|Seventh|Eighth|Ninth|Tenth|Final|Last)\s+(?:Season|Cour|Part|Chapter)\b.*$"#,
        #"\s*[-:(]?\s*Season\s+\d+\b.*$"#,
        #"\s*[-:(]?\s*S\d+(?:\s|\)|:|$).*"#,
        #"\s*[-:(]?\s*(?:Part|Cour|Chapter)\s+\d+\b.*$"#,
        #"\s*[-:(]?\s*\b(?:II|III|IV|V|VI|VII|VIII|IX|X)\b[)\s:-]*$"#,
        #"\s+[-:(]*\s*(?:19|20)\d{2}[)\s:]*$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// "Attack on Titan Season 2" and "Attack on Titan" share a key.
    static func franchiseKey(_ name: String) -> String {
        let s = withoutSeason(name).lowercased().filter { $0.isLetter || $0.isNumber }
        return s.isEmpty ? name.lowercased() : s
    }
    static func withoutSeason(_ name: String) -> String {
        suffixes.reduce(name) { s, rx in
            rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }.trimmingCharacters(in: .whitespaces)
    }
    static func isSequel(_ name: String) -> Bool {
        suffixes.dropLast().contains { $0.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil }
    }
}

/// Small JSON files in Caches, so reopening the room is instant and doesn't hammer the public mirrors.
enum AnimeDiskCache {
    private static let folder: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Anime", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static func load<T: Decodable>(_ type: T.Type, _ key: String, maxAge: TimeInterval) -> T? {
        let file = folder.appendingPathComponent(key + ".json")
        guard let saved = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
              Date().timeIntervalSince(saved) < maxAge, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func save<T: Encodable>(_ value: T, _ key: String) {
        try? JSONEncoder().encode(value).write(to: folder.appendingPathComponent(key + ".json"), options: .atomic)
    }
}
