import Foundation
import Observation

/// AniList account: sign in by pasting the token AniList shows after authorizing, then keep
/// episode progress up to date for anime played from an anime catalog (Kitsu, MAL or AniList ids).
@MainActor
@Observable
final class AniListStore {
    static let shared = AniListStore()

    struct Session: Codable, Equatable {
        var accessToken: String
        var userId: Int
        var userName: String
        var expiresAt: Date
    }

    // Desktop Harbor's public AniList client (src/lib/anilist/config.ts); its redirect is AniList's own PIN page.
    private static let graphql: URL = {
        #if DEBUG
        // `-debugAniListURL http://localhost:8787` points every AniList call at a stand-in server.
        if let raw = UserDefaults.standard.string(forKey: "debugAniListURL"), let url = URL(string: raw) { return url }
        #endif
        return URL(string: "https://graphql.anilist.co")!
    }()
    private static let harborClientId = "54032"
    private static let harborExchangeURL = "https://bugs.harborcommunity.site/v1/anilist/token"
    private static let vaultKey = "anilist.session"

    private(set) var session: Session?
    private(set) var isWorking = false
    private(set) var failure: String?
    /// "Episode 5 of Frieren" style note about the last write, for the settings page.
    private(set) var lastUpdate: String?

    /// Optional: the client id of your own AniList API client (redirect URL https://anilist.co/api/v2/oauth/pin).
    var ownClientId: String { didSet { TrackerVault.setString(ownClientId, "anilist.clientId") } }
    var syncEnabled: Bool { didSet { UserDefaults.standard.set(syncEnabled, forKey: "anilist.sync") } }

    var mangaSyncEnabled: Bool { didSet { UserDefaults.standard.set(mangaSyncEnabled, forKey: "anilist.mangaSync") } }
    /// Continue Watching and reading shelves from the lists on Home.
    var showOnHome: Bool { didSet { UserDefaults.standard.set(showOnHome, forKey: "anilist.showOnHome") } }

    private init() {
        mangaSyncEnabled = UserDefaults.standard.object(forKey: "anilist.mangaSync") as? Bool ?? true
        showOnHome = UserDefaults.standard.object(forKey: "anilist.showOnHome") as? Bool ?? true
        ownClientId = TrackerVault.string("anilist.clientId")
        syncEnabled = UserDefaults.standard.object(forKey: "anilist.sync") as? Bool ?? true
        session = TrackerVault.load(Session.self, Self.vaultKey)
        if let s = session, s.expiresAt < Date() { session = nil; TrackerVault.save(Session?.none, Self.vaultKey) }
        #if DEBUG
        // `-debugAniListUser <id>`: that user's public lists, read without an account (nothing is stored).
        if let id = Int(UserDefaults.standard.string(forKey: "debugAniListUser") ?? "") {
            session = Session(accessToken: "", userId: id, userName: "Debug user", expiresAt: .distantFuture)
        }
        #endif
    }

    var isConnected: Bool { session != nil }
    var username: String? { session?.userName }
    private var clientId: String { ownClientId.isEmpty ? Self.harborClientId : ownClientId }

    private func setSession(_ s: Session?) {
        session = s
        TrackerVault.save(s, Self.vaultKey)
    }

    // MARK: Sign in

    /// The implicit grant: AniList shows the access token on its PIN page, so no secret or redirect server is involved.
    var authorizeURL: URL {
        var c = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
        c.queryItems = [URLQueryItem(name: "client_id", value: clientId), URLQueryItem(name: "response_type", value: "token")]
        return c.url!
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        let raw = String(text[r])
        return (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func connect(pasted: String) async {
        let text = pasted.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \n\t"))
        guard !text.isEmpty, !isWorking else { return }
        isWorking = true
        failure = nil
        defer { isWorking = false }
        do {
            let token: String
            if let t = Self.capture("[?&#]access_token=([^&\\s#]+)", in: text) {
                token = t
            } else if text.split(separator: ".").count == 3, text.count > 100 {
                token = text     // a bare JWT
            } else if ownClientId.isEmpty {
                // An authorization code instead of a token: desktop Harbor's exchange service turns it into one.
                let code = Self.capture("[?&#]code=([^&\\s#]+)", in: text) ?? text
                let res = try await TrackerHTTP.send(URL(string: Self.harborExchangeURL)!, method: "POST", body: .json(["code": code]))
                guard res.ok, let t = res.dict["access_token"] as? String else {
                    throw TrackerError.rejected("AniList rejected that text. Authorize again and paste the newest one.")
                }
                token = t
            } else {
                throw TrackerError.rejected("That doesn't look like an AniList token. Authorize again and paste the whole text.")
            }
            let data = try await query("query { Viewer { id name } }", [:], token: token)
            guard let viewer = data["Viewer"] as? [String: Any], let id = viewer["id"] as? Int else {
                throw TrackerError.rejected("AniList didn't accept that token.")
            }
            setSession(Session(accessToken: token, userId: id, userName: viewer["name"] as? String ?? "AniList",
                               expiresAt: Date().addingTimeInterval(365 * 24 * 3600)))
            Task { await AniListLibrary.shared.refresh() }
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    func clearFailure() { failure = nil }

    func signOut() {
        setSession(nil)
        failure = nil
        lastUpdate = nil
        AniListLibrary.shared.signedOut()
        if !MALStore.shared.isConnected { MangaTracking.shared.forgetPending() }
    }

    // MARK: GraphQL

    func query(_ q: String, _ variables: [String: Any], token: String? = nil) async throws -> [String: Any] {
        let bearer = token ?? session?.accessToken
        var headers: [String: String] = [:]
        if let bearer, !bearer.isEmpty { headers["Authorization"] = "Bearer \(bearer)" }
        var res = try await TrackerHTTP.send(Self.graphql, method: "POST", headers: headers,
                                             body: .json(["query": q, "variables": variables]))
        if res.status == 429, bearer != nil {
            try await Task.sleep(for: .seconds(min(res.retryAfter, 5)))
            res = try await TrackerHTTP.send(Self.graphql, method: "POST", headers: headers,
                                             body: .json(["query": q, "variables": variables]))
        }
        if res.status == 401, token == nil, let s = session {
            // AniList tokens can't be refreshed; a refusal means the user has to authorize again.
            if session == s { setSession(nil) }
        }
        guard res.ok, let data = res.dict["data"] as? [String: Any] else {
            let message = ((res.dict["errors"] as? [[String: Any]])?.first?["message"] as? String) ?? ""
            throw TrackerError.http(res.status == 200 ? 400 : res.status, message)
        }
        return data
    }

    // MARK: Progress

    func canTrack(_ t: TrackerTarget) -> Bool { t.animeId != nil && t.animeScheme != "anidb" }

    /// AniList media id for an anime-catalog target (ported from desktop `resolveAnilistMediaId`).
    private func mediaId(_ t: TrackerTarget) async -> Int? {
        guard let scheme = t.animeScheme, let id = t.animeId else { return nil }
        switch scheme {
        case "anilist": return id
        case "kitsu": return await AnimeIDMap.shared.fromKitsu(id)?.anilist
        case "mal":
            let data = try? await query("query ($idMal: Int) { Media(idMal: $idMal, type: ANIME) { id } }", ["idMal": id])
            return (data?["Media"] as? [String: Any])?["id"] as? Int
        default: return nil
        }
    }

    /// Records that `episode` (entry-relative; 1 for a film) was watched. Never lowers existing progress.
    @discardableResult
    func markWatched(target t: TrackerTarget, episode: Int) async -> Bool {
        guard isConnected, syncEnabled, episode > 0, let mediaId = await mediaId(t) else { return false }
        do {
            let data = try await query("""
                query ($id: Int) { Media(id: $id, type: ANIME) { id episodes mediaListEntry { id progress status } } }
                """, ["id": mediaId])
            guard let media = data["Media"] as? [String: Any] else { return false }
            let total = media["episodes"] as? Int
            let entry = media["mediaListEntry"] as? [String: Any]
            let current = entry?["progress"] as? Int ?? 0
            let status = entry?["status"] as? String
            // Finished or rewatching entries are left alone: a replay must not rewrite a completed list entry.
            if status == "COMPLETED" || status == "REPEATING" { return true }
            if let total, total > 0, episode > total { return false }   // belongs to a split sequel entry
            if current >= episode, status == "CURRENT" { return true }
            let progress = max(current, episode)
            let next = (total ?? 0) > 0 && progress >= (total ?? 0) ? "COMPLETED" : "CURRENT"
            _ = try await query("""
                mutation ($mediaId: Int, $progress: Int, $status: MediaListStatus) {
                  SaveMediaListEntry(mediaId: $mediaId, progress: $progress, status: $status) { id progress status }
                }
                """, ["mediaId": mediaId, "progress": progress, "status": next])
            lastUpdate = "\(t.title): episode \(progress)" + (next == "COMPLETED" ? " (completed)" : "")
            mirror(mediaId, .anime, progress: progress, status: next)
            return true
        } catch {
            return false
        }
    }

    /// Records that `chapter` was read. Never lowers existing progress; false means try again later.
    func markRead(mediaId: Int, chapter: Int, title: String) async -> Bool {
        guard isConnected, chapter > 0 else { return false }
        do {
            let data = try await query("""
                query ($id: Int) { Media(id: $id, type: MANGA) { id chapters mediaListEntry { id progress status } } }
                """, ["id": mediaId])
            guard let media = data["Media"] as? [String: Any] else { return false }
            let total = media["chapters"] as? Int ?? 0
            let entry = media["mediaListEntry"] as? [String: Any]
            let current = entry?["progress"] as? Int ?? 0
            let status = entry?["status"] as? String
            if status == "COMPLETED" || status == "REPEATING" { return true }
            if current >= chapter, status == "CURRENT" { return true }
            // Sources sometimes count extras AniList doesn't, so the total is a ceiling.
            let progress = max(current, total > 0 ? min(chapter, total) : chapter)
            let next = total > 0 && progress >= total ? "COMPLETED" : "CURRENT"
            _ = try await saveEntry(mediaId: mediaId, status: AniListStatus(rawValue: next), progress: progress, score: nil)
            lastUpdate = "\(title): chapter \(progress)" + (next == "COMPLETED" ? " (completed)" : "")
            mirror(mediaId, .manga, progress: progress, status: next)
            return true
        } catch TrackerError.http(404, _) {
            return true     // the entry is gone from AniList; retrying can't help
        } catch {
            return false
        }
    }

    /// Keeps the on-device lists in step with a write that just succeeded.
    private func mirror(_ id: Int, _ kind: AniListEntry.Kind, progress: Int, status: String) {
        let library = AniListLibrary.shared
        if var e = library.entry(id, kind) {
            e.progress = progress
            e.status = AniListStatus(rawValue: status)
            e.updatedAt = Date()
            library.put(e)
        } else {
            Task { await library.refresh() }
        }
    }

    // MARK: Entries

    func saveEntry(mediaId: Int, status: AniListStatus?, progress: Int?, score: Double?) async throws -> [String: Any] {
        var v: [String: Any] = ["mediaId": mediaId]
        if let status { v["status"] = status.rawValue }
        if let progress { v["progress"] = progress }
        if let score { v["scoreRaw"] = Int((score * 10).rounded()) }
        let data = try await query("""
            mutation ($mediaId: Int, $status: MediaListStatus, $progress: Int, $scoreRaw: Int) {
              SaveMediaListEntry(mediaId: $mediaId, status: $status, progress: $progress, scoreRaw: $scoreRaw) {
                id status progress score(format: POINT_10_DECIMAL)
              }
            }
            """, v)
        guard let row = data["SaveMediaListEntry"] as? [String: Any] else { throw TrackerError.rejected("AniList didn't save that.") }
        return row
    }

    func deleteEntry(_ id: Int) async throws -> Bool {
        let data = try await query("mutation ($id: Int) { DeleteMediaListEntry(id: $id) { deleted } }", ["id": id])
        return (data["DeleteMediaListEntry"] as? [String: Any])?["deleted"] as? Bool ?? false
    }

    // MARK: Browsing (works signed out too)

    static let mediaFields = """
        id idMal title { romaji english native } synonyms coverImage { extraLarge large } bannerImage format status episodes chapters \
        averageScore genres isAdult startDate { year } description(asHtml: false) nextAiringEpisode { episode airingAt } \
        externalLinks { site url type language }
        """

    static func entry(_ m: [String: Any], _ kind: AniListEntry.Kind) -> AniListEntry? {
        guard let id = m["id"] as? Int, let t = m["title"] as? [String: Any] else { return nil }
        if m["isAdult"] as? Bool == true, !ParentalStore.shared.allowsAdult { return nil }
        let romaji = t["romaji"] as? String, english = (t["english"] as? String)?.nilIfEmpty
        guard let title = english ?? romaji ?? t["native"] as? String else { return nil }
        let cover = m["coverImage"] as? [String: Any], next = m["nextAiringEpisode"] as? [String: Any]
        var e = AniListEntry(id: id, kind: kind, title: title)
        e.altTitles = ([romaji, t["native"] as? String].compactMap { $0 } + (m["synonyms"] as? [String] ?? [])).filter { $0 != title }
        e.cover = cover?["extraLarge"] as? String ?? cover?["large"] as? String
        e.banner = m["bannerImage"] as? String
        e.synopsis = (m["description"] as? String)?.replacingOccurrences(of: "<br>", with: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        e.format = m["format"] as? String
        e.mediaStatus = m["status"] as? String
        e.total = (kind == .anime ? m["episodes"] : m["chapters"]) as? Int
        e.year = (m["startDate"] as? [String: Any])?["year"] as? Int
        e.averageScore = m["averageScore"] as? Int
        e.genres = m["genres"] as? [String] ?? []
        e.malId = m["idMal"] as? Int
        e.nextEpisode = next?["episode"] as? Int
        e.nextAirsAt = (next?["airingAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        if kind == .manga {
            var sites = Set<String>()
            e.officialLinks = (m["externalLinks"] as? [[String: Any]] ?? []).compactMap { l in
                guard l["type"] as? String == "STREAMING", (l["language"] as? String ?? "English") == "English",
                      let site = l["site"] as? String, let url = l["url"] as? String, sites.insert(site).inserted else { return nil }
                return AniListEntry.Link(site: site, url: url)
            }
        }
        return e
    }

    /// One title with the user's own entry on it.
    func media(_ id: Int, _ kind: AniListEntry.Kind) async throws -> AniListEntry? {
        let data = try await query("""
            query ($id: Int) { Media(id: $id, type: \(kind.rawValue)) { \(Self.mediaFields) mediaListEntry { id status progress score(format: POINT_10_DECIMAL) } } }
            """, ["id": id])
        guard let m = data["Media"] as? [String: Any], var e = Self.entry(m, kind) else { return nil }
        if let row = m["mediaListEntry"] as? [String: Any] {
            e.entryId = row["id"] as? Int
            e.status = (row["status"] as? String).flatMap(AniListStatus.init)
            e.progress = row["progress"] as? Int ?? 0
            e.score = (row["score"] as? NSNumber)?.doubleValue ?? 0
        }
        return e
    }

    /// The AniList id of an anime catalog title ("kitsu:", "mal:" or "anilist:").
    func animeId(for meta: MetaItem) async -> Int? {
        guard let t = TrackerTarget(metaId: meta.id, type: "movie", title: meta.name, videoId: meta.id, imdbHint: nil,
                                    season: nil, episode: nil, isAnime: true) else { return nil }
        return await mediaId(t)
    }

    private func page(_ args: String, _ kind: AniListEntry.Kind, _ variables: [String: Any], _ types: String) async throws -> [AniListEntry] {
        let data = try await query("query (\(types)) { Page(perPage: 25) { media(type: \(kind.rawValue), \(args)) { \(Self.mediaFields) } } }", variables)
        return ((data["Page"] as? [String: Any])?["media"] as? [[String: Any]] ?? []).compactMap { Self.entry($0, kind) }
            .filter { $0.format != "NOVEL" }
    }

    func search(_ text: String, _ kind: AniListEntry.Kind) async throws -> [AniListEntry] {
        try await page("search: $q, sort: SEARCH_MATCH", kind, ["q": text], "$q: String")
    }

    /// `country` narrows manga to one origin: "JP", "KR" (manhwa) or "CN" (manhua).
    func chart(_ sort: String, _ kind: AniListEntry.Kind, country: String? = nil) async throws -> [AniListEntry] {
        try await page("sort: $sort, isAdult: false" + (country.map { ", countryOfOrigin: \"\($0)\"" } ?? ""), kind, ["sort": [sort]], "$sort: [MediaSort]")
    }
}
