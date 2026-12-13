import Foundation

// Shared plumbing for the watch trackers (Trakt, Simkl, AniList, MyAnimeList):
// the identity a tracker write is aimed at, a small JSON HTTP helper that keeps
// the status code, Keychain-backed session storage and the anime id map.

/// What a tracker write is about, derived from the app's own media identity.
struct TrackerTarget: Hashable, Sendable {
    enum Kind: Sendable { case movie, episode }

    var kind: Kind
    var metaId: String
    var title: String
    var imdb: String?
    var tmdb: Int?
    /// Anime-native catalog id ("kitsu", "mal", "anilist" or "anidb") and its number.
    var animeScheme: String?
    var animeId: Int?
    var season: Int?
    var episode: Int?
    var isAnime = false

    /// Stable key for one playback session.
    var key: String { "\(metaId)|\(season ?? -1)|\(episode ?? -1)" }
    var hasCatalogId: Bool { imdb != nil || tmdb != nil }

    private static let animeSchemes: Set<String> = ["kitsu", "mal", "anilist", "anidb"]

    static func isImdb(_ value: String?) -> Bool {
        guard let value, value.hasPrefix("tt"), value.count > 2 else { return false }
        return value.dropFirst(2).allSatisfy(\.isNumber)
    }

    init?(media: MediaRef) {
        self.init(metaId: media.metaId, type: media.type, title: media.name, videoId: media.videoId,
                  imdbHint: media.imdbId, season: media.season, episode: media.episode, isAnime: media.isAnime)
    }

    init?(meta: MetaItem, videoId: String) {
        self.init(metaId: meta.id, type: meta.type, title: meta.name, videoId: videoId,
                  imdbHint: meta.imdbId, season: nil, episode: nil, isAnime: false)
    }

    init?(metaId: String, type: String, title: String, videoId: String, imdbHint: String?,
          season: Int?, episode: Int?, isAnime: Bool) {
        guard ["movie", "series", "anime"].contains(type), !metaId.isEmpty else { return nil }
        self.metaId = metaId
        self.title = title
        self.isAnime = isAnime

        let parts = metaId.split(separator: ":").map(String.init)
        let scheme = parts.first ?? ""
        if Self.isImdb(scheme) {
            imdb = scheme
        } else if scheme == "tmdb" {
            // "tmdb:123", "tmdb:movie:123" and "tmdb:tv:123" all name the id last.
            tmdb = parts.dropFirst().compactMap { Int($0) }.first
        } else if Self.animeSchemes.contains(scheme), parts.count >= 2, let id = Int(parts[1]), id > 0 {
            animeScheme = scheme
            animeId = id
            self.isAnime = true
        }
        if imdb == nil, Self.isImdb(imdbHint) { imdb = imdbHint }

        var s = season, e = episode
        if s == nil || e == nil {
            // Episode ids are the meta id plus ":season:episode" (or ":episode" for anime catalogs).
            let base = imdb != nil && Self.isImdb(scheme) ? scheme : metaId
            if videoId.hasPrefix(base + ":") {
                let rest = videoId.dropFirst(base.count + 1).split(separator: ":").compactMap { Int($0) }
                if rest.count >= 2 { s = rest[0]; e = rest[1] } else if rest.count == 1 { s = 1; e = rest[0] }
            }
        }

        if type == "movie" {
            kind = .movie
        } else if let s, let e, e > 0 {
            kind = .episode
            self.season = s
            self.episode = e
        } else {
            return nil
        }
        guard imdb != nil || tmdb != nil || animeId != nil else { return nil }
    }
}

enum TrackerError: LocalizedError {
    case notConnected
    case missingCredentials(String)
    case http(Int, String)
    case rejected(String)
    case unreachable

    var errorDescription: String? {
        switch self {
        case .notConnected: "Sign in first."
        case .missingCredentials(let what): what
        case .http(let code, _):
            switch code {
            case 401, 403: "The service refused the sign-in. Connect again."
            case 429: "Too many requests. Try again in a minute."
            case 500...: "The service is having trouble (\(code)). Try again later."
            default: "The service answered with an error (\(code))."
            }
        case .rejected(let message): message
        case .unreachable: "Couldn't reach the service. Check your connection."
        }
    }

    var status: Int? { if case .http(let code, _) = self { code } else { nil } }
}

/// One JSON response with the bits callers need for retries and paging.
struct TrackerResponse {
    var status: Int
    var json: Any?
    var headers: [AnyHashable: Any]

    var dict: [String: Any] { json as? [String: Any] ?? [:] }
    var list: [[String: Any]] { json as? [[String: Any]] ?? [] }
    var ok: Bool { (200..<300).contains(status) }

    func header(_ name: String) -> String? {
        for (k, v) in headers where (k as? String)?.caseInsensitiveCompare(name) == .orderedSame { return v as? String }
        return nil
    }

    /// Seconds from Retry-After, clamped so a caller never sleeps for long.
    var retryAfter: Double {
        guard let raw = header("Retry-After"), let s = Double(raw), s.isFinite else { return 1 }
        return min(max(s, 1), 30)
    }
}

enum TrackerHTTP {
    /// No cache and no cookies: tracker calls carry tokens and must never be replayed from disk.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 45
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()

    static let userAgent: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "Harbor-iOS/\(v)"
    }()

    enum Body {
        case none
        case json(Any)
        case form([String: String])
    }

    static func send(_ url: URL, method: String = "GET", headers: [String: String] = [:],
                     body: Body = .none) async throws -> TrackerResponse {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        switch body {
        case .none: break
        case .json(let value):
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: value)
        case .form(let fields):
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = formEncode(fields).data(using: .utf8)
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw TrackerError.unreachable }
            let json = data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            return TrackerResponse(status: http.statusCode, json: json, headers: http.allHeaderFields)
        } catch let error as TrackerError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TrackerError.unreachable
        }
    }

    static func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
    }

    /// ISO-8601 with or without fractional seconds, as the trackers send both.
    static func date(_ value: Any?) -> Date? {
        guard let s = value as? String, !s.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// Codable sessions in the Keychain, one item per tracker.
enum TrackerVault {
    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let raw = Keychain.get("tracker.\(name)"), let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T?, _ name: String) {
        guard let value, let data = try? JSONEncoder().encode(value), let raw = String(data: data, encoding: .utf8) else {
            Keychain.set(nil, for: "tracker.\(name)")
            return
        }
        Keychain.set(raw, for: "tracker.\(name)")
    }

    static func string(_ name: String) -> String { Keychain.get("tracker.\(name)") ?? "" }
    static func setString(_ value: String, _ name: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(v.isEmpty ? nil : v, for: "tracker.\(name)")
    }
}

/// A code the user types on the service's website while the app polls for the grant.
struct TrackerDeviceCode: Equatable {
    var userCode: String
    var verificationURL: URL
    /// Opens the verification page with the code already filled in, when the service supports it.
    var directURL: URL?
    var expiresAt: Date
    var interval: Double
    var deviceCode: String
}

enum TrackerSignIn: Equatable {
    case idle
    case working
    case waiting(TrackerDeviceCode)
    case failed(String)

    var failure: String? { if case .failed(let m) = self { m } else { nil } }
    var isBusy: Bool { self == .working }
}

/// Anime id bridging (Kitsu → MyAnimeList / AniList), the same source desktop Harbor uses.
actor AnimeIDMap {
    static let shared = AnimeIDMap()

    struct Entry: Codable { var mal: Int?; var anilist: Int?; var at: Date }

    private var cache: [Int: Entry]
    private static let file = "tracker-anime-ids.json"
    private static let ttl: TimeInterval = 30 * 24 * 3600
    private static let missTTL: TimeInterval = 6 * 3600

    private init() {
        let saved = Storage.load([String: Entry].self, from: Self.file) ?? [:]
        var out: [Int: Entry] = [:]
        for (k, v) in saved { if let id = Int(k) { out[id] = v } }
        cache = out
    }

    func fromKitsu(_ kitsu: Int) async -> Entry? {
        if let hit = cache[kitsu] {
            let found = hit.mal != nil || hit.anilist != nil
            if Date().timeIntervalSince(hit.at) < (found ? Self.ttl : Self.missTTL) { return hit }
        }
        guard let url = URL(string: "https://relations.yuna.moe/api/ids?source=kitsu&id=\(kitsu)"),
              let res = try? await TrackerHTTP.send(url), res.ok || res.status == 404 else { return cache[kitsu] }
        let d = res.dict
        let entry = Entry(mal: (d["mal"] as? Int) ?? (d["myanimelist"] as? Int), anilist: d["anilist"] as? Int, at: Date())
        cache[kitsu] = entry
        var out: [String: Entry] = [:]
        for (k, v) in cache { out[String(k)] = v }
        Storage.save(out, to: Self.file)
        return entry
    }
}
