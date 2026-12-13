import Foundation

/// Scores from OMDb for one IMDb id. Port of desktop `src/lib/providers/omdb.ts`.
struct OMDBScores: Codable, Hashable {
    var imdbRating: String?
    /// Certification such as "PG-13".
    var rated: String?
    var imdbVotes: Int?
    /// Rotten Tomatoes critics score, 0-100.
    var rtCritics: Int?
    /// Metacritic score, 0-100.
    var metascore: Int?
    var certifiedFresh: Bool = false
    var awards: String?
    var fetchedAt: Date = Date()

    var isEmpty: Bool { imdbRating == nil && rtCritics == nil && metascore == nil }
}

/// OMDb client with a 90-day disk cache. Needs the user's own free key (`MetadataStore.omdbKey`).
@MainActor
enum OMDB {
    enum KeyCheck { case valid, invalid, limitReached, unreachable }

    private static let staleAfter: TimeInterval = 90 * 24 * 3600
    private static let missTTL: TimeInterval = 24 * 3600
    private static let cacheMax = 1500

    private static var cache: [String: OMDBScores] = [:]
    private static var misses: [String: Date] = [:]
    private static var inflight: [String: Task<OMDBScores?, Never>] = [:]
    private static var loaded = false
    private static var saveTask: Task<Void, Never>?

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("harbor-omdb.json")
    }

    private static func load() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: cacheURL),
           let stored = try? JSONDecoder().decode([String: OMDBScores].self, from: data) {
            cache = stored
        }
    }

    private static func persistSoon() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            if cache.count > cacheMax {
                let keep = cache.sorted { $0.value.fetchedAt > $1.value.fetchedAt }.prefix(cacheMax)
                cache = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
            let snapshot = cache, url = cacheURL
            Task.detached(priority: .utility) {
                if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
            }
        }
    }

    static func cached(_ imdb: String?) -> OMDBScores? {
        guard let imdb else { return nil }
        load()
        return cache[imdb]
    }

    /// Scores for an IMDb id, from cache when fresh. Nil without a key, on a miss, or when the key is rejected or out of quota.
    static func scores(imdb: String?) async -> OMDBScores? {
        let store = MetadataStore.shared
        guard let imdb, imdb.hasPrefix("tt") else { return nil }
        load()
        if let hit = cache[imdb], Date().timeIntervalSince(hit.fetchedAt) < staleAfter { return hit }
        guard store.hasOMDB else { return cache[imdb] }
        if let running = inflight[imdb] { return await running.value }
        if let until = store.omdbExhaustedUntil {
            if Date() < until { return cache[imdb] }
            store.omdbExhaustedUntil = nil
        }
        if store.omdbKeyInvalid { return cache[imdb] }
        if let miss = misses[imdb], Date().timeIntervalSince(miss) < missTTL { return cache[imdb] }
        let key = store.omdbKey
        let task = Task { await fetch(imdb: imdb, key: key) }
        inflight[imdb] = task
        let result = await task.value
        inflight[imdb] = nil
        return result ?? cache[imdb]
    }

    private enum Outcome { case scores(OMDBScores), notFound, invalidKey, limit, failed }

    private static func request(imdb: String, key: String) async -> Outcome {
        var comps = URLComponents(string: "https://www.omdbapi.com/")!
        comps.queryItems = [URLQueryItem(name: "i", value: imdb), URLQueryItem(name: "apikey", value: key)]
        guard let url = comps.url else { return .failed }
        let data: Data
        do {
            data = try await HTTP.data(url, timeout: 12)
        } catch HTTPError.status(401) {
            return .invalidKey
        } catch {
            return .failed
        }
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed }
        if (j["Response"] as? String) == "False" {
            let err = ((j["Error"] as? String) ?? "").lowercased()
            if err.contains("invalid api key") || err.contains("no api key") || err.contains("not activated") { return .invalidKey }
            if ["limit", "exceeded", "daily", "reached"].contains(where: err.contains) { return .limit }
            return .notFound
        }
        let ratings = (j["Ratings"] as? [[String: Any]]) ?? []
        func value(_ source: String) -> String? {
            ratings.first { ($0["Source"] as? String) == source }?["Value"] as? String
        }
        var s = OMDBScores()
        s.imdbRating = validRating(j["imdbRating"])
        if let rated = (j["Rated"] as? String)?.trimmingCharacters(in: .whitespaces),
           !["n/a", "not rated", "unrated", "nr", ""].contains(rated.lowercased()) {
            s.rated = rated
        }
        s.imdbVotes = (j["imdbVotes"] as? String).flatMap { Int($0.replacingOccurrences(of: ",", with: "")) }
        s.rtCritics = percent(value("Rotten Tomatoes"))
        s.metascore = percent(value("Metacritic")) ?? percent(j["Metascore"] as? String)
        s.certifiedFresh = (s.rtCritics ?? 0) >= 75 && (s.imdbVotes ?? 0) >= 50_000
        if let awards = j["Awards"] as? String, awards != "N/A", !awards.isEmpty { s.awards = awards }
        return .scores(s)
    }

    private static func fetch(imdb: String, key: String) async -> OMDBScores? {
        let store = MetadataStore.shared
        switch await request(imdb: imdb, key: key) {
        case .scores(let s):
            if store.omdbKeyInvalid { store.omdbKeyInvalid = false }
            cache[imdb] = s
            misses[imdb] = nil
            persistSoon()
            return s
        case .notFound:
            misses[imdb] = Date()
        case .invalidKey:
            if key == store.omdbKey { store.omdbKeyInvalid = true }
        case .limit:
            store.omdbExhaustedUntil = nextUTCMidnight()
        case .failed:
            break
        }
        return nil
    }

    /// Checks a key with one request for a title every OMDb database has.
    static func validate(_ candidate: String) async -> KeyCheck {
        let k = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return .invalid }
        switch await request(imdb: "tt0111161", key: k) {
        case .scores, .notFound: return .valid
        case .invalidKey: return .invalid
        case .limit: return .limitReached
        case .failed: return .unreachable
        }
    }

    // MARK: Parsing

    /// "8.1" for anything that is a number in 0...10 (exclusive of 0), else nil. Mirrors desktop `validImdbRating`.
    static func validRating(_ value: Any?) -> String? {
        let n: Double?
        if let s = value as? String { n = Double(s) } else { n = (value as? NSNumber)?.doubleValue }
        guard let n, n.isFinite, n > 0, n <= 10 else { return nil }
        return String(format: "%.1f", n)
    }

    private static func percent(_ v: String?) -> Int? {
        guard let v, let r = v.range(of: #"\d+"#, options: .regularExpression) else { return nil }
        return Int(v[r])
    }

    private static func nextUTCMidnight() -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date().addingTimeInterval(86_400)
    }
}
