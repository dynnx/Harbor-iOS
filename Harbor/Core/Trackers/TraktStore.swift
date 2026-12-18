import Foundation
import Observation

/// Trakt account: device-code sign-in, token refresh, scrobbling, history, watchlist and recommendations.
///
/// Two ways to connect, matching what is possible without shipping a client secret:
/// - Harbor's Trakt app (what desktop Harbor does): the public client id plus Harbor's token
///   service, which holds the secret and only ever sees the device code / refresh token.
/// - Your own Trakt API app: client id and secret typed in Settings and kept in the Keychain,
///   talking to Trakt directly.
@MainActor
@Observable
final class TraktStore {
    private(set) static var shared = TraktStore()
    static func useActiveProfile() { shared = TraktStore() }
    @ObservationIgnored private let space = ProfileSpace.current

    struct Session: Codable, Equatable {
        var accessToken: String
        var refreshToken: String
        var createdAt: Double
        var expiresIn: Double
        var username: String?
        /// The app the tokens were issued to; every later call must use the same one.
        var clientId: String
        var ownApp: Bool

        var expiresAt: Double { createdAt + expiresIn }
    }

    enum ScrobbleAction: String { case start, pause, stop }
    enum ScrobbleOutcome { case recorded, alreadyRecorded, failed }

    // Desktop Harbor's public identifiers (src/lib/trakt/config.ts). The client id is sent
    // as a plain header on every request; the secret never leaves Harbor's token service.
    private static let api = "https://api.trakt.tv"
    private static let harborClientId = "wL17DxIVWSRSKgCXLJGnRvwT2c8vUcqUtxSo5u4Mt7Q"
    private static let harborDeviceTokenURL = "https://harborcommunity.site/api/trakt/device-token"
    private static let harborTokenURL = "https://harborcommunity.site/api/trakt/token"
    private static let refreshThreshold: Double = 14 * 24 * 3600
    private static let vaultKey = "trakt.session"
    private static let recsFile = "trakt-recommendations.json"

    private(set) var session: Session?
    private(set) var signIn: TrackerSignIn = .idle
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var lastError: String?

    /// Personal picks from Trakt, movies and shows interleaved. Empty when signed out.
    private(set) var recommendations: [MetaItem] = []
    private(set) var recommendedMovies: [MetaItem] = []
    private(set) var recommendedShows: [MetaItem] = []

    // Settings (kept here rather than in AppSettings).
    var useOwnApp: Bool { didSet { defaults.set(useOwnApp, forKey: "trakt.useOwnApp") } }
    var ownClientId: String { didSet { TrackerVault.setString(ownClientId, space.vault("trakt.clientId")) } }
    var ownClientSecret: String { didSet { TrackerVault.setString(ownClientSecret, space.vault("trakt.clientSecret")) } }
    var scrobbleEnabled: Bool { didSet { defaults.set(scrobbleEnabled, forKey: "trakt.scrobble") } }
    var syncWatchlist: Bool { didSet { defaults.set(syncWatchlist, forKey: "trakt.syncWatchlist") } }
    var importLibrary: Bool { didSet { defaults.set(importLibrary, forKey: "trakt.importLibrary") } }

    @ObservationIgnored private let defaults = ProfileSpace.current.defaults
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Session?, Never>?

    private init() {
        let d = ProfileSpace.current.defaults
        useOwnApp = d.bool(forKey: "trakt.useOwnApp")
        ownClientId = TrackerVault.string(ProfileSpace.current.vault("trakt.clientId"))
        ownClientSecret = TrackerVault.string(ProfileSpace.current.vault("trakt.clientSecret"))
        scrobbleEnabled = d.object(forKey: "trakt.scrobble") as? Bool ?? true
        syncWatchlist = d.object(forKey: "trakt.syncWatchlist") as? Bool ?? true
        importLibrary = d.object(forKey: "trakt.importLibrary") as? Bool ?? true
        session = TrackerVault.load(Session.self, ProfileSpace.current.vault(Self.vaultKey))
        lastSync = d.object(forKey: "trakt.lastSync") as? Date
        if session != nil, let saved = Storage.load([[MetaItem]].self, from: ProfileSpace.current.file(Self.recsFile)), saved.count == 2 {
            recommendedMovies = saved[0]
            recommendedShows = saved[1]
            recommendations = Self.interleave(saved[0], saved[1])
        }
    }

    var isConnected: Bool {
        guard let s = session else { return false }
        return Date().timeIntervalSince1970 < s.expiresAt + Self.refreshThreshold
    }
    var username: String? { session?.username }
    var hasOwnCredentials: Bool { !ownClientId.isEmpty && !ownClientSecret.isEmpty }

    private func setSession(_ s: Session?) {
        session = s
        TrackerVault.save(s, space.vault(Self.vaultKey))
    }

    /// The sign-in as `key|trakt` in the sealed sync file. Tokens from the person's own Trakt app only work where that app is set up too.
    var sharedSession: LinkValue? {
        guard let s = session, !s.accessToken.isEmpty else { return nil }
        var out: [String: LinkValue] = ["accessToken": .string(s.accessToken), "refreshToken": .string(s.refreshToken),
                                        "createdAt": .number(s.createdAt), "expiresIn": .number(s.expiresIn)]
        if let name = s.username { out["username"] = .string(name) }
        if s.ownApp { out["own"] = .bool(true); out["clientId"] = .string(s.clientId) }
        return .object(out)
    }
    /// A newer pair from another device. A sign-out there is never one here.
    func adoptShared(_ value: LinkValue) {
        guard let access = value["accessToken"]?.token, let refresh = value["refreshToken"]?.token,
              let created = value["createdAt"]?.number, let lasts = value["expiresIn"]?.number, created > 0, lasts > 0 else { return }
        let own = value["own"]?.bool == true
        let clientId = own ? (value["clientId"]?.token ?? "") : Self.harborClientId
        guard !own || (hasOwnCredentials && clientId == ownClientId) else { return }
        if let held = session, held.accessToken == access || held.createdAt > created { return }
        setSession(Session(accessToken: access, refreshToken: refresh, createdAt: created, expiresIn: lasts,
                           username: value["username"]?.text(100), clientId: clientId, ownApp: own))
    }

    // MARK: Sign in

    /// Starts the device-code flow: shows a code to type at trakt.tv/activate and polls for the grant.
    func beginSignIn() {
        pollTask?.cancel()
        let own = useOwnApp
        let clientId = own ? ownClientId : Self.harborClientId
        let secret = ownClientSecret
        if own && !hasOwnCredentials {
            signIn = .failed("Enter the client ID and client secret of your Trakt API app first.")
            return
        }
        signIn = .working
        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await TrackerHTTP.send(URL(string: Self.api + "/oauth/device/code")!, method: "POST",
                                                     body: .json(["client_id": clientId]))
                guard res.ok, let device = res.dict["device_code"] as? String, let user = res.dict["user_code"] as? String else {
                    throw TrackerError.rejected(res.status == 403 || res.status == 401
                        ? "Trakt didn't accept that client ID."
                        : "Trakt couldn't start the sign-in (\(res.status)).")
                }
                let verify = URL(string: res.dict["verification_url"] as? String ?? "") ?? URL(string: "https://trakt.tv/activate")!
                let code = TrackerDeviceCode(
                    userCode: user, verificationURL: verify,
                    directURL: URL(string: "https://trakt.tv/activate/\(user)"),
                    expiresAt: Date().addingTimeInterval((res.dict["expires_in"] as? Double) ?? 600),
                    interval: max((res.dict["interval"] as? Double) ?? 5, 1), deviceCode: device)
                self.signIn = .waiting(code)
                try await self.poll(code, clientId: clientId, secret: secret, own: own)
            } catch is CancellationError {
            } catch {
                self.signIn = .failed(error.localizedDescription)
            }
        }
    }

    func cancelSignIn() {
        pollTask?.cancel()
        pollTask = nil
        signIn = .idle
    }

    private func poll(_ code: TrackerDeviceCode, clientId: String, secret: String, own: Bool) async throws {
        var interval = code.interval
        while Date() < code.expiresAt {
            try await Task.sleep(for: .seconds(interval))
            let res: TrackerResponse
            do {
                if own {
                    res = try await TrackerHTTP.send(URL(string: Self.api + "/oauth/device/token")!, method: "POST",
                                                     body: .json(["code": code.deviceCode, "client_id": clientId, "client_secret": secret]))
                } else {
                    res = try await TrackerHTTP.send(URL(string: Self.harborDeviceTokenURL)!, method: "POST",
                                                     body: .json(["code": code.deviceCode]))
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue    // a dropped poll says nothing about the grant
            }
            switch res.status {
            case 200:
                guard var s = Self.session(from: res.dict, username: nil, clientId: clientId, own: own) else {
                    throw TrackerError.rejected("Trakt sent an incomplete sign-in. Try again.")
                }
                setSession(s)
                if let me = try? await request("/users/me"), let name = me.dict["username"] as? String {
                    s.username = name
                    if session?.accessToken == s.accessToken { setSession(s) }
                }
                signIn = .idle
                Task { await self.sync() }
                return
            case 400: continue                      // still waiting for the user
            case 429: interval += 5
            case 404: throw TrackerError.rejected("Trakt didn't recognise the code. Start again.")
            case 409: throw TrackerError.rejected("That code was already used. Start again.")
            case 410: throw TrackerError.rejected("The code expired. Start again.")
            case 418: throw TrackerError.rejected("The sign-in was declined on Trakt.")
            case 401 where own, 403 where own: throw TrackerError.rejected("Trakt didn't accept that client ID and secret.")
            default: throw TrackerError.rejected("Sign-in failed (\(res.status)). Try again.")
            }
        }
        throw TrackerError.rejected("The code expired. Start again.")
    }

    private static func session(from d: [String: Any], username: String?, clientId: String, own: Bool) -> Session? {
        guard let access = d["access_token"] as? String, let refresh = d["refresh_token"] as? String else { return nil }
        return Session(accessToken: access, refreshToken: refresh,
                       createdAt: (d["created_at"] as? Double) ?? Date().timeIntervalSince1970,
                       expiresIn: (d["expires_in"] as? Double) ?? 7 * 24 * 3600,
                       username: username, clientId: clientId, ownApp: own)
    }

    func signOut() {
        cancelSignIn()
        if let s = session, s.ownApp, hasOwnCredentials {
            // Revoking needs the secret, so it is only possible with the user's own app.
            let body = ["token": s.accessToken, "client_id": s.clientId, "client_secret": ownClientSecret]
            Task { _ = try? await TrackerHTTP.send(URL(string: Self.api + "/oauth/revoke")!, method: "POST", body: .json(body)) }
        }
        setSession(nil)
        recommendations = []; recommendedMovies = []; recommendedShows = []
        Storage.remove(space.file(Self.recsFile))
        lastSync = nil; lastError = nil
        defaults.removeObject(forKey: "trakt.lastSync")
    }

    // MARK: Requests

    /// One refresh at a time; concurrent 401s share it. A transport failure keeps the session,
    /// only Trakt's own refusal ends it (a refresh token is spent once rejected).
    private func refreshed() async -> Session? {
        if let running = refreshTask { return await running.value }
        let task = Task<Session?, Never> { [weak self] in
            guard let self, let current = self.session else { return nil }
            let res: TrackerResponse
            do {
                if current.ownApp {
                    guard self.hasOwnCredentials else { return nil }
                    res = try await TrackerHTTP.send(URL(string: Self.api + "/oauth/token")!, method: "POST", body: .json([
                        "refresh_token": current.refreshToken, "client_id": current.clientId,
                        "client_secret": self.ownClientSecret, "redirect_uri": "urn:ietf:wg:oauth:2.0:oob",
                        "grant_type": "refresh_token"]))
                } else {
                    res = try await TrackerHTTP.send(URL(string: Self.harborTokenURL)!, method: "POST", body: .json([
                        "refresh_token": current.refreshToken, "grant_type": "refresh_token"]))
                }
            } catch {
                return nil
            }
            guard self.session == current else { return nil }
            guard res.ok, let next = Self.session(from: res.dict, username: current.username,
                                                  clientId: current.clientId, own: current.ownApp) else {
                if [400, 401, 403].contains(res.status) { self.setSession(nil) }
                return nil
            }
            self.setSession(next)
            return next
        }
        refreshTask = task
        let out = await task.value
        refreshTask = nil
        return out
    }

    private func perform(_ path: String, method: String, body: Any?) async throws -> TrackerResponse {
        guard let s = session, let url = URL(string: Self.api + path) else { throw TrackerError.notConnected }
        return try await TrackerHTTP.send(url, method: method, headers: [
            "trakt-api-version": "2", "trakt-api-key": s.clientId, "Authorization": "Bearer \(s.accessToken)",
        ], body: body.map { .json($0) } ?? .none)
    }

    @discardableResult
    func request(_ path: String, method: String = "GET", body: Any? = nil) async throws -> TrackerResponse {
        guard let s = session else { throw TrackerError.notConnected }
        // Renew ahead of expiry so a long-idle install doesn't lose the grant.
        if Date().timeIntervalSince1970 > s.expiresAt - Self.refreshThreshold { _ = await refreshed() }
        var res = try await perform(path, method: method, body: body)
        if res.status == 401, await refreshed() != nil {
            res = try await perform(path, method: method, body: body)
        }
        if res.status == 429 {
            try await Task.sleep(for: .seconds(res.retryAfter))
            res = try await perform(path, method: method, body: body)
        }
        guard res.ok else { throw TrackerError.http(res.status, "") }
        return res
    }

    /// Reads every page of a list endpoint.
    private func pages(_ path: String, limit: Int = 500, maxPages: Int = 10) async throws -> [[String: Any]] {
        var out: [[String: Any]] = []
        let sep = path.contains("?") ? "&" : "?"
        for page in 1...maxPages {
            let res = try await request("\(path)\(sep)page=\(page)&limit=\(limit)")
            out += res.list
            let total = Int(res.header("X-Pagination-Page-Count") ?? "") ?? 1
            if page >= total || res.list.isEmpty { break }
        }
        return out
    }

    // MARK: Identity

    private static func ids(_ t: TrackerTarget) -> [String: Any]? {
        if let imdb = t.imdb { return ["imdb": imdb] }
        if let tmdb = t.tmdb { return ["tmdb": tmdb] }
        return nil
    }

    /// Trakt numbers episodes by the aired season, which anime-catalog ids (Kitsu, MAL) don't carry.
    func canTrack(_ t: TrackerTarget) -> Bool { t.animeId == nil && Self.ids(t) != nil }

    // MARK: Scrobble

    func scrobble(_ action: ScrobbleAction, target t: TrackerTarget, progress: Double) async -> ScrobbleOutcome {
        guard isConnected, canTrack(t), let ids = Self.ids(t) else { return .failed }
        var body: [String: Any] = ["progress": (min(max(progress, 0), 100) * 100).rounded() / 100]
        switch t.kind {
        case .movie: body["movie"] = ["ids": ids]
        case .episode:
            body["show"] = ["ids": ids]
            body["episode"] = ["season": t.season ?? 1, "number": t.episode ?? 1]
        }
        for attempt in 0..<2 {
            do {
                let res = try await request("/scrobble/\(action.rawValue)", method: "POST", body: body)
                // Below Trakt's own threshold a stop is acknowledged as a pause, not a history write.
                if action == .stop, (res.dict["action"] as? String) != "scrobble" { return .failed }
                return .recorded
            } catch let error as TrackerError {
                if action == .stop, error.status == 409 { return .alreadyRecorded }
                if action == .stop, attempt == 0 { try? await Task.sleep(for: .milliseconds(800)); continue }
                return .failed
            } catch {
                return .failed
            }
        }
        return .failed
    }

    // MARK: History

    private static func historyBody(_ targets: [TrackerTarget]) -> [String: Any] {
        var movies: [[String: Any]] = []
        var shows: [String: (ids: [String: Any], seasons: [Int: Set<Int>])] = [:]
        for t in targets {
            guard t.animeId == nil, let ids = ids(t) else { continue }
            switch t.kind {
            case .movie: movies.append(["ids": ids])
            case .episode:
                let key = t.imdb ?? "tmdb:\(t.tmdb ?? 0)"
                var show = shows[key] ?? (ids, [:])
                show.seasons[t.season ?? 1, default: []].insert(t.episode ?? 1)
                shows[key] = show
            }
        }
        var body: [String: Any] = [:]
        if !movies.isEmpty { body["movies"] = movies }
        if !shows.isEmpty {
            body["shows"] = shows.values.map { show -> [String: Any] in
                ["ids": show.ids, "seasons": show.seasons.sorted { $0.key < $1.key }.map { season, eps -> [String: Any] in
                    ["number": season, "episodes": eps.sorted().map { ["number": $0] }]
                }]
            }
        }
        return body
    }

    /// Adds to (or removes from) watched history. Returns true when Trakt matched at least one item.
    @discardableResult
    func setWatched(_ watched: Bool, targets: [TrackerTarget]) async -> Bool {
        guard isConnected else { return false }
        let body = Self.historyBody(targets)
        guard !body.isEmpty else { return false }
        do {
            let res = try await request(watched ? "/sync/history" : "/sync/history/remove", method: "POST", body: body)
            // Trakt answers 200 even for a miss (listed under not_found), so count what landed.
            let buckets = watched ? ["added", "existing"] : ["deleted"]
            let count = buckets.reduce(0) { sum, name in
                let b = res.dict[name] as? [String: Any] ?? [:]
                return sum + ((b["movies"] as? Int) ?? 0) + ((b["episodes"] as? Int) ?? 0)
            }
            return count > 0
        } catch {
            return false
        }
    }

    // MARK: Watchlist

    @discardableResult
    func setWatchlist(_ inList: Bool, meta: MetaItem) async -> Bool {
        guard isConnected, meta.type == "movie" || meta.type == "series" || meta.type == "anime" else { return false }
        var ids: [String: Any]?
        let head = meta.id.split(separator: ":").first.map(String.init) ?? ""
        if TrackerTarget.isImdb(head) { ids = ["imdb": head] }
        else if TrackerTarget.isImdb(meta.imdbId), let imdb = meta.imdbId { ids = ["imdb": imdb] }
        else if head == "tmdb", let n = meta.id.split(separator: ":").dropFirst().compactMap({ Int($0) }).first { ids = ["tmdb": n] }
        guard let ids else { return false }
        let bucket = meta.type == "movie" ? "movies" : "shows"
        do {
            try await request(inList ? "/sync/watchlist" : "/sync/watchlist/remove", method: "POST", body: [bucket: [["ids": ids]]])
            return true
        } catch {
            return false
        }
    }

    // MARK: Pull

    private static func poster(_ imdb: String?) -> String? {
        imdb.map { "https://images.metahub.space/poster/medium/\($0)/img" }
    }
    private static func background(_ imdb: String?) -> String? {
        imdb.map { "https://images.metahub.space/background/medium/\($0)/img" }
    }

    /// The app's meta id for a Trakt node: IMDb when present, else the "tmdb:<id>" form TMDB rows use.
    private static func metaId(_ node: [String: Any]) -> (id: String, imdb: String?)? {
        let ids = node["ids"] as? [String: Any] ?? [:]
        if let imdb = (ids["imdb"] as? String)?.lowercased(), TrackerTarget.isImdb(imdb) { return (imdb, imdb) }
        if let tmdb = ids["tmdb"] as? Int { return ("tmdb:\(tmdb)", nil) }
        return nil
    }

    private static func meta(_ node: [String: Any], type: String) -> MetaItem? {
        guard let m = metaId(node), let title = node["title"] as? String, !title.isEmpty else { return nil }
        var item = MetaItem(id: m.id, type: type, name: title, poster: poster(m.imdb), background: background(m.imdb))
        if let year = node["year"] as? Int { item.releaseInfo = String(year) }
        if let overview = node["overview"] as? String, !overview.isEmpty { item.description = overview }
        item.imdbId = m.imdb
        return item
    }

    private static func interleave(_ a: [MetaItem], _ b: [MetaItem]) -> [MetaItem] {
        var out: [MetaItem] = []
        for i in 0..<max(a.count, b.count) {
            if i < a.count { out.append(a[i]) }
            if i < b.count { out.append(b[i]) }
        }
        return out
    }

    /// Movie and show recommendations for the signed-in account.
    func refreshRecommendations() async {
        guard isConnected else { return }
        async let m = try? request("/recommendations/movies?limit=40&ignore_collected=true&extended=full")
        async let s = try? request("/recommendations/shows?limit=40&ignore_collected=true&extended=full")
        let (movies, shows) = await (m, s)
        guard movies != nil || shows != nil, isConnected else { return }
        if let movies { recommendedMovies = movies.list.compactMap { Self.meta($0, type: "movie") } }
        if let shows { recommendedShows = shows.list.compactMap { Self.meta($0, type: "series") } }
        recommendations = Self.interleave(recommendedMovies, recommendedShows)
        Storage.save([recommendedMovies, recommendedShows], to: space.file(Self.recsFile))
    }

    /// Syncs at most once per `interval`; called on launch.
    func syncIfStale(_ interval: TimeInterval = 30 * 60) async {
        guard isConnected else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < interval { return }
        await sync()
    }

    /// Pulls watchlist, watched history and paused playback into the library, and refreshes recommendations.
    /// The merge is additive: nothing local is removed because it is missing on Trakt.
    func sync() async {
        guard isConnected, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }
        do {
            var remote: [String: LibraryEntry] = [:]
            func entry(_ node: [String: Any], type: String) -> LibraryEntry? {
                guard let m = Self.metaId(node) else { return nil }
                if let e = remote[m.id] { return e }
                return LibraryEntry(id: m.id, type: type, name: node["title"] as? String ?? "",
                                    poster: Self.poster(m.imdb), background: Self.background(m.imdb),
                                    addedAt: .distantPast)
            }

            if syncWatchlist {
                for row in try await pages("/sync/watchlist/movies,shows?sort_by=added&sort_how=desc") {
                    let isMovie = (row["type"] as? String) == "movie"
                    guard let node = row[isMovie ? "movie" : "show"] as? [String: Any],
                          var e = entry(node, type: isMovie ? "movie" : "series") else { continue }
                    e.inWatchlist = true
                    e.addedAt = TrackerHTTP.date(row["listed_at"]) ?? Date()
                    remote[e.id] = e
                }
            }

            if importLibrary {
                for row in try await request("/sync/watched/movies").list {
                    guard let node = row["movie"] as? [String: Any], var e = entry(node, type: "movie") else { continue }
                    e.watched.insert(e.id)
                    e.lastWatched = TrackerHTTP.date(row["last_watched_at"]) ?? e.lastWatched
                    remote[e.id] = e
                }
                for row in try await request("/sync/watched/shows").list {
                    // Episode ids are "<imdb>:<season>:<episode>", so a show without an IMDb id can't be mapped.
                    guard let node = row["show"] as? [String: Any], var e = entry(node, type: "series"),
                          TrackerTarget.isImdb(e.id) else { continue }
                    for season in row["seasons"] as? [[String: Any]] ?? [] {
                        guard let s = season["number"] as? Int else { continue }
                        for ep in season["episodes"] as? [[String: Any]] ?? [] {
                            if let n = ep["number"] as? Int { e.watched.insert("\(e.id):\(s):\(n)") }
                        }
                    }
                    e.lastWatched = TrackerHTTP.date(row["last_watched_at"]) ?? e.lastWatched
                    remote[e.id] = e
                }
                // Paused playback carries a percentage only, so the runtime is a typical one
                // (as on desktop); the player corrects it on the next real report.
                for row in try await request("/sync/playback").list {
                    let pct = (row["progress"] as? Double) ?? 0
                    guard pct >= 1, pct < LibraryStore.finishedRatio * 100 else { continue }
                    let when = TrackerHTTP.date(row["paused_at"]) ?? .distantPast
                    if let episode = row["episode"] as? [String: Any], let node = row["show"] as? [String: Any] {
                        guard var e = entry(node, type: "series"), TrackerTarget.isImdb(e.id),
                              let s = episode["season"] as? Int, let n = episode["number"] as? Int else { continue }
                        let vid = "\(e.id):\(s):\(n)"
                        guard (e.progress?.updatedAt ?? .distantPast) < when else { continue }
                        let p = WatchProgress(videoId: vid, position: pct / 100 * 2640, duration: 2640, season: s, episode: n,
                                              episodeTitle: episode["title"] as? String, updatedAt: when)
                        e.progress = p; e.positions[vid] = p
                        e.lastWatched = max(e.lastWatched ?? .distantPast, when)
                        remote[e.id] = e
                    } else if let node = row["movie"] as? [String: Any], var e = entry(node, type: "movie") {
                        let p = WatchProgress(videoId: e.id, position: pct / 100 * 6300, duration: 6300, updatedAt: when)
                        e.progress = p; e.positions[e.id] = p
                        e.lastWatched = max(e.lastWatched ?? .distantPast, when)
                        remote[e.id] = e
                    }
                }
            }

            if !remote.isEmpty {
                let items = remote.values.map { e -> LibraryEntry in
                    var e = e
                    if e.addedAt == .distantPast { e.addedAt = e.lastWatched ?? Date() }
                    return e
                }
                guard self === Self.shared else { return }     // someone else is watching now
                LibraryStore.shared.merge(remote: items)
            }
            if importLibrary {
                let next = await upNext(within: 120)
                guard self === Self.shared else { return }
                LibraryStore.shared.queueUpNext(next.map { ($0.meta, $0.progress) })
            }
            await refreshRecommendations()
            lastSync = Date()
            defaults.set(lastSync, forKey: "trakt.lastSync")
        } catch is CancellationError {
        } catch {
            lastError = session == nil ? "Trakt signed this device out. Connect again." : error.localizedDescription
        }
    }

    /// Copies the local watchlist up to Trakt (desktop's "Move your watchlist").
    func pushLocalWatchlist() async -> Int {
        guard isConnected else { return 0 }
        var movies: [[String: Any]] = [], shows: [[String: Any]] = []
        for e in LibraryStore.shared.watchlist {
            let head = e.id.split(separator: ":").first.map(String.init) ?? ""
            let ids: [String: Any]
            if TrackerTarget.isImdb(head) { ids = ["imdb": head] }
            else if head == "tmdb", let n = e.id.split(separator: ":").dropFirst().compactMap({ Int($0) }).first { ids = ["tmdb": n] }
            else { continue }
            if e.type == "movie" { movies.append(["ids": ids]) } else { shows.append(["ids": ids]) }
        }
        guard !movies.isEmpty || !shows.isEmpty else { return 0 }
        guard let res = try? await request("/sync/watchlist", method: "POST", body: ["movies": movies, "shows": shows]) else { return 0 }
        let count = ["added", "existing"].reduce(0) { sum, name in
            let b = res.dict[name] as? [String: Any] ?? [:]
            return sum + ((b["movies"] as? Int) ?? 0) + ((b["shows"] as? Int) ?? 0)
        }
        return count
    }
}

// MARK: - Lists to look at

/// A play in someone's Trakt history.
struct TraktPlay: Identifiable, Hashable {
    var id: Int
    var meta: MetaItem
    var season: Int?
    var episode: Int?
    var watchedAt: Date?
}

/// Something with a date: an episode from the person's Trakt calendar, or a release.
struct TraktDated: Hashable {
    var meta: MetaItem
    var date: Date
    var season: Int?
    var episode: Int?
    var title: String?
    var isPremiere = false
}

/// A list on Trakt: the person's own, or somebody's they liked.
struct TraktList: Identifiable, Hashable {
    var id: Int
    var name: String
    var about: String?
    var count: Int
    /// Who made it; nil for the person's own.
    var owner: String?
}

/// The episode Trakt says comes next in a show.
struct TraktUpNext: Identifiable, Hashable {
    var meta: MetaItem
    var season: Int
    var episode: Int
    var title: String?
    var lastWatched: Date
    /// Episodes out and not yet seen.
    var left: Int
    var id: String { meta.id }
    var progress: WatchProgress {
        WatchProgress(videoId: "\(meta.id):\(season):\(episode)", position: 0, duration: 0, season: season, episode: episode,
                      episodeTitle: title, updatedAt: lastWatched, upNext: true)
    }
}

extension TraktStore {
    // MARK: Lists

    private static func list(_ node: [String: Any], mine: Bool) -> TraktList? {
        guard let id = (node["ids"] as? [String: Any])?["trakt"] as? Int, let name = (node["name"] as? String)?.nilIfEmpty else { return nil }
        let user = node["user"] as? [String: Any]
        return TraktList(id: id, name: name, about: (node["description"] as? String)?.nilIfEmpty, count: node["item_count"] as? Int ?? 0,
                         owner: mine ? nil : (user?["name"] as? String)?.nilIfEmpty ?? (user?["username"] as? String) ?? "Trakt")
    }

    /// The person's own lists, then the ones they liked.
    func lists() async throws -> [TraktList] {
        let mine = try await request("/users/me/lists").list.compactMap { Self.list($0, mine: true) }
        let liked = ((try? await pages("/users/likes/lists", limit: 100, maxPages: 3)) ?? []).compactMap { row in
            (row["list"] as? [String: Any]).flatMap { Self.list($0, mine: false) }
        }
        let own = Set(mine.map(\.id))
        return mine + liked.filter { !own.contains($0.id) }
    }

    /// The films and shows on a list, in its own order. Trakt's people, seasons and single episodes are left out.
    func items(of list: TraktList) async throws -> [MetaItem] {
        let base = list.owner == nil ? "/users/me/lists/\(list.id)" : "/lists/\(list.id)"
        var seen = Set<String>()
        return try await pages("\(base)/items/movies,shows", limit: 250, maxPages: 8).compactMap { row in
            let isMovie = (row["type"] as? String) == "movie"
            guard let meta = (row[isMovie ? "movie" : "show"] as? [String: Any]).flatMap({ Self.meta($0, type: isMovie ? "movie" : "series") }),
                  seen.insert(meta.id).inserted else { return nil }
            return meta
        }
    }

    // MARK: Up next

    /// The next episode of the shows watched most recently, by Trakt's own progress. Shows hidden there, or finished, are left out.
    func upNext(within days: Double? = nil, limit: Int = 24) async -> [TraktUpNext] {
        guard isConnected, let rows = (try? await request("/sync/watched/shows?extended=noseasons"))?.list else { return [] }
        let hidden = Set(((try? await pages("/users/hidden/progress_watched?type=show", limit: 100, maxPages: 5)) ?? []).compactMap {
            (($0["show"] as? [String: Any])?["ids"] as? [String: Any])?["trakt"] as? Int
        })
        let oldest = days.map { Date().addingTimeInterval(-$0 * 86_400) } ?? .distantPast
        let shows = rows.compactMap { row -> (trakt: Int, meta: MetaItem, when: Date)? in
            guard let node = row["show"] as? [String: Any], let trakt = (node["ids"] as? [String: Any])?["trakt"] as? Int, !hidden.contains(trakt),
                  let meta = Self.meta(node, type: "series"), TrackerTarget.isImdb(meta.id),
                  let when = TrackerHTTP.date(row["last_watched_at"]), when > oldest else { return nil }
            return (trakt, meta, when)
        }
        .sorted { $0.when > $1.when }.prefix(limit)

        var out: [TraktUpNext] = []
        // A few at a time: Trakt counts requests.
        for start in stride(from: 0, to: shows.count, by: 4) {
            let batch = Array(shows[start..<min(start + 4, shows.count)])
            let found = await withTaskGroup(of: TraktUpNext?.self) { group in
                for show in batch {
                    group.addTask { @MainActor in
                        guard let res = try? await self.request("/shows/\(show.trakt)/progress/watched?hidden=false&specials=false&count_specials=false") else { return nil }
                        return Self.next(res.dict, show.meta, show.when)
                    }
                }
                return await group.reduce(into: [TraktUpNext]()) { if let n = $1 { $0.append(n) } }
            }
            out += found
            if Task.isCancelled { break }
        }
        return out.sorted { $0.lastWatched > $1.lastWatched }
    }

    private static func next(_ progress: [String: Any], _ meta: MetaItem, _ when: Date) -> TraktUpNext? {
        guard let e = progress["next_episode"] as? [String: Any], let season = e["season"] as? Int, season > 0,
              let number = e["number"] as? Int, number > 0 else { return nil }
        let aired = progress["aired"] as? Int ?? 0, done = progress["completed"] as? Int ?? 0
        guard aired == 0 || done < aired else { return nil }
        return TraktUpNext(meta: meta, season: season, episode: number, title: (e["title"] as? String)?.nilIfEmpty,
                           lastWatched: TrackerHTTP.date(progress["last_watched_at"]) ?? when, left: max(1, aired - done))
    }

    /// The watchlist as it is on Trakt, newest first. Nothing is written to the library.
    func watchlistItems() async throws -> [MetaItem] {
        try await pages("/sync/watchlist/movies,shows?sort_by=added&sort_how=desc").compactMap { row in
            let isMovie = (row["type"] as? String) == "movie"
            return (row[isMovie ? "movie" : "show"] as? [String: Any]).flatMap { Self.meta($0, type: isMovie ? "movie" : "series") }
        }
    }

    /// The last 200 plays.
    func plays() async throws -> [TraktPlay] {
        try await request("/sync/history?limit=200").list.compactMap { row in
            let isMovie = (row["type"] as? String) == "movie"
            guard let id = row["id"] as? Int, let node = row[isMovie ? "movie" : "show"] as? [String: Any],
                  let meta = Self.meta(node, type: isMovie ? "movie" : "series") else { return nil }
            let episode = row["episode"] as? [String: Any]
            return TraktPlay(id: id, meta: meta, season: episode?["season"] as? Int, episode: episode?["number"] as? Int,
                             watchedAt: TrackerHTTP.date(row["watched_at"]))
        }
    }

    /// Takes one play's title or episode out of the Trakt history.
    func remove(_ play: TraktPlay) async -> Bool {
        let episode = play.season.flatMap { s in play.episode.map { "\(play.meta.id):\(s):\($0)" } }
        guard let target = TrackerTarget(metaId: play.meta.id, type: play.meta.type, title: play.meta.name, videoId: episode ?? play.meta.id,
                                         imdbHint: play.meta.imdbId, season: play.season, episode: play.episode, isAnime: false) else { return false }
        return await setWatched(false, targets: [target])
    }

    /// Episodes and films from the person's own Trakt calendar. Trakt answers a month at a time.
    func upcoming(from start: Date, days: Int) async -> [TraktDated] {
        var out: [TraktDated] = []
        for offset in stride(from: 0, to: days, by: 31) {
            let day = BrowseDates.iso(start.addingTimeInterval(Double(offset) * 86_400)), span = min(31, days - offset)
            for row in (try? await request("/calendars/my/shows/\(day)/\(span)"))?.list ?? [] {
                guard let show = row["show"] as? [String: Any], let meta = Self.meta(show, type: "series"), let date = TrackerHTTP.date(row["first_aired"]),
                      let episode = row["episode"] as? [String: Any] else { continue }
                out.append(TraktDated(meta: meta, date: date, season: episode["season"] as? Int, episode: episode["number"] as? Int, title: episode["title"] as? String))
            }
            for row in (try? await request("/calendars/my/movies/\(day)/\(span)"))?.list ?? [] {
                guard let movie = row["movie"] as? [String: Any], let meta = Self.meta(movie, type: "movie"),
                      let date = (row["released"] as? String).flatMap(DateParsing.parse) else { continue }
                out.append(TraktDated(meta: meta, date: date))
            }
        }
        return out
    }

    private static func ratingIds(_ meta: MetaItem) -> [String: Any]? {
        if let imdb = meta.imdb { return ["imdb": imdb] }
        return meta.id.hasPrefix("tmdb:") ? Int(meta.id.dropFirst(5)).map { ["tmdb": $0] } : nil
    }

    static func canRate(_ meta: MetaItem) -> Bool { ratingIds(meta) != nil }

    /// What the person gave this title on Trakt, 1 to 10.
    func myRating(of meta: MetaItem) async -> Int? {
        guard isConnected, let ids = Self.ratingIds(meta) else { return nil }
        let kind = meta.type == "movie" ? "movie" : "show"
        let rows = (try? await request("/sync/ratings/\(kind)s"))?.list ?? []
        return rows.first { row in
            let other = (row[kind] as? [String: Any])?["ids"] as? [String: Any]
            return ids.contains { key, value in (value as? String).map { $0 == other?[key] as? String } ?? ((value as? Int) == other?[key] as? Int) }
        }?["rating"] as? Int
    }

    /// Rates a title, or takes the rating back with nil.
    func rate(_ meta: MetaItem, _ rating: Int?) async -> Bool {
        guard isConnected, let ids = Self.ratingIds(meta) else { return false }
        var entry: [String: Any] = ["ids": ids]
        if let rating { entry["rating"] = min(10, max(1, rating)) }
        return (try? await request(rating == nil ? "/sync/ratings/remove" : "/sync/ratings", method: "POST",
                                   body: [meta.type == "movie" ? "movies" : "shows": [entry]])) != nil
    }

    /// What people wrote about a title on Trakt, most liked first. Public, so no account is needed.
    static func comments(imdb: String, isMovie: Bool) async -> [TitleReview] {
        guard let url = URL(string: api + "/\(isMovie ? "movies" : "shows")/\(imdb)/comments/likes?limit=30"),
              let res = try? await TrackerHTTP.send(url, headers: ["trakt-api-version": "2", "trakt-api-key": harborClientId]), res.ok else { return [] }
        return res.list.compactMap(TitleReview.init(trakt:))
    }

    /// The premieres and releases people on Trakt look forward to most. Public, so no account is needed.
    static func anticipated() async -> [TraktDated] {
        func load(_ kind: String, _ node: String, _ dateKey: String) async -> [TraktDated] {
            guard let url = URL(string: api + "/\(kind)/anticipated?extended=full&limit=100"),
                  let res = try? await TrackerHTTP.send(url, method: "GET", headers: ["trakt-api-version": "2", "trakt-api-key": harborClientId], body: .none),
                  res.ok else { return [] }
            return res.list.compactMap { row in
                guard let item = row[node] as? [String: Any], let meta = meta(item, type: node == "movie" ? "movie" : "series"),
                      let date = (item[dateKey] as? String).flatMap(DateParsing.parse) else { return nil }
                return TraktDated(meta: meta, date: date, isPremiere: node == "show")
            }
        }
        async let shows = load("shows", "show", "first_aired")
        async let films = load("movies", "movie", "released")
        return await shows + films
    }
}
