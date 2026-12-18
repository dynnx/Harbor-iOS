import Foundation
import Observation

/// AniList account: sign in by pasting the token AniList shows after authorizing, then keep
/// episode progress up to date for anime played from an anime catalog (Kitsu, MAL or AniList ids).
@MainActor
@Observable
final class AniListStore {
    private(set) static var shared = AniListStore()
    static func useActiveProfile() { shared = AniListStore() }
    @ObservationIgnored private let space = ProfileSpace.current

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
    var ownClientId: String { didSet { TrackerVault.setString(ownClientId, space.vault("anilist.clientId")) } }
    var syncEnabled: Bool { didSet { space.defaults.set(syncEnabled, forKey: "anilist.sync") } }

    var mangaSyncEnabled: Bool { didSet { space.defaults.set(mangaSyncEnabled, forKey: "anilist.mangaSync") } }
    /// Continue Watching and reading shelves from the lists on Home.
    var showOnHome: Bool { didSet { space.defaults.set(showOnHome, forKey: "anilist.showOnHome") } }

    private init() {
        mangaSyncEnabled = ProfileSpace.current.defaults.object(forKey: "anilist.mangaSync") as? Bool ?? true
        showOnHome = ProfileSpace.current.defaults.object(forKey: "anilist.showOnHome") as? Bool ?? true
        ownClientId = TrackerVault.string(ProfileSpace.current.vault("anilist.clientId"))
        syncEnabled = ProfileSpace.current.defaults.object(forKey: "anilist.sync") as? Bool ?? true
        session = TrackerVault.load(Session.self, ProfileSpace.current.vault(Self.vaultKey))
        if let s = session, s.expiresAt < Date() { session = nil; TrackerVault.save(Session?.none, ProfileSpace.current.vault(Self.vaultKey)) }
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
        TrackerVault.save(s, space.vault(Self.vaultKey))
    }

    /// The sign-in as `key|anilist` in the sealed sync file.
    var sharedSession: LinkValue? {
        guard let s = session, !s.accessToken.isEmpty else { return nil }
        return .object(["accessToken": .string(s.accessToken), "userId": .number(Double(s.userId)), "userName": .string(s.userName),
                        "expiresAt": .number((s.expiresAt.timeIntervalSince1970 * 1000).rounded())])
    }
    func adoptShared(_ value: LinkValue) {
        guard let access = value["accessToken"]?.token, session?.accessToken != access, let id = value["userId"]?.number, id > 0, id < 1e12,
              let ends = value["expiresAt"]?.moment, ends > Date() else { return }
        setSession(Session(accessToken: access, userId: Int(id), userName: value["userName"]?.text(100) ?? "AniList", expiresAt: ends))
        Task { await AniListLibrary.shared.refresh() }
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
        averageScore genres isAdult countryOfOrigin startDate { year } description(asHtml: false) nextAiringEpisode { episode airingAt } \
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
        e.country = m["countryOfOrigin"] as? String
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

    /// The anime a title is, also when its id is from a catalogue of films and series. Those need the same name and year.
    func anime(for meta: MetaItem) async -> Int? {
        if AddonStore.isAnimeId(meta.id) { return await animeId(for: meta) }
        guard meta.genres?.contains(where: { ["animation", "anime"].contains($0.lowercased()) }) == true, let year = meta.yearInt,
              let hits = try? await search(meta.name, .anime) else { return nil }
        return hits.first { $0.matches(title: meta.name) && abs(($0.year ?? 0) - year) <= 1 }?.id
    }

    private func page(_ args: String, _ kind: AniListEntry.Kind, _ variables: [String: Any], _ types: String) async throws -> [AniListEntry] {
        let data = try await query("query (\(types)) { Page(perPage: 25) { media(type: \(kind.rawValue), \(args)) { \(Self.mediaFields) } } }", variables)
        return ((data["Page"] as? [String: Any])?["media"] as? [[String: Any]] ?? []).compactMap { Self.entry($0, kind) }
            .filter { $0.format != "NOVEL" }
    }

    func search(_ text: String, _ kind: AniListEntry.Kind) async throws -> [AniListEntry] {
        try await page("search: $q, sort: SEARCH_MATCH", kind, ["q": text], "$q: String")
    }

    struct MangaPage {
        var entries: [AniListEntry]
        var hasMore: Bool
        /// Names (as `AniListEntry.key`) of adult titles left out.
        var hidden: Set<String> = []
    }

    /// One page of every manga AniList has, through a filter or matching a search.
    func mangaPage(_ filter: MangaFilter? = nil, search: String? = nil, page: Int) async throws -> MangaPage {
        var args = ["type: MANGA", "format_not: NOVEL"], types = ["$page: Int"]
        var v: [String: Any] = ["page": page]
        if let search { args += ["search: $q", "sort: SEARCH_MATCH"]; types.append("$q: String"); v["q"] = search }
        if let filter {
            args += ["sort: $sort", "isAdult: false"]; types.append("$sort: [MediaSort]"); v["sort"] = [filter.sort]
            // Titles with all of the genres.
            if !filter.genres.isEmpty { args.append("genre_in: $genres"); types.append("$genres: [String]"); v["genres"] = filter.genres }
            if let s = filter.status { args.append("status: $status"); types.append("$status: MediaStatus"); v["status"] = s }
            if filter.minScore > 0 { args.append("averageScore_greater: $score"); types.append("$score: Int"); v["score"] = filter.minScore - 1 }
            if filter.sort == "START_DATE_DESC" {
                args.append("startDate_lesser: $now"); types.append("$now: FuzzyDateInt")
                let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
                let y = c.year ?? 2026, m = c.month ?? 1, d = c.day ?? 1
                v["now"] = y * 10_000 + m * 100 + d + 1
            }
            if let c = filter.country { args.append("countryOfOrigin: $country"); types.append("$country: CountryCode"); v["country"] = c }
            if filter.recent {
                args.append("startDate_greater: $since"); types.append("$since: FuzzyDateInt")
                v["since"] = (Calendar(identifier: .gregorian).component(.year, from: Date()) - 1) * 10_000 + 600
            }
        }
        let data = try await query("query (\(types.joined(separator: ", "))) { Page(page: $page, perPage: 48) { pageInfo { hasNextPage } media(\(args.joined(separator: ", "))) { \(Self.mediaFields) } } }", v)
        let body = data["Page"] as? [String: Any]
        let media = body?["media"] as? [[String: Any]] ?? []
        var hidden = Set<String>()
        if !ParentalStore.shared.allowsAdult {
            for m in media where m["isAdult"] as? Bool == true {
                let names = (m["title"] as? [String: Any] ?? [:]).values.compactMap { $0 as? String } + (m["synonyms"] as? [String] ?? [])
                hidden.formUnion(names.map(AniListEntry.key))
            }
        }
        return MangaPage(entries: media.compactMap { Self.entry($0, .manga) }, hasMore: (body?["pageInfo"] as? [String: Any])?["hasNextPage"] as? Bool ?? false, hidden: hidden)
    }

    // MARK: Around a title

    /// Enough of a title for its card; its page asks for the rest.
    static let cardFields = """
        id idMal type title { romaji english native } coverImage { extraLarge large } format status episodes chapters averageScore genres isAdult \
        countryOfOrigin startDate { year }
        """

    /// Related titles, the anime made from it, characters, and what its readers also liked.
    func extras(_ id: Int) async throws -> MangaExtras {
        let key = "manga-extras-\(id)" + (ParentalStore.shared.allowsAdult ? "-all" : "")
        if let hit = AnimeDiskCache.load(MangaExtras.self, key, maxAge: 5 * 86_400) { return hit }
        let data = try await query("""
            query ($id: Int) { Media(id: $id, type: MANGA) {
              rankings { rank type allTime } tags { name rank isMediaSpoiler isAdult }
              relations { edges { relationType(version: 2) node { \(Self.cardFields) } } }
              recommendations(sort: RATING_DESC, perPage: 16) { nodes { mediaRecommendation { \(Self.cardFields) } } }
              characters(sort: [ROLE, RELEVANCE], perPage: 18) { edges { role node { id name { full } image { large } siteUrl } } }
              staff(sort: RELEVANCE, perPage: 6) { edges { role node { name { full } } } }
            } }
            """, ["id": id])
        guard let m = data["Media"] as? [String: Any] else { throw TrackerError.http(404, "") }
        var x = MangaExtras()
        for e in (m["relations"] as? [String: Any])?["edges"] as? [[String: Any]] ?? [] {
            guard let node = e["node"] as? [String: Any], let how = e["relationType"] as? String else { continue }
            let kind: AniListEntry.Kind = node["type"] as? String == "ANIME" ? .anime : .manga
            guard node["format"] as? String != "NOVEL", node["format"] as? String != "MUSIC", how != "CHARACTER", let entry = Self.entry(node, kind) else { continue }
            x.relations.append(.init(how: how, entry: entry))
        }
        x.recommendations = ((m["recommendations"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? [])
            .compactMap { ($0["mediaRecommendation"] as? [String: Any]).flatMap { $0["type"] as? String == "MANGA" ? Self.entry($0, .manga) : nil } }
        x.characters = ((m["characters"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []).compactMap { e in
            guard let n = e["node"] as? [String: Any], let id = n["id"] as? Int, let name = (n["name"] as? [String: Any])?["full"] as? String else { return nil }
            return .init(id: id, name: name, role: (e["role"] as? String)?.capitalized ?? "", image: (n["image"] as? [String: Any])?["large"] as? String, url: n["siteUrl"] as? String)
        }
        x.authors = ((m["staff"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []).compactMap { e in
            guard let role = e["role"] as? String, role.contains("Story") || role.contains("Art") || role.contains("Original Creator"), !role.contains("Assistant") else { return nil }
            return ((e["node"] as? [String: Any])?["name"] as? [String: Any])?["full"] as? String
        }
        x.tags = (m["tags"] as? [[String: Any]] ?? []).filter { $0["isMediaSpoiler"] as? Bool != true && $0["isAdult"] as? Bool != true && ($0["rank"] as? Int ?? 0) >= 60 }
            .compactMap { $0["name"] as? String }.prefix(8).map { $0 }
        let ranks = (m["rankings"] as? [[String: Any]] ?? []).filter { $0["allTime"] as? Bool == true }
        x.ratedRank = ranks.first { $0["type"] as? String == "RATED" }?["rank"] as? Int
        x.popularRank = ranks.first { $0["type"] as? String == "POPULAR" }?["rank"] as? Int
        AnimeDiskCache.save(x, key)
        return x
    }

    /// What readers of these titles also liked, the most often named first.
    func recommended(from ids: [Int], leaving out: Set<Int>) async throws -> [AniListEntry] {
        let data = try await query("""
            query ($ids: [Int]) { Page(perPage: 12) { media(id_in: $ids, type: MANGA) {
              recommendations(sort: RATING_DESC, perPage: 14) { nodes { rating mediaRecommendation { \(Self.cardFields) } } }
            } } }
            """, ["ids": ids])
        var found: [Int: (entry: AniListEntry, votes: Double)] = [:]
        for m in (data["Page"] as? [String: Any])?["media"] as? [[String: Any]] ?? [] {
            for (i, n) in ((m["recommendations"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).enumerated() {
                guard let node = n["mediaRecommendation"] as? [String: Any], node["type"] as? String == "MANGA", node["format"] as? String != "NOVEL",
                      let e = Self.entry(node, .manga), !out.contains(e.id) else { continue }
                // A title several of them lead to counts for more than one with many votes from a single title.
                found[e.id] = (e, (found[e.id]?.votes ?? 0) + 1 / Double(i + 3) + 0.2)
            }
        }
        return found.values.sorted { ($0.votes, $0.entry.averageScore ?? 0) > ($1.votes, $1.entry.averageScore ?? 0) }.map(\.entry)
    }

    /// The manga an anime was made from.
    func mangaSource(ofAnime id: Int) async throws -> AniListEntry? {
        let data = try await query("query ($id: Int) { Media(id: $id, type: ANIME) { relations { edges { relationType(version: 2) node { \(Self.cardFields) } } } } }", ["id": id])
        let edges = ((data["Media"] as? [String: Any])?["relations"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        let books = edges.compactMap { e -> (String, AniListEntry)? in
            guard let node = e["node"] as? [String: Any], node["type"] as? String == "MANGA", node["format"] as? String != "NOVEL",
                  let how = e["relationType"] as? String, let entry = Self.entry(node, .manga) else { return nil }
            return (how, entry)
        }
        return (books.first { $0.0 == "SOURCE" } ?? books.first { $0.0 == "ADAPTATION" })?.1
    }

    /// Where titles come from, which says how they are laid out.
    func countries(of ids: [Int]) async throws -> [Int: String] {
        let data = try await query("query ($ids: [Int]) { Page(perPage: 50) { media(id_in: $ids, type: MANGA) { id countryOfOrigin } } }", ["ids": ids])
        let media = (data["Page"] as? [String: Any])?["media"] as? [[String: Any]] ?? []
        return media.reduce(into: [:]) { out, m in if let id = m["id"] as? Int, let c = m["countryOfOrigin"] as? String { out[id] = c } }
    }

    /// `country` narrows manga to one origin: "JP", "KR" (manhwa) or "CN" (manhua).
    func chart(_ sort: String, _ kind: AniListEntry.Kind, country: String? = nil) async throws -> [AniListEntry] {
        try await page("sort: $sort, isAdult: false" + (country.map { ", countryOfOrigin: \"\($0)\"" } ?? ""), kind, ["sort": [sort]], "$sort: [MediaSort]")
    }
}
