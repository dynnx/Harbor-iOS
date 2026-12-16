import Foundation
import Observation

/// AniList's list statuses, in the order its own app shows them.
enum AniListStatus: String, Codable, CaseIterable, Identifiable {
    case current = "CURRENT", repeating = "REPEATING", planning = "PLANNING", completed = "COMPLETED", paused = "PAUSED", dropped = "DROPPED"
    var id: String { rawValue }

    func title(_ kind: AniListEntry.Kind) -> String {
        switch self {
        case .current: kind == .anime ? "Watching" : "Reading"
        case .repeating: kind == .anime ? "Rewatching" : "Rereading"
        case .planning: kind == .anime ? "Plan to watch" : "Plan to read"
        case .completed: "Completed"
        case .paused: "Paused"
        case .dropped: "Dropped"
        }
    }
    var symbol: String {
        switch self {
        case .current: "play.circle"
        case .repeating: "arrow.triangle.2.circlepath"
        case .planning: "bookmark"
        case .completed: "checkmark.circle"
        case .paused: "pause.circle"
        case .dropped: "xmark.circle"
        }
    }
}

/// One AniList title. `status` is nil for titles that are only being looked at (charts, search), not listed.
struct AniListEntry: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case anime = "ANIME", manga = "MANGA" }

    /// AniList media id.
    var id: Int
    var entryId: Int?
    var kind: Kind
    var status: AniListStatus?
    var progress: Int = 0
    /// Out of 10; 0 means not scored.
    var score: Double = 0
    var updatedAt: Date?
    var title: String
    var altTitles: [String] = []
    var cover: String?
    var banner: String?
    var synopsis: String?
    var format: String?
    var mediaStatus: String?
    /// Episodes or chapters, once AniList knows the final count.
    var total: Int?
    var year: Int?
    var averageScore: Int?
    var genres: [String] = []
    var malId: Int?
    var kitsuId: Int?
    /// Next episode to air and when.
    var nextEpisode: Int?
    var nextAirsAt: Date?
    /// Where the publisher offers it to read, in English.
    var officialLinks: [Link] = []
    /// Where it is from: "JP", "KR" (manhwa), "CN" or "TW" (manhua).
    var country: String?

    struct Link: Codable, Hashable, Identifiable {
        var site: String
        var url: String
        var id: String { url }
    }

    var nextNumber: Int { progress + 1 }

    /// Episodes out so far, when AniList knows.
    var released: Int? {
        guard kind == .anime else { return nil }
        if let nextEpisode { return nextEpisode - 1 }
        return mediaStatus == "FINISHED" ? total : nil
    }
    /// There is something to play or read next.
    var isReady: Bool {
        if mediaStatus == "NOT_YET_RELEASED" { return false }
        if let total, total > 0, progress >= total { return false }
        if let released { return progress < released }
        return true
    }
    /// Episodes out but not watched.
    var behind: Int? { released.map { max(0, $0 - progress) } }
    var fraction: Double? { total.flatMap { $0 > 0 ? min(1, Double(progress) / Double($0)) : nil } }
    var unit: String { kind == .anime ? "episode" : "chapter" }

    var progressText: String {
        let short = kind == .anime ? "Ep" : "Ch"
        return total.map { "\(short) \(progress) of \($0)" } ?? "\(short) \(progress)"
    }

    var siteURL: URL { URL(string: "https://anilist.co/\(kind.rawValue.lowercased())/\(id)")! }

    var meta: MetaItem {
        MetaItem(id: kitsuId.map { "kitsu:\($0)" } ?? "anilist:\(id)", type: format == "MOVIE" ? "movie" : "series", name: title,
                 poster: cover, background: banner, description: synopsis, releaseInfo: year.map(String.init),
                 imdbRating: averageScore.map { String(format: "%.1f", Double($0) / 10) }, genres: genres.isEmpty ? nil : genres)
    }
    /// The video the next episode plays from. Anime catalogs number episodes per entry, like AniList.
    var nextVideoId: String? { meta.type == "movie" ? nil : "\(meta.id):\(nextNumber)" }

    /// Same name under any of the titles, ignoring case and punctuation.
    func matches(title other: String) -> Bool {
        let key = Self.key(other)
        return !key.isEmpty && ([title] + altTitles).contains { Self.key($0) == key }
    }
    static func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
}

/// The signed-in user's AniList anime and manga lists, kept on the device so Home has them at launch.
@MainActor
@Observable
final class AniListLibrary {
    private(set) static var shared = AniListLibrary()
    static func useActiveProfile() { shared = AniListLibrary() }
    @ObservationIgnored private let space = ProfileSpace.current

    private(set) var anime: [AniListEntry] = []
    private(set) var manga: [AniListEntry] = []
    private(set) var lastSync: Date?
    private(set) var isSyncing = false
    private(set) var failure: String?
    /// Titles taken off the home rails; they come back when their progress moves.
    private(set) var hidden: [String: Int] = [:]

    private struct Saved: Codable { var userId: Int; var at: Date; var anime: [AniListEntry]; var manga: [AniListEntry] }
    private static let file = "anilist-lists.json"
    @ObservationIgnored private var running: Task<Void, Never>?
    private var store: AniListStore { .shared }

    private init() {
        hidden = ProfileSpace.current.defaults.dictionary(forKey: "anilist.hidden") as? [String: Int] ?? [:]
        if let s = Storage.load(Saved.self, from: ProfileSpace.current.file(Self.file)), s.userId == AniListStore.shared.session?.userId {
            anime = s.anime; manga = s.manga; lastSync = s.at
        }
    }

    var isActive: Bool { store.isConnected }

    // MARK: Reading the lists

    func refreshIfStale(after seconds: TimeInterval = 300) async {
        await MangaTracking.shared.retryPending()     // MyAnimeList may be linked on its own
        guard isActive else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < seconds { return }
        await refresh()
    }

    func refresh() async {
        if let running { return await running.value }
        let task = Task { await load() }
        running = task
        await task.value
        running = nil
    }

    private func load() async {
        guard let session = store.session else { return }
        isSyncing = true
        defer { isSyncing = false }
        // Reading done offline goes up first, so the lists that come back already include it.
        await MangaTracking.shared.retryPending()
        do {
            let lists = "lists { isCustomList entries { id status progress score(format: POINT_10_DECIMAL) updatedAt media { \(AniListStore.mediaFields) } } }"
            let data = try await store.query("""
                query ($user: Int) {
                  anime: MediaListCollection(userId: $user, type: ANIME) { \(lists) }
                  manga: MediaListCollection(userId: $user, type: MANGA) { \(lists) }
                }
                """, ["user": session.userId])
            var newAnime = Self.entries(data["anime"], .anime)
            let newManga = Self.entries(data["manga"], .manga).filter { $0.format != "NOVEL" }
            // Stream addons index anime by Kitsu id.
            let open = newAnime.filter { [.current, .repeating, .planning, .paused].contains($0.status) }.map(\.id)
            for start in stride(from: 0, to: open.count, by: 100) {
                let ids = Array(open[start..<min(start + 100, open.count)])
                let map = await AnimeKitsuMap.shared.kitsuIDs("anilist", ids)
                for i in newAnime.indices { if let k = map[newAnime[i].id] { newAnime[i].kitsuId = k } }
            }
            guard store.session?.userId == session.userId else { return }   // signed out meanwhile
            anime = newAnime
            manga = newManga
            lastSync = Date()
            failure = nil
            save()
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    private static func entries(_ raw: Any?, _ kind: AniListEntry.Kind) -> [AniListEntry] {
        var seen = Set<Int>()
        let lists = (raw as? [String: Any])?["lists"] as? [[String: Any]] ?? []
        // A title on a custom list is usually on its status list too.
        return lists.sorted { ($0["isCustomList"] as? Bool ?? false) == false && ($1["isCustomList"] as? Bool ?? false) }
            .flatMap { $0["entries"] as? [[String: Any]] ?? [] }
            .compactMap { row -> AniListEntry? in
                guard let media = row["media"] as? [String: Any], var e = AniListStore.entry(media, kind), seen.insert(e.id).inserted else { return nil }
                e.entryId = row["id"] as? Int
                e.status = (row["status"] as? String).flatMap(AniListStatus.init)
                e.progress = row["progress"] as? Int ?? 0
                e.score = (row["score"] as? NSNumber)?.doubleValue ?? 0
                e.updatedAt = (row["updatedAt"] as? NSNumber).flatMap { $0.doubleValue > 0 ? Date(timeIntervalSince1970: $0.doubleValue) : nil }
                return e
            }
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    }

    func signedOut() {
        running?.cancel()
        anime = []; manga = []; lastSync = nil; failure = nil; hidden = [:]
        space.defaults.removeObject(forKey: "anilist.hidden")
        Storage.remove(space.file(Self.file))
    }

    private func save() {
        guard let user = store.session?.userId else { return }
        Storage.save(Saved(userId: user, at: lastSync ?? Date(), anime: anime, manga: manga), to: space.file(Self.file))
    }

    // MARK: Shelves

    func entry(_ id: Int, _ kind: AniListEntry.Kind) -> AniListEntry? { (kind == .anime ? anime : manga).first { $0.id == id } }

    func entries(_ kind: AniListEntry.Kind, _ status: AniListStatus) -> [AniListEntry] {
        (kind == .anime ? anime : manga).filter { $0.status == status }
    }

    private func inProgress(_ list: [AniListEntry]) -> [AniListEntry] {
        list.filter { ($0.status == .current || $0.status == .repeating) && hidden["\($0.id)"] != $0.progress }
    }
    /// Watching, with an episode out that hasn't been seen.
    var continueWatching: [AniListEntry] { inProgress(anime).filter(\.isReady) }
    var continueReading: [AniListEntry] { inProgress(manga).filter(\.isReady) }
    /// Watching and caught up (or not started airing): when the next one lands.
    var upcoming: [AniListEntry] {
        anime.filter { [.current, .repeating, .planning].contains($0.status) && ($0.nextAirsAt ?? .distantPast) > Date() }
            .filter { $0.status != .planning || $0.nextEpisode == 1 }
            .sorted { ($0.nextAirsAt ?? .distantFuture) < ($1.nextAirsAt ?? .distantFuture) }
    }

    func hide(_ e: AniListEntry) {
        hidden["\(e.id)"] = e.progress
        space.defaults.set(hidden, forKey: "anilist.hidden")
    }

    /// The list entry behind a title page, by anime catalog id and then by name.
    func anime(for meta: MetaItem) -> AniListEntry? {
        let parts = meta.id.split(separator: ":").map(String.init)
        guard parts.count >= 2, let n = Int(parts[1]) else { return nil }
        switch parts[0] {
        case "kitsu": return anime.first { $0.kitsuId == n }
        case "anilist": return entry(n, .anime)
        case "mal": return anime.first { $0.malId == n }
        default: return nil
        }
    }

    // MARK: Changing entries

    /// Writes to AniList, then mirrors the answer here. Returns nil when it failed.
    @discardableResult
    func update(_ e: AniListEntry, status: AniListStatus? = nil, progress: Int? = nil, score: Double? = nil) async -> AniListEntry? {
        do {
            let row = try await store.saveEntry(mediaId: e.id, status: status, progress: progress, score: score)
            var next = entry(e.id, e.kind) ?? e
            next.entryId = row["id"] as? Int
            next.status = (row["status"] as? String).flatMap(AniListStatus.init) ?? status ?? next.status
            next.progress = row["progress"] as? Int ?? progress ?? next.progress
            next.score = (row["score"] as? NSNumber)?.doubleValue ?? score ?? next.score
            next.updatedAt = Date()
            put(next)
            failure = nil
            return next
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }

    /// Moves progress one step; the last episode or chapter completes the title.
    @discardableResult
    func advance(_ e: AniListEntry) async -> AniListEntry? {
        let n = e.nextNumber
        let done = (e.total ?? 0) > 0 && n >= (e.total ?? 0)
        return await update(e, status: done ? .completed : (e.status == .repeating ? .repeating : .current), progress: n)
    }

    func remove(_ e: AniListEntry) async -> Bool {
        guard let entryId = e.entryId, (try? await store.deleteEntry(entryId)) == true else {
            failure = "AniList didn't remove it. Try again."
            return false
        }
        if e.kind == .anime { anime.removeAll { $0.id == e.id } } else { manga.removeAll { $0.id == e.id } }
        save()
        return true
    }

    func put(_ e: AniListEntry) {
        if e.kind == .anime { anime.removeAll { $0.id == e.id }; anime.insert(e, at: 0) }
        else { manga.removeAll { $0.id == e.id }; manga.insert(e, at: 0) }
        save()
    }
}
