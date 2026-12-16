import Foundation

/// What AniList and MyAnimeList know about an anime beyond its episodes.
struct AnimeExtras: Codable {
    struct Character: Codable, Hashable, Identifiable {
        var id: Int
        var name: String
        var role: String
        var image: String?
        var voice: String?
    }
    struct Service: Codable, Hashable, Identifiable {
        var site: String
        var url: String
        var id: String { url }
    }

    var malId: Int?
    /// Out of 100.
    var score: Int?
    var popularity: Int?
    var ratedRank: Int?
    var popularRank: Int?
    var studios: [String] = []
    var source: String?
    var characters: [Character] = []
    var relations: [MangaExtras.Relation] = []
    var recommendations: [AniListEntry] = []
    var services: [Service] = []
    /// Who watches it: how many have it as watching, completed and so on.
    var statuses: [String: Int] = [:]
}

extension AniListStore {
    func animeExtras(_ id: Int) async throws -> AnimeExtras {
        let key = "anime-extras-\(id)"
        if let hit = AnimeDiskCache.load(AnimeExtras.self, key, maxAge: 5 * 86_400) { return hit }
        let card = """
            id idMal type title { romaji english native } coverImage { extraLarge large } format status episodes chapters averageScore genres isAdult \
            countryOfOrigin startDate { year }
            """
        let data = try await query("""
            query ($id: Int) { Media(id: $id, type: ANIME) {
              idMal averageScore popularity source(version: 3) rankings { rank type allTime }
              studios(isMain: true) { nodes { name } } stats { statusDistribution { status amount } }
              externalLinks { site url type }
              relations { edges { relationType(version: 2) node { \(card) } } }
              recommendations(sort: RATING_DESC, perPage: 18) { nodes { mediaRecommendation { \(card) } } }
              characters(sort: [ROLE, FAVOURITES_DESC], perPage: 24) { edges { role node { id name { full } image { large } }
                voiceActors(language: JAPANESE) { name { full } } } }
            } }
            """, ["id": id])
        guard let m = data["Media"] as? [String: Any] else { throw TrackerError.http(404, "") }
        func rows(_ node: Any?, _ key: String) -> [[String: Any]] { (node as? [String: Any])?[key] as? [[String: Any]] ?? [] }
        var x = AnimeExtras()
        x.malId = m["idMal"] as? Int
        x.score = m["averageScore"] as? Int
        x.popularity = m["popularity"] as? Int
        x.source = (m["source"] as? String)?.replacingOccurrences(of: "_", with: " ").capitalized
        let ranks = (m["rankings"] as? [[String: Any]] ?? []).filter { $0["allTime"] as? Bool == true }
        x.ratedRank = ranks.first { $0["type"] as? String == "RATED" }?["rank"] as? Int
        x.popularRank = ranks.first { $0["type"] as? String == "POPULAR" }?["rank"] as? Int
        x.studios = rows(m["studios"], "nodes").compactMap { $0["name"] as? String }
        x.services = (m["externalLinks"] as? [[String: Any]] ?? []).compactMap { link in
            guard link["type"] as? String == "STREAMING", let site = link["site"] as? String, let url = link["url"] as? String, url.hasPrefix("http") else { return nil }
            return .init(site: site, url: url)
        }
        x.relations = rows(m["relations"], "edges").compactMap { e in
            guard let node = e["node"] as? [String: Any], node["type"] as? String == "ANIME", node["format"] as? String != "MUSIC",
                  let how = e["relationType"] as? String, how != "CHARACTER", let entry = Self.entry(node, .anime) else { return nil }
            return .init(how: how, entry: entry)
        }
        x.recommendations = rows(m["recommendations"], "nodes").compactMap {
            ($0["mediaRecommendation"] as? [String: Any]).flatMap { $0["type"] as? String == "ANIME" ? Self.entry($0, .anime) : nil }
        }
        x.characters = rows(m["characters"], "edges").compactMap { e in
            guard let n = e["node"] as? [String: Any], let id = n["id"] as? Int, let name = (n["name"] as? [String: Any])?["full"] as? String else { return nil }
            return .init(id: id, name: name, role: (e["role"] as? String)?.capitalized ?? "", image: (n["image"] as? [String: Any])?["large"] as? String,
                         voice: ((e["voiceActors"] as? [[String: Any]])?.first?["name"] as? [String: Any])?["full"] as? String)
        }
        for s in rows(m["stats"], "statusDistribution") { if let name = s["status"] as? String, let n = s["amount"] as? Int { x.statuses[name] = n } }
        AnimeDiskCache.save(x, key)
        return x
    }

    /// What people who liked these anime also liked, the most often named first.
    func recommendedAnime(from ids: [Int]) async -> [AniListEntry] {
        var found: [Int: (entry: AniListEntry, votes: Double)] = [:]
        for id in ids {
            for (i, entry) in ((try? await animeExtras(id))?.recommendations ?? []).enumerated() where !ids.contains(entry.id) {
                found[entry.id] = (entry, (found[entry.id]?.votes ?? 0) + 1 / Double(i + 3) + 0.2)
            }
        }
        return found.values.sorted { ($0.votes, $0.entry.averageScore ?? 0) > ($1.votes, $1.entry.averageScore ?? 0) }.map(\.entry)
    }
}

/// Episodes that aren't part of the original story, from MyAnimeList.
enum AnimeFiller {
    struct Marks: Codable { var filler: Set<Int> = []; var recap: Set<Int> = [] }

    static func load(malId: Int) async -> Marks {
        let key = "anime-filler-\(malId)"
        if let hit = AnimeDiskCache.load(Marks.self, key, maxAge: 7 * 86_400) { return hit }
        var marks = Marks()
        for page in 1...12 {
            guard let found = try? await MALTransport.shared.episodes(malId, page: page) else { return marks }
            for e in found.data { if e.filler == true { marks.filler.insert(e.mal_id) }; if e.recap == true { marks.recap.insert(e.mal_id) } }
            guard found.pagination?.has_next_page == true else { break }
        }
        AnimeDiskCache.save(marks, key)
        return marks
    }
}

/// The "Top picks for you" row of the Anime page.
@MainActor
enum AnimePicks {
    /// MyAnimeList genres to choose from.
    static let genres: [(id: Int, name: String)] = [(1, "Action"), (2, "Adventure"), (4, "Comedy"), (8, "Drama"), (10, "Fantasy"), (14, "Horror"), (7, "Mystery"),
                                                    (22, "Romance"), (24, "Sci-Fi"), (36, "Slice of Life"), (30, "Sports"), (37, "Supernatural"), (41, "Thriller")]

    private static var history: [LibraryEntry] {
        LibraryStore.shared.entries.values.filter { ($0.isAnime || AddonStore.isAnimeId($0.id)) && $0.lastWatched != nil }
            .sorted { ($0.lastWatched ?? .distantPast) > ($1.lastWatched ?? .distantPast) }
    }
    static var isAvailable: Bool { !history.isEmpty || !HomeRailsStore.shared.animeGenres.isEmpty }

    static func load() async -> [MetaItem] {
        let recent = history, liked = HomeRailsStore.shared.animeGenres
        let known = Set(recent.map { AniListEntry.key($0.name) } + LibraryStore.shared.watchlist.map { AniListEntry.key($0.name) })
        var ids: [Int] = []
        for entry in recent.prefix(4) { if let id = await AniListStore.shared.anime(for: entry.meta) { ids.append(id) } }
        let names = Set(genres.filter { liked.contains($0.id) }.map(\.name))
        var picks = await AniListStore.shared.recommendedAnime(from: ids).filter { !known.contains(AniListEntry.key($0.title)) }.map(\.meta)
        if !names.isEmpty {
            func fits(_ m: MetaItem) -> Bool { !names.isDisjoint(with: m.genres ?? []) }
            picks = picks.filter(fits) + picks.filter { !fits($0) }
            for id in liked.prefix(3) where picks.count < 30 {
                let rail = AnimeRail(id: "pick-\(id)", title: "", query: .mal("/anime", ["genres": "\(id)", "min_score": "7.8", "order_by": "members", "sort": "desc"]))
                picks += ((try? await AnimeCatalog.load(rail)) ?? []).filter { !known.contains(AniListEntry.key($0.name)) }
            }
        }
        var seen = Set<String>()
        return picks.filter { seen.insert($0.id).inserted }
    }
}
