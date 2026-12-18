import Foundation
import Observation

/// Simkl account: PIN sign-in (no secret involved), scrobbling and watched history.
@MainActor
@Observable
final class SimklStore {
    private(set) static var shared = SimklStore()
    static func useActiveProfile() { shared = SimklStore() }
    @ObservationIgnored private let space = ProfileSpace.current

    struct Session: Codable, Equatable {
        var accessToken: String
        var username: String?
        var clientId: String
    }

    // Desktop Harbor's public Simkl client id (src/lib/simkl/config.ts). The PIN flow has no secret.
    private static let api = "https://api.simkl.com"
    private static let harborClientId = "9609ef0a6051b6fdcf3290fd962fd65e0f8e969c942555410cffd37afca91997"
    private static let vaultKey = "simkl.session"

    private(set) var session: Session?
    private(set) var signIn: TrackerSignIn = .idle

    /// Optional: the client id of your own Simkl app. Empty uses Harbor's.
    var ownClientId: String { didSet { TrackerVault.setString(ownClientId, space.vault("simkl.clientId")) } }
    var scrobbleEnabled: Bool { didSet { space.defaults.set(scrobbleEnabled, forKey: "simkl.scrobble") } }

    /// Brings watched films and episodes into the library.
    var importLibrary: Bool { didSet { space.defaults.set(importLibrary, forKey: "simkl.importLibrary"); if importLibrary, !oldValue { cursor = nil } } }
    /// Adds "Plan to watch" to the watchlist.
    var importWatchlist: Bool { didSet { space.defaults.set(importWatchlist, forKey: "simkl.importWatchlist"); if importWatchlist, !oldValue { cursor = nil } } }
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    /// Simkl's own time of the last change taken over; only newer ones are asked for.
    @ObservationIgnored private var cursor: String? { didSet { space.defaults.set(cursor, forKey: "simkl.cursor") } }

    @ObservationIgnored private var pollTask: Task<Void, Never>?

    private init() {
        let d = ProfileSpace.current.defaults
        importLibrary = d.object(forKey: "simkl.importLibrary") as? Bool ?? true
        importWatchlist = d.object(forKey: "simkl.importWatchlist") as? Bool ?? true
        lastSync = d.object(forKey: "simkl.lastSync") as? Date
        cursor = d.string(forKey: "simkl.cursor")
        ownClientId = TrackerVault.string(ProfileSpace.current.vault("simkl.clientId"))
        scrobbleEnabled = ProfileSpace.current.defaults.object(forKey: "simkl.scrobble") as? Bool ?? true
        session = TrackerVault.load(Session.self, ProfileSpace.current.vault(Self.vaultKey))
    }

    var isConnected: Bool { session != nil }
    var username: String? { session?.username }

    private func setSession(_ s: Session?) {
        session = s
        TrackerVault.save(s, space.vault(Self.vaultKey))
    }

    /// The sign-in as `key|simkl` in the sealed sync file.
    var sharedSession: LinkValue? {
        guard let s = session, !s.accessToken.isEmpty else { return nil }
        var out: [String: LinkValue] = ["accessToken": .string(s.accessToken)]
        if let name = s.username { out["username"] = .string(name) }
        if s.clientId != Self.harborClientId { out["own"] = .bool(true); out["clientId"] = .string(s.clientId) }
        return .object(out)
    }
    func adoptShared(_ value: LinkValue) {
        guard let access = value["accessToken"]?.token, session?.accessToken != access else { return }
        let own = value["own"]?.bool == true
        let clientId = own ? (value["clientId"]?.token ?? "") : Self.harborClientId
        guard !own || clientId == ownClientId else { return }
        setSession(Session(accessToken: access, username: value["username"]?.text(100), clientId: clientId))
    }

    // MARK: Requests

    private func send(_ path: String, method: String = "GET", body: Any? = nil, clientId: String,
                      token: String?) async throws -> TrackerResponse {
        guard var comps = URLComponents(string: Self.api + path) else { throw TrackerError.unreachable }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        comps.queryItems = (comps.queryItems ?? []) + [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "app-name", value: "harbor-ios"),
            URLQueryItem(name: "app-version", value: version),
        ]
        guard let url = comps.url else { throw TrackerError.unreachable }
        var headers = ["simkl-api-key": clientId]
        if let token { headers["Authorization"] = "Bearer \(token)" }
        return try await TrackerHTTP.send(url, method: method, headers: headers, body: body.map { .json($0) } ?? .none)
    }

    @discardableResult
    private func request(_ path: String, method: String = "GET", body: Any? = nil) async throws -> TrackerResponse {
        guard let s = session else { throw TrackerError.notConnected }
        var res = try await send(path, method: method, body: body, clientId: s.clientId, token: s.accessToken)
        if [429, 500, 502, 503].contains(res.status) {
            try await Task.sleep(for: .seconds(res.retryAfter))
            res = try await send(path, method: method, body: body, clientId: s.clientId, token: s.accessToken)
        }
        if res.status == 401 || res.status == 403 {
            // Only a refusal of a read that changes nothing signs the account out.
            if let check = try? await send("/users/settings", method: "POST", clientId: s.clientId, token: s.accessToken),
               check.status == 401 || check.status == 403, session == s {
                setSession(nil)
            }
        }
        guard res.ok else { throw TrackerError.http(res.status, "") }
        return res
    }

    // MARK: Sign in

    func beginSignIn() {
        pollTask?.cancel()
        let clientId = ownClientId.isEmpty ? Self.harborClientId : ownClientId
        signIn = .working
        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await self.send("/oauth/pin", clientId: clientId, token: nil)
                guard res.ok, let user = res.dict["user_code"] as? String else {
                    throw TrackerError.rejected(res.status == 412 || res.status == 401
                        ? "Simkl didn't accept that client ID."
                        : "Simkl couldn't start the sign-in (\(res.status)).")
                }
                let verify = URL(string: res.dict["verification_url"] as? String ?? "") ?? URL(string: "https://simkl.com/pin")!
                let code = TrackerDeviceCode(
                    userCode: user, verificationURL: verify, directURL: URL(string: "https://simkl.com/pin/\(user)"),
                    expiresAt: Date().addingTimeInterval((res.dict["expires_in"] as? Double) ?? 900),
                    interval: max((res.dict["interval"] as? Double) ?? 5, 2), deviceCode: user)
                self.signIn = .waiting(code)
                while Date() < code.expiresAt {
                    try await Task.sleep(for: .seconds(code.interval))
                    guard let poll = try? await self.send("/oauth/pin/\(user)", clientId: clientId, token: nil),
                          (poll.dict["result"] as? String) == "OK", let token = poll.dict["access_token"] as? String else { continue }
                    var s = Session(accessToken: token, username: nil, clientId: clientId)
                    self.setSession(s)
                    if let me = try? await self.send("/users/settings", method: "POST", clientId: clientId, token: token),
                       let name = (me.dict["user"] as? [String: Any])?["name"] as? String {
                        s.username = name
                        if self.session?.accessToken == token { self.setSession(s) }
                    }
                    self.signIn = .idle
                    await self.sync()
                    return
                }
                throw TrackerError.rejected("The code expired. Start again.")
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

    func signOut() {
        cancelSignIn()
        setSession(nil)
        cursor = nil; lastSync = nil; lastError = nil
        space.defaults.removeObject(forKey: "simkl.lastSync")
    }

    // MARK: Identity

    /// Simkl takes Kitsu, MAL and AniDB ids natively. It has no AniList id, so those entries are skipped.
    private static func animeIds(_ t: TrackerTarget) -> [String: Any]? {
        guard let scheme = t.animeScheme, let id = t.animeId, scheme != "anilist" else { return nil }
        return [scheme: id]
    }

    private static func catalogIds(_ t: TrackerTarget) -> [String: Any]? {
        if let imdb = t.imdb { return ["imdb": imdb] }
        if let tmdb = t.tmdb { return ["tmdb": tmdb] }
        return nil
    }

    func canTrack(_ t: TrackerTarget) -> Bool { Self.animeIds(t) != nil || Self.catalogIds(t) != nil }

    // MARK: Scrobble

    /// Ported from desktop `simkl/scrobble-body.ts`: an anime entry is single-season and numbered from 1.
    private static func scrobbleBody(_ t: TrackerTarget, progress: Double) -> [String: Any]? {
        let p = min(max(progress, 0), 100)
        func node(_ ids: [String: Any]) -> [String: Any] { ["ids": ids, "title": t.title] }
        if let ids = animeIds(t) {
            if t.kind == .episode, let n = t.episode {
                return ["progress": p, "anime": node(ids), "episode": ["season": 1, "number": n]]
            }
            return ["progress": p, "movie": node(ids)]
        }
        guard let ids = catalogIds(t) else { return nil }
        if t.kind == .episode, let n = t.episode {
            return ["progress": p, "show": node(ids), "episode": ["season": t.season ?? 1, "number": n]]
        }
        return ["progress": p, "movie": node(ids)]
    }

    enum ScrobbleAction: String { case start, pause, stop }

    @discardableResult
    func scrobble(_ action: ScrobbleAction, target: TrackerTarget, progress: Double) async -> Bool {
        guard isConnected, let body = Self.scrobbleBody(target, progress: progress) else { return false }
        do {
            try await request("/scrobble/\(action.rawValue)", method: "POST", body: body)
            return true
        } catch let error as TrackerError {
            // A stop that was already finalized is reported as 409: the watch is recorded.
            return action == .stop && error.status == 409
        } catch {
            return false
        }
    }

    // MARK: History

    @discardableResult
    func setWatched(_ watched: Bool, targets: [TrackerTarget]) async -> Bool {
        guard isConnected else { return false }
        let now = ISO8601DateFormatter().string(from: Date())
        var movies: [[String: Any]] = []
        var shows: [String: (ids: [String: Any], seasons: [Int: Set<Int>])] = [:]
        var anime: [String: (ids: [String: Any], episodes: Set<Int>)] = [:]
        for t in targets {
            if let ids = Self.animeIds(t) {
                if t.kind == .episode, let n = t.episode {
                    var a = anime[t.metaId] ?? (ids, [])
                    a.episodes.insert(n)
                    anime[t.metaId] = a
                } else {
                    movies.append(watched ? ["ids": ids, "watched_at": now] : ["ids": ids])
                }
            } else if let ids = Self.catalogIds(t) {
                if t.kind == .episode, let n = t.episode {
                    var s = shows[t.metaId] ?? (ids, [:])
                    s.seasons[t.season ?? 1, default: []].insert(n)
                    shows[t.metaId] = s
                } else {
                    movies.append(watched ? ["ids": ids, "watched_at": now] : ["ids": ids])
                }
            }
        }
        func episode(_ n: Int) -> [String: Any] { watched ? ["number": n, "watched_at": now] : ["number": n] }
        var body: [String: Any] = [:]
        if !movies.isEmpty { body["movies"] = movies }
        if !shows.isEmpty {
            body["shows"] = shows.values.map { show -> [String: Any] in
                ["ids": show.ids, "use_tvdb_anime_seasons": true,
                 "seasons": show.seasons.sorted { $0.key < $1.key }.map { s, eps -> [String: Any] in
                     ["number": s, "episodes": eps.sorted().map(episode)]
                 }]
            }
        }
        if !anime.isEmpty {
            body["anime"] = anime.values.map { a -> [String: Any] in ["ids": a.ids, "episodes": a.episodes.sorted().map(episode)] }
        }
        guard !body.isEmpty else { return false }
        do {
            let res = try await request(watched ? "/sync/history" : "/sync/history/remove", method: "POST", body: body)
            // Simkl echoes only what it could not match; a no-op re-add still counts as landed.
            let missing = res.dict["not_found"] as? [String: Any] ?? [:]
            return !missing.values.contains { ($0 as? [Any])?.isEmpty == false }
        } catch {
            return false
        }
    }
}

// MARK: - Into the library

extension SimklStore {
    /// Syncs at most once per `interval`; called on launch.
    func syncIfStale(_ interval: TimeInterval = 30 * 60) async {
        guard isConnected, importLibrary || importWatchlist else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < interval { return }
        await sync()
    }

    /// Adds what was watched and planned on Simkl to the library. Nothing here is removed because it is missing there.
    func sync(everything: Bool = false) async {
        guard isConnected, !isSyncing, importLibrary || importWatchlist else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }
        do {
            let latest = try await request("/sync/activities").dict["all"] as? String
            let since = everything ? nil : cursor
            if since == nil || latest != since {
                var path = "/sync/all-items/?extended=full&episode_watched_at=yes"
                if let since { path += "&date_from=" + (since.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? since) }
                let data = try await request(path).dict
                guard self === Self.shared, isConnected else { return }     // someone else is watching now
                let library = LibraryStore.shared
                let pull = SimklPull(data, history: importLibrary, watchlist: importWatchlist) { ids in ids.first { library.entry($0) != nil } }
                if !pull.entries.isEmpty { library.merge(remote: pull.entries) }
                let recent = Date().addingTimeInterval(-120 * 86_400)
                library.queueUpNext(pull.upNext.filter { $0.next.updatedAt > recent })
                cursor = latest
            }
            lastSync = Date()
            space.defaults.set(lastSync, forKey: "simkl.lastSync")
        } catch is CancellationError {
        } catch {
            lastError = session == nil ? "Simkl signed this device out. Connect again." : error.localizedDescription
        }
    }
}

// MARK: - Lists to look at

extension SimklStore {
    /// One of the person's Simkl lists: "plantowatch", "watching", "completed", "hold" or "dropped".
    func list(_ status: String) async throws -> [MetaItem] {
        let data = try await request("/sync/all-items/all/\(status)?extended=full").dict
        func read(_ key: String, _ node: String, _ type: String) -> [MetaItem] {
            (data[key] as? [[String: Any]] ?? []).compactMap { row in
                guard let item = row[node] as? [String: Any], let title = (item["title"] as? String)?.nilIfEmpty else { return nil }
                let ids = item["ids"] as? [String: Any] ?? [:]
                func number(_ name: String) -> Int? { (ids[name] as? Int) ?? (ids[name] as? String).flatMap(Int.init) }
                let imdb = (ids["imdb"] as? String).flatMap { TrackerTarget.isImdb($0) ? $0 : nil }
                guard let id = imdb ?? number("tmdb").map({ "tmdb:\($0)" }) ?? number("mal").map({ "mal:\($0)" }) else { return nil }
                let poster = (item["poster"] as? String).map { "https://simkl.in/posters/\($0)_m.jpg" }
                var meta = MetaItem(id: id, type: type, name: title, poster: poster, releaseInfo: (item["year"] as? Int).map(String.init))
                meta.imdbId = imdb
                return meta
            }
        }
        return read("movies", "movie", "movie") + read("shows", "show", "series") + read("anime", "show", "series")
    }
}
