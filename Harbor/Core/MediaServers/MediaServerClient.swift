import Foundation
import Security

// Home media servers: Jellyfin and Emby (one API family) and Plex.
// Ported from desktop Harbor's src/lib/media-server (jellyfin-emby.ts, plex.ts, transport.ts).

enum MediaServerProvider: String, Codable, CaseIterable, Identifiable {
    case jellyfin, emby, plex
    var id: String { rawValue }
    var name: String {
        switch self {
        case .jellyfin: "Jellyfin"
        case .emby: "Emby"
        case .plex: "Plex"
        }
    }
    var defaultPort: Int { self == .plex ? 32400 : 8096 }
}

struct MediaServerConnection: Codable, Identifiable, Hashable {
    var id: String
    var provider: MediaServerProvider
    var name: String
    /// Scheme, host, port and any reverse-proxy prefix, without a trailing slash.
    var origin: String
    var userId: String
    var userName: String
    var createdAt = Date()
}

struct MediaServerLibrary: Identifiable, Hashable {
    enum Kind: String { case movie, series, mixed }
    var id: String
    var connectionId: String
    var name: String
    var kind: Kind
}

struct MediaServerSubtitle: Hashable {
    var id: String
    var language: String?
    var title: String?
    /// Path relative to the server origin.
    var path: String
}

/// One playable file of an item.
struct MediaServerVersion: Hashable {
    var id: String
    var name: String?
    var container: String?
    var resolution: String?
    var videoCodec: String?
    var sizeBytes: Int64?
    var subtitles: [MediaServerSubtitle] = []
}

struct MediaServerItem: Identifiable, Hashable {
    enum Kind: String { case movie, series, season, episode }
    var id: String
    var connectionId: String
    var kind: Kind
    var title: String
    var year: Int?
    var overview: String?
    /// Image paths relative to the server origin.
    var posterPath: String?
    var backdropPath: String?
    /// The show an episode belongs to.
    var seriesId: String?
    var seriesTitle: String?
    var season: Int?
    var episode: Int?
    var imdbId: String?
    var runtimeMs: Double?
    var positionMs: Double = 0
    var played = false
    var versions: [MediaServerVersion] = []

    var fraction: Double {
        if played { return 1 }
        guard let runtimeMs, runtimeMs > 0 else { return 0 }
        return min(max(positionMs / runtimeMs, 0), 1)
    }
    var episodeTag: String? {
        guard let season, let episode else { return nil }
        return "S\(season) · E\(episode)"
    }
}

enum MediaServerError: LocalizedError {
    case badAddress
    case unauthorized(MediaServerProvider)
    case unreachable(String)
    case status(Int)
    case malformed
    case noPlayableVersion
    case missingToken

    var errorDescription: String? {
        switch self {
        case .badAddress: "That server address isn't valid. Use something like http://192.168.1.20:8096."
        case .unauthorized(let p):
            p == .plex ? "Plex refused that token. Check it and try again."
                       : "\(p.name) refused that username or password."
        case .unreachable(let why): "Couldn't reach the server. \(why)"
        case .status(let code): "The server answered with an error (\(code))."
        case .malformed: "The server sent something Harbor couldn't read. Check that the address and server type are right."
        case .noPlayableVersion: "This item has no playable file on the server."
        case .missingToken: "This server's sign-in is missing from the Keychain. Remove it and add it again."
        }
    }
}

/// Generic-password storage for media-server access tokens, one item per connection id.
enum MediaServerKeychain {
    private static let service = "app.harbor.mediaservers"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        let update: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(account) as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query(account)
        add.merge(update) { _, new in new }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}

/// Stateless calls against one server. The token only ever goes to `origin`.
struct MediaServerClient {
    typealias JSON = [String: Any]

    let provider: MediaServerProvider
    let origin: String
    var userId: String = ""
    var token: String?
    var connectionId: String = ""

    static let pageSize = 60

    /// Stable per-install id. Jellyfin and Emby keep one session per device id, so this must not
    /// collide with the desktop app's.
    static let deviceId: String = {
        let key = "mediaServers.deviceId"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let fresh = "harbor-ios-" + UUID().uuidString.lowercased()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }()

    init(provider: MediaServerProvider, origin: String, userId: String = "", token: String? = nil, connectionId: String = "") {
        self.provider = provider; self.origin = origin; self.userId = userId; self.token = token
        self.connectionId = connectionId
    }

    init(_ connection: MediaServerConnection, token: String?) {
        self.init(provider: connection.provider, origin: connection.origin, userId: connection.userId,
                  token: token, connectionId: connection.id)
    }

    // MARK: Addresses

    /// Trims the address down to scheme://host[:port][/prefix].
    static func normalizeOrigin(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        guard var c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = c.host, !host.isEmpty else { return nil }
        c.scheme = scheme
        c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        // Plex web links end in /web/index.html; the API lives at the root.
        if c.path.hasPrefix("/web") { c.path = "" }
        while c.path.hasSuffix("/") { c.path.removeLast() }
        return c.string
    }

    /// Addresses worth trying for what the user typed: the given scheme first (https first when none
    /// was given), each also with the server's default port when no port was typed.
    static func candidateOrigins(_ raw: String, provider: MediaServerProvider) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicit = trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://")
        guard let base = normalizeOrigin(trimmed), let parsed = URLComponents(string: base) else { return [] }
        let schemes = explicit ? [parsed.scheme ?? "http"] : ["https", "http"]
        var out: [String] = []
        for scheme in schemes {
            var direct = parsed
            direct.scheme = scheme
            if let s = direct.string { out.append(s) }
            if parsed.port == nil, parsed.path.isEmpty {
                direct.port = provider.defaultPort
                if let s = direct.string { out.append(s) }
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    func url(_ path: String) -> URL? {
        URL(string: origin + "/" + path.drop(while: { $0 == "/" }))
    }

    private static func enc(_ s: String) -> String { s.stremioPathEncoded }

    private static func queryString(_ items: [(String, String)]) -> String {
        items.map { "\(enc($0.0))=\(enc($0.1))" }.joined(separator: "&")
    }

    // MARK: Headers

    /// API headers. Jellyfin wants the standard Authorization header (some deployments reject the
    /// legacy one with a 400); Emby still reads X-Emby-Authorization.
    var apiHeaders: [String: String] {
        switch provider {
        case .plex:
            var h = ["Accept": "application/json", "X-Plex-Product": "Harbor",
                     "X-Plex-Client-Identifier": Self.deviceId, "X-Plex-Version": "1",
                     "X-Plex-Platform": "iOS", "X-Plex-Device-Name": "Harbor"]
            if let token { h["X-Plex-Token"] = token }
            return h
        case .jellyfin, .emby:
            var value = "MediaBrowser Client=\"Harbor\", Device=\"Harbor iOS\", DeviceId=\"\(Self.deviceId)\", Version=\"1\""
            if let token { value += ", Token=\"\(token)\"" }
            return provider == .emby ? ["Accept": "application/json", "X-Emby-Authorization": value]
                                     : ["Accept": "application/json", "Authorization": value]
        }
    }

    /// Headers the player sends with the media request itself.
    var playbackHeaders: [String: String] {
        guard let token else { return [:] }
        switch provider {
        case .plex: return ["X-Plex-Token": token]
        case .emby: return ["X-Emby-Token": token]
        case .jellyfin: return ["Authorization": "MediaBrowser Token=\"\(token)\""]
        }
    }

    // MARK: Transport

    @discardableResult
    func request(_ path: String, method: String = "GET", body: JSON? = nil, extraHeaders: [String: String] = [:],
                 timeout: TimeInterval = 20) async throws -> Any? {
        guard let url = url(path) else { throw MediaServerError.badAddress }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        for (k, v) in apiHeaders.merging(extraHeaders, uniquingKeysWith: { _, new in new }) { req.setValue(v, forHTTPHeaderField: k) }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await HTTP.session.data(for: req)
        } catch let error as URLError where error.code != .cancelled {
            throw MediaServerError.unreachable(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw http.statusCode == 401 ? MediaServerError.unauthorized(provider) : MediaServerError.status(http.statusCode)
        }
        guard !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    private func object(_ path: String, extraHeaders: [String: String] = [:]) async throws -> JSON {
        guard let json = try await request(path, extraHeaders: extraHeaders) as? JSON else { throw MediaServerError.malformed }
        return json
    }

    // MARK: Sign-in

    struct AuthResult { var userId: String; var userName: String; var serverName: String?; var token: String }

    /// Jellyfin / Emby: exchanges the username and password for an access token.
    func authenticate(username: String, password: String) async throws -> AuthResult {
        let json = try await request("/Users/AuthenticateByName", method: "POST",
                                     body: ["Username": username, "Pw": password], timeout: 10) as? JSON
        guard let json, let token = json["AccessToken"] as? String, let user = json["User"] as? JSON,
              let userId = user["Id"] as? String else { throw MediaServerError.malformed }
        return AuthResult(userId: userId, userName: user["Name"] as? String ?? username,
                          serverName: (json["SessionInfo"] as? JSON)?["ServerName"] as? String, token: token)
    }

    /// Plex: checks the pasted X-Plex-Token against the server.
    func authenticatePlex(token: String) async throws -> AuthResult {
        var probe = self
        probe.token = token
        guard let json = try await probe.request("/", timeout: 10) as? JSON, let container = json["MediaContainer"] as? JSON else {
            throw MediaServerError.malformed
        }
        let name = container["friendlyName"] as? String
        return AuthResult(userId: "plex", userName: container["myPlexUsername"] as? String ?? name ?? "Plex",
                          serverName: name, token: token)
    }

    // MARK: Browsing

    func libraries() async throws -> [MediaServerLibrary] {
        switch provider {
        case .plex:
            let dirs = ((try await object("/library/sections"))["MediaContainer"] as? JSON)?["Directory"] as? [JSON] ?? []
            return dirs.compactMap { d in
                guard let type = d["type"] as? String, type == "movie" || type == "show", let key = Self.string(d["key"]) else { return nil }
                return MediaServerLibrary(id: key, connectionId: connectionId, name: d["title"] as? String ?? "Library",
                                          kind: type == "show" ? .series : .movie)
            }
        case .jellyfin, .emby:
            let views = (try await object("/Users/\(Self.enc(userId))/Views"))["Items"] as? [JSON] ?? []
            let skipped: Set<String> = ["music", "livetv", "books", "photos", "playlists", "musicvideos", "homevideos"]
            return views.compactMap { v in
                guard let id = v["Id"] as? String else { return nil }
                let type = (v["CollectionType"] as? String)?.lowercased()
                if let type, skipped.contains(type) { return nil }
                return MediaServerLibrary(id: id, connectionId: connectionId, name: v["Name"] as? String ?? "Library",
                                          kind: type == "movies" ? .movie : type == "tvshows" ? .series : .mixed)
            }
        }
    }

    private static let listFields = "ProviderIds,RunTimeTicks,UserData,ParentId,SeriesId,IndexNumber,ParentIndexNumber,ProductionYear,ImageTags,Overview"
    private static let detailFields = listFields + ",MediaSources,MediaStreams,Path"

    /// Movies and shows of one library, a page at a time, optionally filtered by a search term.
    func items(in library: MediaServerLibrary, start: Int, search: String? = nil) async throws -> (items: [MediaServerItem], total: Int) {
        let term = search?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        switch provider {
        case .plex:
            // A show library lists shows (type 2); a movie library lists movies (type 1).
            var query = [("type", library.kind == .series ? "2" : "1"), ("includeGuids", "1")]
            if let term { query.append(("title", term)) }
            let json = try await object("/library/sections/\(Self.enc(library.id))/all?\(Self.queryString(query))",
                                        extraHeaders: ["X-Plex-Container-Start": String(start),
                                                       "X-Plex-Container-Size": String(Self.pageSize)])
            let container = json["MediaContainer"] as? JSON ?? [:]
            let raw = container["Metadata"] as? [JSON] ?? []
            let total = Self.int(container["totalSize"]) ?? Self.int(container["size"]) ?? (start + raw.count)
            return (raw.compactMap(plexItem), total)
        case .jellyfin, .emby:
            var query = [("ParentId", library.id), ("Recursive", "true"), ("IncludeItemTypes", "Movie,Series"),
                         ("CollapseBoxSetItems", "false"), ("Fields", Self.listFields),
                         ("StartIndex", String(start)), ("Limit", String(Self.pageSize)), ("SortBy", "SortName")]
            if let term { query.append(("SearchTerm", term)) }
            let json = try await object("/Users/\(Self.enc(userId))/Items?\(Self.queryString(query))")
            let raw = json["Items"] as? [JSON] ?? []
            return (raw.compactMap(jellyfinItem), Self.int(json["TotalRecordCount"]) ?? (start + raw.count))
        }
    }

    /// Every episode of a show, in season / episode order.
    func episodes(of series: MediaServerItem) async throws -> [MediaServerItem] {
        var out: [MediaServerItem]
        switch provider {
        case .plex:
            let json = try await object("/library/metadata/\(Self.enc(series.id))/allLeaves")
            out = (((json["MediaContainer"] as? JSON)?["Metadata"] as? [JSON]) ?? []).compactMap(plexItem)
        case .jellyfin, .emby:
            let query = [("ParentId", series.id), ("Recursive", "true"), ("IncludeItemTypes", "Episode"),
                         ("Fields", Self.listFields), ("SortBy", "ParentIndexNumber,IndexNumber,SortName"), ("Limit", "5000")]
            let json = try await object("/Users/\(Self.enc(userId))/Items?\(Self.queryString(query))")
            out = (json["Items"] as? [JSON] ?? []).compactMap(jellyfinItem)
        }
        out = out.filter { $0.kind == .episode }.map {
            var e = $0
            e.seriesId = series.id
            e.seriesTitle = series.title
            e.imdbId = series.imdbId      // skip-intro lookups key on the show, not the episode
            return e
        }
        // Specials (season 0) last, like the rest of Harbor.
        func rank(_ i: MediaServerItem) -> (Int, Int) { ((i.season ?? 0) == 0 ? Int.max : (i.season ?? 0), i.episode ?? 0) }
        return out.sorted { rank($0) < rank($1) }
    }

    /// One item with its playable versions and current progress.
    func item(_ id: String) async throws -> MediaServerItem {
        switch provider {
        case .plex:
            let json = try await object("/library/metadata/\(Self.enc(id))?includeGuids=1&includeMedia=1&includeExternalMedia=1")
            guard let raw = ((json["MediaContainer"] as? JSON)?["Metadata"] as? [JSON])?.first, let item = plexItem(raw) else {
                throw MediaServerError.malformed
            }
            return item
        case .jellyfin, .emby:
            let json = try await object("/Users/\(Self.enc(userId))/Items/\(Self.enc(id))?Fields=\(Self.enc(Self.detailFields))")
            guard let item = jellyfinItem(json) else { throw MediaServerError.malformed }
            return item
        }
    }

    // MARK: Playback

    /// Direct-play address of one version. Authorised by `playbackHeaders`, never by the URL.
    func streamURL(item: MediaServerItem, version: MediaServerVersion) -> URL? {
        switch provider {
        case .plex: url(version.id)
        case .jellyfin, .emby:
            url("Videos/\(Self.enc(item.id))/stream?Static=true&MediaSourceId=\(Self.enc(version.id))")
        }
    }

    func reportStart(item: MediaServerItem, versionId: String, positionMs: Double) async {
        guard provider != .plex else { return }
        _ = try? await request("/Sessions/Playing", method: "POST",
                               body: ["ItemId": item.id, "MediaSourceId": versionId, "PositionTicks": Int64(positionMs * 10_000),
                                      "CanSeek": true, "PlayMethod": "DirectPlay"])
    }

    func reportProgress(item: MediaServerItem, versionId: String, positionMs: Double, durationMs: Double, stopped: Bool = false) async {
        switch provider {
        case .plex:
            var query = [("ratingKey", item.id), ("key", item.id), ("state", stopped ? "stopped" : "playing"),
                         ("time", String(Int64(positionMs)))]
            if durationMs > 0 { query.append(("duration", String(Int64(durationMs)))) }
            _ = try? await request("/:/timeline?\(Self.queryString(query))")
        case .jellyfin, .emby:
            if stopped {
                _ = try? await request("/Sessions/Playing/Stopped", method: "POST",
                                       body: ["ItemId": item.id, "MediaSourceId": versionId, "PositionTicks": Int64(positionMs * 10_000)])
            } else {
                _ = try? await request("/Sessions/Playing/Progress", method: "POST",
                                       body: ["ItemId": item.id, "MediaSourceId": versionId,
                                              "PositionTicks": Int64(positionMs * 10_000), "IsPaused": false])
            }
        }
    }

    func setWatched(item: MediaServerItem, watched: Bool) async {
        switch provider {
        case .plex:
            _ = try? await request("/:/\(watched ? "scrobble" : "unscrobble")?key=\(Self.enc(item.id))&identifier=com.plexapp.plugins.library")
        case .jellyfin, .emby:
            _ = try? await request("/Users/\(Self.enc(userId))/PlayedItems/\(Self.enc(item.id))", method: watched ? "POST" : "DELETE")
        }
    }

    // MARK: Normalising

    private static func string(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
    private static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
    private static func double(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private func jellyfinItem(_ raw: JSON) -> MediaServerItem? {
        let kinds: [String: MediaServerItem.Kind] = ["Movie": .movie, "Series": .series, "Season": .season, "Episode": .episode]
        guard let type = raw["Type"] as? String, let kind = kinds[type], let id = raw["Id"] as? String else { return nil }
        var item = MediaServerItem(id: id, connectionId: connectionId, kind: kind, title: raw["Name"] as? String ?? "Untitled")
        item.year = Self.int(raw["ProductionYear"])
        item.overview = (raw["Overview"] as? String)?.nilIfEmpty
        if let tag = (raw["ImageTags"] as? JSON)?["Primary"] as? String {
            item.posterPath = "Items/\(Self.enc(id))/Images/Primary?tag=\(Self.enc(tag))&maxHeight=600&quality=90"
        }
        if let tag = (raw["BackdropImageTags"] as? [String])?.first {
            item.backdropPath = "Items/\(Self.enc(id))/Images/Backdrop?tag=\(Self.enc(tag))&maxWidth=1280&quality=85"
        }
        if let ids = raw["ProviderIds"] as? JSON {
            item.imdbId = (ids["Imdb"] as? String ?? ids["imdb"] as? String)?.nilIfEmpty
        }
        if kind == .episode {
            item.seriesId = raw["SeriesId"] as? String ?? raw["ParentId"] as? String
            item.seriesTitle = raw["SeriesName"] as? String
            item.season = Self.int(raw["ParentIndexNumber"])
            item.episode = Self.int(raw["IndexNumber"])
        }
        item.runtimeMs = Self.double(raw["RunTimeTicks"]).map { $0 / 10_000 }
        if let user = raw["UserData"] as? JSON {
            item.positionMs = (Self.double(user["PlaybackPositionTicks"]) ?? 0) / 10_000
            item.played = user["Played"] as? Bool ?? false
        }
        item.versions = (raw["MediaSources"] as? [JSON] ?? []).map { source in
            let streams = source["MediaStreams"] as? [JSON] ?? raw["MediaStreams"] as? [JSON] ?? []
            let video = streams.first { $0["Type"] as? String == "Video" }
            let versionId = source["Id"] as? String ?? id
            var v = MediaServerVersion(id: versionId, name: source["Name"] as? String)
            v.container = source["Container"] as? String
            v.videoCodec = video?["Codec"] as? String
            v.resolution = Self.int(video?["Height"]).map { "\($0)p" }
            v.sizeBytes = Self.double(source["Size"]).map { Int64($0) }
            // Only side-car files: the player reads embedded tracks from the file itself.
            v.subtitles = streams.compactMap { s in
                guard s["Type"] as? String == "Subtitle", s["IsExternal"] as? Bool == true, let index = Self.int(s["Index"]) else { return nil }
                let codec = s["Codec"] as? String ?? "srt"
                let path = (s["DeliveryUrl"] as? String)?.nilIfEmpty
                    ?? "Videos/\(Self.enc(id))/\(Self.enc(versionId))/Subtitles/\(index)/Stream.\(Self.enc(codec))"
                return MediaServerSubtitle(id: String(index), language: s["Language"] as? String,
                                           title: s["DisplayTitle"] as? String ?? s["Title"] as? String, path: path)
            }
            return v
        }
        return item
    }

    private func plexItem(_ raw: JSON) -> MediaServerItem? {
        let kinds: [String: MediaServerItem.Kind] = ["movie": .movie, "show": .series, "season": .season, "episode": .episode]
        guard let type = raw["type"] as? String, let kind = kinds[type], let id = Self.string(raw["ratingKey"]) else { return nil }
        var item = MediaServerItem(id: id, connectionId: connectionId, kind: kind, title: raw["title"] as? String ?? "Untitled")
        item.year = Self.int(raw["year"])
        item.overview = (raw["summary"] as? String)?.nilIfEmpty
        item.posterPath = raw["thumb"] as? String
        item.backdropPath = raw["art"] as? String
        let guids = (raw["Guid"] as? [JSON] ?? []).compactMap { $0["id"] as? String }
        item.imdbId = guids.first { $0.hasPrefix("imdb://") }.map { String($0.dropFirst("imdb://".count)) }
        if kind == .episode {
            item.seriesId = Self.string(raw["grandparentRatingKey"])
            item.seriesTitle = raw["grandparentTitle"] as? String
            item.season = Self.int(raw["parentIndex"])
            item.episode = Self.int(raw["index"])
            item.imdbId = nil      // an episode's own guid is not the show's
        }
        item.runtimeMs = Self.double(raw["duration"])
        item.positionMs = Self.double(raw["viewOffset"]) ?? 0
        item.played = (Self.int(raw["viewCount"]) ?? 0) > 0
        for media in raw["Media"] as? [JSON] ?? [] {
            for part in media["Part"] as? [JSON] ?? [] {
                guard let key = part["key"] as? String else { continue }
                var v = MediaServerVersion(id: key, name: media["title"] as? String ?? media["editionTitle"] as? String)
                v.container = media["container"] as? String ?? part["container"] as? String
                v.videoCodec = media["videoCodec"] as? String
                v.resolution = Self.string(media["videoResolution"]).map { $0 == "4k" ? "4K" : "\($0)p" }
                v.sizeBytes = Self.double(part["size"]).map { Int64($0) }
                item.versions.append(v)
            }
        }
        return item
    }
}
