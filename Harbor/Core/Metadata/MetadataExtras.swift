import Foundation

/// Something someone wrote about a title.
struct TitleReview: Hashable, Identifiable {
    var id: String
    var author: String
    var text: String
    /// Out of 10.
    var rating: Double?
    var likes = 0
    var date: Date?
    var hasSpoilers = false
    var source: String

    init?(tmdb row: [String: Any]) {
        guard let id = row["id"] as? String, let text = (row["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { return nil }
        self.id = "tmdb:\(id)"
        author = (row["author"] as? String)?.nilIfEmpty ?? "Someone"
        self.text = text
        rating = (row["author_details"] as? [String: Any])?["rating"] as? Double
        date = (row["created_at"] as? String).flatMap(DateParsing.parse)
        source = "TMDB"
    }

    init?(trakt row: [String: Any]) {
        guard let id = row["id"] as? Int, let text = (row["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { return nil }
        let user = row["user"] as? [String: Any]
        self.id = "trakt:\(id)"
        author = (user?["name"] as? String)?.nilIfEmpty ?? (user?["username"] as? String)?.nilIfEmpty ?? "Someone"
        hasSpoilers = row["spoiler"] as? Bool == true || text.contains("[spoiler]")
        self.text = text.replacingOccurrences(of: "[spoiler]", with: "").replacingOccurrences(of: "[/spoiler]", with: "")
        rating = ((row["user_stats"] as? [String: Any])?["rating"] as? Double) ?? (row["user_rating"] as? Double)
        likes = row["likes"] as? Int ?? 0
        date = (row["created_at"] as? String).flatMap(DateParsing.parse)
        source = "Trakt"
    }
}

struct TitleSeason: Hashable, Identifiable {
    var number: Int
    var name: String
    var overview: String?
    var poster: URL?
    var year: String?
    var episodes: Int
    var rating: String?
    var id: Int { number }

    init?(_ row: [String: Any]) {
        guard let number = row["season_number"] as? Int else { return nil }
        self.number = number
        name = (row["name"] as? String)?.nilIfEmpty ?? (number == 0 ? "Specials" : "Season \(number)")
        overview = (row["overview"] as? String)?.nilIfEmpty
        poster = TMDB.image(row["poster_path"] as? String, "w342").flatMap(URL.init(string:))
        year = (row["air_date"] as? String).map { String($0.prefix(4)) }?.nilIfEmpty
        episodes = row["episode_count"] as? Int ?? 0
        rating = (row["vote_average"] as? Double).flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
    }
}

/// Scores MDBList gathers from other sites. Needs the person's own key.
struct MDBListScores: Codable, Hashable {
    /// Out of 5.
    var letterboxd: Double?
    var trakt: Int?
    var rtAudience: Int?
    var metacritic: Int?
    var score: Int?
    var isEmpty: Bool { letterboxd == nil && trakt == nil && rtAudience == nil && metacritic == nil && score == nil }
}

@MainActor
enum MDBList {
    private static var cache: [String: (at: Date, scores: MDBListScores?)] = [:]

    static func scores(imdb: String?, isMovie: Bool) async -> MDBListScores? {
        let key = MetadataStore.shared.mdblistKey
        guard !key.isEmpty, let imdb, imdb.hasPrefix("tt") else { return nil }
        if let hit = cache[imdb], Date().timeIntervalSince(hit.at) < 86_400 { return hit.scores }
        guard let json = try? await fetch(imdb, isMovie: isMovie, key: key) else { return nil }
        let rows = json["ratings"] as? [[String: Any]] ?? []
        func value(_ source: String) -> Double? {
            (rows.first { $0["source"] as? String == source }?["value"] as? Double).flatMap { $0 > 0 ? $0 : nil }
        }
        func whole(_ value: Double?) -> Int? { value.map { Int($0.rounded()) } }
        var s = MDBListScores()
        s.letterboxd = value("letterboxd")
        s.trakt = whole(value("trakt"))
        s.metacritic = whole(value("metacritic"))
        s.rtAudience = whole(value("tomatoesaudience") ?? value("audience") ?? value("popcorn"))
        s.score = whole(["score_average", "score"].compactMap { json[$0] as? Double }.first { $0 > 0 })
        let found = s.isEmpty ? nil : s
        cache[imdb] = (Date(), found)
        return found
    }

    private static func fetch(_ imdb: String, isMovie: Bool, key: String) async throws -> [String: Any] {
        var parts = URLComponents(string: "https://api.mdblist.com/imdb/\(isMovie ? "movie" : "show")/\(imdb)")!
        parts.queryItems = [URLQueryItem(name: "apikey", value: key)]
        guard let url = parts.url else { throw HTTPError.badURL }
        return try JSONSerialization.jsonObject(with: await HTTP.data(url, timeout: 12)) as? [String: Any] ?? [:]
    }

    /// Nil when the service couldn't be reached.
    static func validate(_ key: String) async -> Bool? { await check { _ = try await fetch("tt0111161", isMovie: true, key: key) } }

    static func check(_ body: () async throws -> Void) async -> Bool? {
        do { try await body(); return true }
        catch HTTPError.status(let code) where [401, 403].contains(code) { return false }
        catch { return nil }
    }
}

/// Logos and backdrops from Fanart.tv. Needs the person's own key.
struct FanartArt {
    var logo: URL?
    var backdrops: [URL] = []
    var posters: [URL] = []
}

@MainActor
enum Fanart {
    private static var cache: [String: FanartArt] = [:]

    private static func fetch(_ path: String, key: String) async throws -> [String: Any] {
        var parts = URLComponents(string: "https://webservice.fanart.tv/v3\(path)")!
        parts.queryItems = [URLQueryItem(name: "api_key", value: key)]
        guard let url = parts.url else { throw HTTPError.badURL }
        return try JSONSerialization.jsonObject(with: await HTTP.data(url, timeout: 12)) as? [String: Any] ?? [:]
    }

    /// Films are looked up by TMDB id, shows by TVDB id.
    static func art(tmdbId: Int, tvdbId: Int?, isMovie: Bool) async -> FanartArt? {
        let key = MetadataStore.shared.fanartKey
        guard !key.isEmpty, let path = isMovie ? "/movies/\(tmdbId)" : tvdbId.map({ "/tv/\($0)" }) else { return nil }
        if let hit = cache[path] { return hit }
        guard let json = try? await fetch(path, key: key) else { return nil }
        // English first, then pictures without words, then by likes.
        func urls(_ names: String...) -> [URL] {
            names.flatMap { name in
                (json[name] as? [[String: Any]] ?? []).enumerated().map { i, row -> (Int, Int, Int, String?) in
                    let lang = row["lang"] as? String
                    return (lang == "en" ? 0 : lang == "00" || lang?.isEmpty != false ? 1 : 2, -(Int(row["likes"] as? String ?? "") ?? 0), i, row["url"] as? String)
                }
                .sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.compactMap { $0.3.flatMap(URL.init(string:)) }
            }
        }
        let art = isMovie ? FanartArt(logo: urls("hdmovielogo", "movielogo").first, backdrops: urls("moviebackground"), posters: urls("movieposter"))
            : FanartArt(logo: urls("hdtvlogo", "clearlogo").first, backdrops: urls("showbackground"), posters: urls("tvposter"))
        cache[path] = art
        return art
    }

    static func validate(_ key: String) async -> Bool? { await MDBList.check { _ = try await fetch("/movies/278", key: key) } }
}

/// IMDb's scores for every episode of a show, keyed "season:episode", from Harbor's keyless copy.
@MainActor
enum EpisodeRatings {
    private static var cache: [String: [String: Double]] = [:]

    static func load(_ imdb: String?) async -> [String: Double] {
        guard let imdb, imdb.hasPrefix("tt"), let url = URL(string: "https://harborcommunity.site/api/imdb/episodes/\(imdb)") else { return [:] }
        if let hit = cache[imdb] { return hit }
        guard let data = try? await HTTP.data(url, timeout: 8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        let found = (json["ratings"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? Double).flatMap { $0 > 0 && $0 <= 10 ? $0 : nil } }
        cache[imdb] = found
        return found
    }
}

/// IMDb's parents' guide: how much violence, language and so on people say a title has.
struct ParentsGuideCategory: Hashable, Identifiable {
    struct Note: Hashable { var text: String; var isSpoiler: Bool }
    var id: String
    var title: String
    /// "None", "Mild", "Moderate", "Severe", or "Not rated".
    var severity: String
    var level: Int
    var votes: Int
    var notes: [Note]
}

@MainActor
enum ParentsGuide {
    private static var cache: [String: [ParentsGuideCategory]] = [:]
    private static let query = """
    query ParentsGuide($id: ID!) { title(id: $id) { parentsGuide { categories { category { id text } severity { text }
    totalSeverityVotes guideItems(first: 50) { edges { node { isSpoiler text { plainText } } } } } } } }
    """

    static func load(_ imdb: String) async throws -> [ParentsGuideCategory] {
        if let hit = cache[imdb] { return hit }
        let response = try await TrackerHTTP.send(URL(string: "https://api.graphql.imdb.com/")!, method: "POST",
                                                  headers: ["x-imdb-client-name": "imdb-web-next-localized"],
                                                  body: .json(["query": query, "variables": ["id": imdb]]))
        guard response.ok, response.dict["errors"] == nil else { throw HTTPError.status(response.status) }
        let title = (response.dict["data"] as? [String: Any])?["title"] as? [String: Any]
        let rows = (title?["parentsGuide"] as? [String: Any])?["categories"] as? [[String: Any]] ?? []
        let found: [ParentsGuideCategory] = rows.compactMap { row in
            guard let category = row["category"] as? [String: Any], let name = category["text"] as? String else { return nil }
            let severity = (row["severity"] as? [String: Any])?["text"] as? String
            let edges = (row["guideItems"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
            let notes: [ParentsGuideCategory.Note] = edges.compactMap { edge in
                let node = edge["node"] as? [String: Any]
                return ((node?["text"] as? [String: Any])?["plainText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                    .map { .init(text: $0, isSpoiler: node?["isSpoiler"] as? Bool == true) }
            }
            let level = severity.flatMap { ["none", "mild", "moderate", "severe"].firstIndex(of: $0.lowercased()) } ?? -1
            if level < 0, notes.isEmpty { return nil }
            return .init(id: category["id"] as? String ?? name, title: name, severity: level < 0 ? "Not rated" : severity ?? "Not rated", level: level,
                         votes: row["totalSeverityVotes"] as? Int ?? 0, notes: notes)
        }
        cache[imdb] = found
        return found
    }
}
