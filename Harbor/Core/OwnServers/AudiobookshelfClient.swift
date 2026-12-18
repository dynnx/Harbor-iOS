import Foundation

struct AudioLibrary: Hashable, Identifiable, Codable, Sendable {
    var id: String
    var name: String
    var isPodcasts: Bool
}

/// A book or a podcast on the server.
struct AudioTitle: Hashable, Identifiable, Codable, Sendable {
    /// The server's own id.
    var id: String
    var serverId: String
    var title: String
    var author: String?
    var narrator: String?
    var series: String?
    var about: String?
    var year: String?
    var cover: String?
    var duration: Double?
    var isPodcast = false
    var episodeCount: Int?
    /// Set where a list is about one episode.
    var episode: AudioEpisode?
    var rowId: String { episode.map { "\(id)/\($0.id)" } ?? id }
}

struct AudioEpisode: Hashable, Identifiable, Codable, Sendable {
    var id: String
    var title: String
    var about: String?
    var publishedAt: Date?
    var duration: Double?
}

struct AudioChapter: Hashable, Identifiable, Codable, Sendable {
    var id: Int
    var title: String
    var start: Double
    var end: Double
}

struct AudioProgress: Hashable, Codable, Sendable {
    var time: Double
    var fraction: Double
    var isFinished: Bool
    var updatedAt: Date
}

struct AudioTrack: Hashable, Sendable {
    var url: URL
    var headers: [String: String]
    var start: Double
    var duration: Double
}

/// What the server opened for playing.
struct AudioPlaySession: Sendable {
    var id: String
    var tracks: [AudioTrack]
    var chapters: [AudioChapter]
    var duration: Double
    var time: Double
}

struct AudioDetail: Sendable {
    var title: AudioTitle
    var chapters: [AudioChapter]
    var episodes: [AudioEpisode]
    /// By episode id; "" is the book itself.
    var progress: [String: AudioProgress]
}

/// Audiobookshelf (audiobookshelf.org), through its API.
actor AudiobookshelfClient: OwnServerFiles {
    static let pageSize = 50
    nonisolated let serverId: String
    private let http: OwnServerHTTP
    private var token: String?
    private var refreshToken: String?
    private let username: String?
    private let password: String?
    private var refreshing: Task<String, Error>?
    /// Called when the server swaps the tokens, so the new ones are kept.
    private let onTokens: @Sendable (OwnServerSecret) -> Void

    init(serverId: String, base: URL, username: String? = nil, secret: OwnServerSecret, onTokens: @escaping @Sendable (OwnServerSecret) -> Void = { _ in }) {
        self.serverId = serverId
        http = OwnServerHTTP(base: base)
        token = secret.key
        refreshToken = secret.refresh
        self.username = username
        password = secret.password?.nilIfEmpty
        self.onTokens = onTokens
    }

    static func answers(at base: URL) async -> Bool {
        let http = OwnServerHTTP(base: base)
        guard let r = try? await http.send(http.url("/ping"), timeout: 8), r.http.statusCode == 200 else { return false }
        return J.bool(J.object(try? JSONSerialization.jsonObject(with: r.data))["success"])
    }

    /// The password is kept with the tokens: they run out, and another device of the person's can't use them.
    static func signIn(base: URL, username: String, password: String) async throws -> OwnServerSecret {
        let http = OwnServerHTTP(base: base)
        let r = try await http.send(http.url("/login"), method: "POST", headers: ["x-return-tokens": "true"], body: .json(["username": username, "password": password]))
        if [400, 401, 403].contains(r.http.statusCode) { throw OwnServerError.signIn }
        guard (200..<300).contains(r.http.statusCode) else { throw r.http.statusCode == 404 ? OwnServerError.wrongServer(.audiobookshelf) : OwnServerError.status(r.http.statusCode) }
        let user = J.object(J.object(try? JSONSerialization.jsonObject(with: r.data))["user"])
        guard let token = J.text(user["accessToken"]) ?? J.text(user["token"]) else { throw OwnServerError.wrongServer(.audiobookshelf) }
        return OwnServerSecret(password: password, key: token, refresh: J.text(user["accessToken"]) == nil ? nil : J.text(user["refreshToken"]))
    }

    private func renew() async throws -> String {
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            do { return try await swapTokens() } catch let error as OwnServerError where error.kind == .signIn && password != nil {
                let made = try await Self.signIn(base: http.base, username: username ?? "", password: password ?? "")
                (token, refreshToken) = (made.key, made.refresh)
                onTokens(made)
                return made.key ?? ""
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func swapTokens() async throws -> String {
        guard let refreshToken else { throw OwnServerError.signIn }
        let r = try await http.send(http.url("/auth/refresh"), method: "POST", headers: ["x-refresh-token": refreshToken, "x-return-tokens": "true"])
        guard (200..<300).contains(r.http.statusCode) else { throw OwnServerError.status(r.http.statusCode == 400 ? 401 : r.http.statusCode) }
        let user = J.object(J.object(try? JSONSerialization.jsonObject(with: r.data))["user"])
        guard let fresh = J.text(user["accessToken"]) else { throw OwnServerError.signIn }
        self.token = fresh
        self.refreshToken = J.text(user["refreshToken"]) ?? refreshToken
        onTokens(OwnServerSecret(password: password, key: fresh, refresh: self.refreshToken))
        return fresh
    }

    private func send(_ path: String, _ query: [(String, String)] = [], method: String = "GET", body: OwnServerHTTP.Body = .none) async throws -> (data: Data, http: HTTPURLResponse) {
        let url = http.url(path, query)
        // Taken over from another device: this one hasn't signed in yet.
        if token == nil, password != nil { _ = try await renew() }
        var r = try await http.send(url, method: method, headers: ["Authorization": "Bearer " + (token ?? "")], body: body)
        if r.http.statusCode == 401, refreshToken != nil || password != nil {
            let fresh = try await renew()
            r = try await http.send(url, method: method, headers: ["Authorization": "Bearer " + fresh], body: body)
        }
        return r
    }

    private func json(_ path: String, _ query: [(String, String)] = [], method: String = "GET", body: OwnServerHTTP.Body = .none) async throws -> Any {
        let r = try await send(path, query, method: method, body: body)
        guard (200..<300).contains(r.http.statusCode) else { throw OwnServerError.status(r.http.statusCode) }
        return (try? JSONSerialization.jsonObject(with: r.data, options: .fragmentsAllowed)) ?? JSONObject()
    }

    func test() async throws -> (name: String?, summary: String) {
        let me = J.object(try await json("/api/me"))
        guard let name = J.text(me["username"]) else { throw OwnServerError.wrongServer(.audiobookshelf) }
        let count = try await libraries().count
        return (name, count == 1 ? "1 library" : "\(count) libraries")
    }

    // MARK: Browsing

    func libraries() async throws -> [AudioLibrary] {
        J.list(J.object(try await json("/api/libraries"))["libraries"])
            .sorted { (J.int($0["displayOrder"]) ?? 0) < (J.int($1["displayOrder"]) ?? 0) }
            .compactMap { l in J.text(l["id"]).map { AudioLibrary(id: $0, name: J.text(l["name"]) ?? "Library", isPodcasts: J.text(l["mediaType"]) == "podcast") } }
    }

    func titles(_ library: AudioLibrary, page: Int) async throws -> (items: [AudioTitle], more: Bool) {
        let answer = J.object(try await json("/api/libraries/\(library.id)/items", [("limit", String(Self.pageSize)), ("page", String(page)), ("sort", "media.metadata.title"), ("minified", "1")]))
        let rows = J.list(answer["results"])
        return (rows.compactMap(title), (page + 1) * Self.pageSize < (J.int(answer["total"]) ?? 0) && !rows.isEmpty)
    }

    func search(_ query: String, in library: AudioLibrary) async throws -> [AudioTitle] {
        let answer = J.object(try await json("/api/libraries/\(library.id)/search", [("q", query), ("limit", "40")]))
        return (J.list(answer["book"]) + J.list(answer["podcast"])).compactMap { title(J.object($0["libraryItem"])) }
    }

    func inProgress() async throws -> [AudioTitle] {
        J.list(J.object(try await json("/api/me/items-in-progress", [("limit", "20")]))["libraryItems"]).compactMap { row in
            guard var t = title(row) else { return nil }
            t.episode = episode(J.object(row["recentEpisode"]))
            return t
        }
    }

    private func title(_ o: JSONObject) -> AudioTitle? {
        guard let id = J.text(o["id"]) else { return nil }
        let media = J.object(o["media"]), meta = J.object(media["metadata"])
        func names(_ v: Any?) -> String? {
            ((v as? [String]) ?? J.list(v).compactMap { J.text($0["name"]) }).joined(separator: ", ").nilIfEmpty
        }
        var t = AudioTitle(id: id, serverId: serverId, title: J.text(meta["title"]) ?? "Untitled")
        t.isPodcast = J.text(o["mediaType"]) == "podcast"
        t.author = J.text(meta["authorName"]) ?? names(meta["authors"]) ?? J.text(meta["author"])
        t.narrator = J.text(meta["narratorName"]) ?? names(meta["narrators"])
        t.series = J.text(meta["seriesName"]) ?? names(meta["series"])
        t.about = J.plain(J.text(meta["description"]))
        t.year = J.text(meta["publishedYear"])
        t.duration = J.double(media["duration"]).flatMap { $0 > 0 ? $0 : nil }
        t.episodeCount = J.int(media["numEpisodes"])
        t.cover = OwnServerImage.url(serverId, "/api/items/\(id)/cover?width=600")
        return t
    }

    private func episode(_ o: JSONObject) -> AudioEpisode? {
        guard let id = J.text(o["id"]) else { return nil }
        let published = J.double(o["publishedAt"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        return AudioEpisode(id: id, title: J.text(o["title"]) ?? "Episode", about: J.plain(J.text(o["description"]) ?? J.text(o["subtitle"])), publishedAt: published,
                            duration: J.double(o["duration"]) ?? J.double(J.object(o["audioFile"])["duration"]))
    }

    private static func chapters(_ v: Any?) -> [AudioChapter] {
        J.list(v).enumerated().compactMap { i, c in
            guard let start = J.double(c["start"]), let end = J.double(c["end"]), end > start else { return nil }
            return AudioChapter(id: i, title: J.text(c["title"]) ?? "Chapter \(i + 1)", start: start, end: end)
        }
    }

    private static func progress(_ o: JSONObject) -> AudioProgress? {
        guard let time = J.double(o["currentTime"]) else { return nil }
        return AudioProgress(time: time, fraction: min(1, max(0, J.double(o["progress"]) ?? 0)), isFinished: J.bool(o["isFinished"]),
                             updatedAt: Date(timeIntervalSince1970: (J.double(o["lastUpdate"]) ?? 0) / 1000))
    }

    func detail(_ id: String) async throws -> AudioDetail {
        let row = J.object(try await json("/api/items/\(id)", [("expanded", "1"), ("include", "progress")]))
        guard let t = title(row) else { throw OwnServerError.odd }
        let media = J.object(row["media"])
        var marks: [String: AudioProgress] = [:]
        if t.isPodcast {
            for p in J.list(J.object(try? await json("/api/me"))["mediaProgress"]) where J.text(p["libraryItemId"]) == id {
                if let e = J.text(p["episodeId"]), let m = Self.progress(p) { marks[e] = m }
            }
        } else if let m = Self.progress(J.object(row["userMediaProgress"])) { marks[""] = m }
        let episodes = J.list(media["episodes"]).compactMap(episode).sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        return AudioDetail(title: t, chapters: Self.chapters(media["chapters"]), episodes: episodes, progress: marks)
    }

    func progress(_ id: String, episode: String?) async -> AudioProgress? {
        Self.progress(J.object(try? await json("/api/me/progress/\(id)" + (episode.map { "/\($0)" } ?? ""))))
    }

    // MARK: Playing

    /// What the iPhone plays by itself; the server converts the rest.
    private static let plays = ["audio/mpeg", "audio/mp4", "audio/aac", "audio/x-aac", "audio/flac", "audio/x-flac", "audio/wav", "audio/x-wav", "audio/aiff", "audio/x-aiff", "audio/x-caf"]

    func startPlaying(_ id: String, episode: String?, device: String) async throws -> AudioPlaySession {
        let body: [String: Any] = ["deviceInfo": ["clientName": "Harbor", "deviceId": device], "mediaPlayer": "AVPlayer", "supportedMimeTypes": Self.plays, "forceDirectPlay": false, "forceTranscode": false]
        let s = J.object(try await json("/api/items/\(id)/play" + (episode.map { "/\($0)" } ?? ""), method: "POST", body: .json(body)))
        guard let session = J.text(s["id"]) else { throw OwnServerError.odd }
        let tracks = J.list(s["audioTracks"]).compactMap { t -> AudioTrack? in
            guard let path = J.text(t["contentUrl"]) else { return nil }
            let link = path.hasPrefix("/") ? http.url(path) : URL(string: path).flatMap(http.own)
            guard let url = link else { return nil }
            // Tracks under /public are opened by the session's own id and need no sign-in.
            let open = path.contains("/public/")
            return AudioTrack(url: url, headers: open ? [:] : ["Authorization": "Bearer " + (token ?? "")], start: J.double(t["startOffset"]) ?? 0, duration: J.double(t["duration"]) ?? 0)
        }.sorted { $0.start < $1.start }
        guard !tracks.isEmpty else { throw OwnServerError(kind: .unsupported, message: "There is no audio in this title.") }
        let total = J.double(s["duration"]) ?? tracks.last.map { $0.start + $0.duration } ?? 0
        return AudioPlaySession(id: session, tracks: tracks, chapters: Self.chapters(s["chapters"]), duration: total, time: J.double(s["currentTime"]) ?? 0)
    }

    /// `listened` is the time since the last report. False when the server has forgotten the session.
    func report(_ session: String, time: Double, listened: Double, duration: Double, closing: Bool) async -> Bool {
        let body: [String: Any] = ["currentTime": time, "timeListened": listened, "duration": duration]
        guard let r = try? await send("/api/session/\(session)/" + (closing ? "close" : "sync"), method: "POST", body: .json(body)) else { return false }
        return (200..<300).contains(r.http.statusCode)
    }

    @discardableResult
    func setProgress(_ id: String, episode: String?, time: Double, duration: Double, finished: Bool) async -> Bool {
        let body: [String: Any] = ["currentTime": time, "duration": duration, "progress": finished ? 1 : (duration > 0 ? min(1, time / duration) : 0), "isFinished": finished]
        guard let r = try? await send("/api/me/progress/\(id)" + (episode.map { "/\($0)" } ?? ""), method: "PATCH", body: .json(body)) else { return false }
        return (200..<300).contains(r.http.statusCode)
    }

    func file(_ path: String) async throws -> Data {
        let r = try await send(path)
        guard (200..<300).contains(r.http.statusCode) else { throw OwnServerError.status(r.http.statusCode) }
        return r.data
    }
}
