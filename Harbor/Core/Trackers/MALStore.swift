import Foundation
import Observation

/// MyAnimeList account: PKCE authorization (the code is pasted back, or delivered through the
/// harbor:// link), token refresh and episode progress for anime-catalog titles.
@MainActor
@Observable
final class MALStore {
    private(set) static var shared = MALStore()
    static func useActiveProfile() { shared = MALStore() }
    @ObservationIgnored private let space = ProfileSpace.current

    struct Session: Codable, Equatable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var userName: String
        var clientId: String
        var ownApp: Bool
    }

    // Desktop Harbor's public MAL client (src/lib/mal/config.ts). Its token exchange runs through
    // Harbor's service; a client id of your own (app type "other") exchanges with MAL directly.
    private static let api = "https://api.myanimelist.net/v2"
    private static let harborClientId = "8d7dac2f8cfd72abf79f59288bf6b0ed"
    private static let harborTokenURL = "https://harborcommunity.site/api/mal/token"
    private static let malTokenURL = "https://myanimelist.net/v1/oauth2/token"
    private static let vaultKey = "mal.session"

    private struct Pending { var verifier: String; var state: String; var clientId: String; var own: Bool; var at: Date }

    private(set) var session: Session?
    private(set) var isWorking = false
    private(set) var failure: String?
    private(set) var lastUpdate: String?
    /// True once the authorize page has been opened and a code is expected.
    private(set) var awaitingCode = false

    /// Optional: the client id of your own MAL API app (App Type "other", so no secret is needed).
    var ownClientId: String { didSet { TrackerVault.setString(ownClientId, space.vault("mal.clientId")) } }
    var syncEnabled: Bool { didSet { space.defaults.set(syncEnabled, forKey: "mal.sync") } }
    var mangaSyncEnabled: Bool { didSet { space.defaults.set(mangaSyncEnabled, forKey: "mal.mangaSync") } }

    @ObservationIgnored private var pending: Pending?
    @ObservationIgnored private var refreshTask: Task<Session?, Never>?

    private init() {
        ownClientId = TrackerVault.string(ProfileSpace.current.vault("mal.clientId"))
        syncEnabled = ProfileSpace.current.defaults.object(forKey: "mal.sync") as? Bool ?? true
        mangaSyncEnabled = ProfileSpace.current.defaults.object(forKey: "mal.mangaSync") as? Bool ?? true
        session = TrackerVault.load(Session.self, ProfileSpace.current.vault(Self.vaultKey))
    }

    var isConnected: Bool { session != nil }
    var username: String? { session?.userName }

    private func setSession(_ s: Session?) {
        session = s
        TrackerVault.save(s, space.vault(Self.vaultKey))
    }

    /// The sign-in as `key|mal` in the sealed sync file.
    var sharedSession: LinkValue? {
        guard let s = session, !s.accessToken.isEmpty else { return nil }
        var out: [String: LinkValue] = ["accessToken": .string(s.accessToken), "refreshToken": .string(s.refreshToken),
                                        "expiresAt": .number((s.expiresAt.timeIntervalSince1970 * 1000).rounded()), "userName": .string(s.userName)]
        if s.ownApp { out["own"] = .bool(true); out["clientId"] = .string(s.clientId) }
        return .object(out)
    }
    func adoptShared(_ value: LinkValue) {
        guard let access = value["accessToken"]?.token, let refresh = value["refreshToken"]?.token, let ends = value["expiresAt"]?.moment else { return }
        let own = value["own"]?.bool == true
        let clientId = own ? (value["clientId"]?.token ?? "") : Self.harborClientId
        guard !own || clientId == ownClientId else { return }
        if let held = session, held.accessToken == access || held.expiresAt > ends { return }
        setSession(Session(accessToken: access, refreshToken: refresh, expiresAt: ends, userName: value["userName"]?.text(100) ?? "MyAnimeList",
                           clientId: clientId, ownApp: own))
    }

    // MARK: Sign in

    private static func randomToken(_ length: Int = 64) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var rng = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count, using: &rng)] })
    }

    /// Builds the authorize link for a fresh attempt. MAL only supports the "plain" PKCE method.
    func beginAuthorization() -> URL {
        let own = !ownClientId.isEmpty
        let p = Pending(verifier: Self.randomToken(), state: Self.randomToken(32),
                        clientId: own ? ownClientId : Self.harborClientId, own: own, at: Date())
        pending = p
        awaitingCode = true
        failure = nil
        var c = URLComponents(string: "https://myanimelist.net/v1/oauth2/authorize")!
        c.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: p.clientId),
            URLQueryItem(name: "code_challenge", value: p.verifier),
            URLQueryItem(name: "code_challenge_method", value: "plain"),
            URLQueryItem(name: "state", value: p.state),
        ]
        return c.url!
    }

    func cancelAuthorization() {
        pending = nil
        awaitingCode = false
        failure = nil
    }

    private static func queryValue(_ name: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "[?&#]\(name)=([^&\\s#]+)"),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        let raw = String(text[r])
        return raw.removingPercentEncoding ?? raw
    }

    /// Handles `harbor://mal?code=…&state=…`, the link Harbor's MAL landing page hands back.
    /// Returns true when the URL was a MAL callback (wire into `.onOpenURL`).
    @discardableResult
    func handleCallback(_ url: URL) -> Bool {
        guard url.scheme == "harbor", url.host == "mal", Self.queryValue("code", in: url.absoluteString) != nil else { return false }
        Task { await connect(pasted: url.absoluteString) }
        return true
    }

    func connect(pasted: String) async {
        let text = pasted.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \n\t"))
        guard !text.isEmpty, !isWorking else { return }
        guard let p = pending, Date().timeIntervalSince(p.at) < 15 * 60 else {
            failure = "That attempt expired. Open MyAnimeList again and authorize once more."
            pending = nil
            awaitingCode = false
            return
        }
        if let state = Self.queryValue("state", in: text), state != p.state {
            failure = "This authorization belongs to another attempt. Authorize again."
            return
        }
        let code = Self.queryValue("code", in: text) ?? text
        isWorking = true
        failure = nil
        defer { isWorking = false }
        do {
            let res: TrackerResponse
            if p.own {
                res = try await TrackerHTTP.send(URL(string: Self.malTokenURL)!, method: "POST", body: .form([
                    "client_id": p.clientId, "grant_type": "authorization_code", "code": code, "code_verifier": p.verifier]))
            } else {
                res = try await TrackerHTTP.send(URL(string: Self.harborTokenURL)!, method: "POST", body: .json([
                    "grant_type": "authorization_code", "code": code, "code_verifier": p.verifier]))
            }
            guard res.ok, let access = res.dict["access_token"] as? String, let refresh = res.dict["refresh_token"] as? String else {
                throw TrackerError.rejected("MyAnimeList rejected that code (\(res.status)). Authorize again and paste the newest one.")
            }
            var name = "MyAnimeList"
            if let me = try? await TrackerHTTP.send(URL(string: Self.api + "/users/@me")!, headers: ["Authorization": "Bearer \(access)"]),
               let n = me.dict["name"] as? String { name = n }
            setSession(Session(accessToken: access, refreshToken: refresh,
                               expiresAt: Date().addingTimeInterval((res.dict["expires_in"] as? Double) ?? 3600),
                               userName: name, clientId: p.clientId, ownApp: p.own))
            pending = nil
            awaitingCode = false
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    func signOut() {
        cancelAuthorization()
        setSession(nil)
        lastUpdate = nil
    }

    // MARK: Requests

    /// Only a rejected refresh token ends the session; a 429, 5xx or network error is retried on the next request.
    private func refreshed() async -> Session? {
        if let running = refreshTask { return await running.value }
        let task = Task<Session?, Never> { [weak self] in
            guard let self, let current = self.session else { return nil }
            let res: TrackerResponse
            do {
                if current.ownApp {
                    res = try await TrackerHTTP.send(URL(string: Self.malTokenURL)!, method: "POST", body: .form([
                        "client_id": current.clientId, "grant_type": "refresh_token", "refresh_token": current.refreshToken]))
                } else {
                    res = try await TrackerHTTP.send(URL(string: Self.harborTokenURL)!, method: "POST", body: .json([
                        "grant_type": "refresh_token", "refresh_token": current.refreshToken]))
                }
            } catch {
                return nil
            }
            guard self.session == current else { return nil }
            guard res.ok, let access = res.dict["access_token"] as? String, let refresh = res.dict["refresh_token"] as? String else {
                if res.status == 400 || res.status == 401 { self.setSession(nil) }
                return nil
            }
            var next = current
            next.accessToken = access
            next.refreshToken = refresh
            next.expiresAt = Date().addingTimeInterval((res.dict["expires_in"] as? Double) ?? 3600)
            self.setSession(next)
            return next
        }
        refreshTask = task
        let out = await task.value
        refreshTask = nil
        return out
    }

    private func request(_ path: String, method: String = "GET", form: [String: String]? = nil) async throws -> TrackerResponse {
        guard var s = session, let url = URL(string: Self.api + path) else { throw TrackerError.notConnected }
        if s.expiresAt < Date().addingTimeInterval(60), let renewed = await refreshed() { s = renewed }
        func go(_ token: String) async throws -> TrackerResponse {
            try await TrackerHTTP.send(url, method: method, headers: ["Authorization": "Bearer \(token)"],
                                       body: form.map { .form($0) } ?? .none)
        }
        var res = try await go(s.accessToken)
        if res.status == 401, let renewed = await refreshed() { res = try await go(renewed.accessToken) }
        guard res.ok else { throw TrackerError.http(res.status, "") }
        return res
    }

    // MARK: Progress

    func canTrack(_ t: TrackerTarget) -> Bool { t.animeId != nil && t.animeScheme != "anidb" }

    /// MAL id for an anime-catalog target (ported from desktop `resolveMalMediaId`).
    private func malId(_ t: TrackerTarget) async -> Int? {
        guard let scheme = t.animeScheme, let id = t.animeId else { return nil }
        switch scheme {
        case "mal": return id
        case "kitsu": return await AnimeIDMap.shared.fromKitsu(id)?.mal
        case "anilist":
            guard let res = try? await TrackerHTTP.send(URL(string: "https://graphql.anilist.co")!, method: "POST", body: .json([
                "query": "query ($id: Int) { Media(id: $id, type: ANIME) { idMal } }", "variables": ["id": id]])) else { return nil }
            return ((res.dict["data"] as? [String: Any])?["Media"] as? [String: Any])?["idMal"] as? Int
        default: return nil
        }
    }

    /// Records that `episode` (entry-relative; 1 for a film) was watched. Never lowers existing progress.
    @discardableResult
    func markWatched(target t: TrackerTarget, episode: Int) async -> Bool {
        guard isConnected, syncEnabled, episode > 0, let id = await malId(t) else { return false }
        do {
            let info = try await request("/anime/\(id)?fields=num_episodes,my_list_status")
            let total = info.dict["num_episodes"] as? Int ?? 0
            let mine = info.dict["my_list_status"] as? [String: Any]
            let current = mine?["num_episodes_watched"] as? Int ?? 0
            let status = mine?["status"] as? String
            if status == "completed" { return true }
            if total > 0, episode > total { return false }
            if current >= episode, status == "watching" { return true }
            let progress = max(current, episode)
            let next = total > 0 && progress >= total ? "completed" : "watching"
            _ = try await request("/anime/\(id)/my_list_status", method: "PATCH",
                                  form: ["status": next, "num_watched_episodes": String(progress)])
            lastUpdate = "\(t.title): episode \(progress)" + (next == "completed" ? " (completed)" : "")
            return true
        } catch {
            return false
        }
    }

    /// Records that `chapter` was read. Never lowers existing progress; false means try again later.
    func markRead(malId id: Int, chapter: Int, title: String) async -> Bool {
        guard isConnected, chapter > 0 else { return false }
        do {
            let info = try await request("/manga/\(id)?fields=num_chapters,my_list_status")
            let total = info.dict["num_chapters"] as? Int ?? 0
            let mine = info.dict["my_list_status"] as? [String: Any]
            let current = mine?["num_chapters_read"] as? Int ?? 0
            let status = mine?["status"] as? String
            if status == "completed" { return true }
            if current >= chapter, status == "reading" { return true }
            let progress = max(current, total > 0 ? min(chapter, total) : chapter)
            let next = total > 0 && progress >= total ? "completed" : "reading"
            _ = try await request("/manga/\(id)/my_list_status", method: "PATCH", form: ["status": next, "num_chapters_read": String(progress)])
            lastUpdate = "\(title): chapter \(progress)" + (next == "completed" ? " (completed)" : "")
            return true
        } catch TrackerError.http(404, _) {
            return true
        } catch {
            return false
        }
    }
}

// MARK: - The list itself

extension MALStore {
    /// One shelf of the person's anime list: "watching", "plan_to_watch", "completed", "on_hold" or "dropped".
    func list(_ status: String) async throws -> [MetaItem] {
        let path = "/users/@me/animelist?status=\(status)&sort=list_updated_at&limit=300&nsfw=true&fields=list_status,num_episodes,media_type,start_season,alternative_titles,mean"
        let rows = try await request(path).dict["data"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let node = row["node"] as? [String: Any], let id = node["id"] as? Int, let title = node["title"] as? String else { return nil }
            let picture = node["main_picture"] as? [String: Any]
            let english = (node["alternative_titles"] as? [String: Any])?["en"] as? String
            let year = (node["start_season"] as? [String: Any])?["year"] as? Int
            return MetaItem(id: "mal:\(id)", type: node["media_type"] as? String == "movie" ? "movie" : "series", name: english?.nilIfEmpty ?? title,
                            poster: (picture?["large"] ?? picture?["medium"]) as? String, releaseInfo: year.map(String.init),
                            imdbRating: (node["mean"] as? Double).map { String(format: "%.1f", $0) })
        }
    }
}
