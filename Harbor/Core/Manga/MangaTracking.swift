import Foundation
import Observation

/// Connects a source's manga to its AniList (and MyAnimeList) entry: finished chapters move the list forward,
/// and list entries open the right title in a source.
@MainActor
@Observable
final class MangaTracking {
    static let shared = MangaTracking()

    struct Link: Codable, Hashable {
        /// nil when the user said this title is not on AniList.
        var anilistId: Int?
        var malId: Int?
        var title: String?
        /// Picked by hand, so a source's own id never replaces it.
        var chosen = false
    }

    private(set) var links: [String: Link]
    /// Chapters finished but not yet accepted by AniList: manga id → chapter number.
    private var pending: [String: Int]
    private static let linksFile = "manga-links.json"
    private static let pendingFile = "manga-pending.json"
    @ObservationIgnored private var isRetrying = false
    @ObservationIgnored private var pushes: [String: Task<Void, Never>] = [:]

    private init() {
        links = Storage.load([String: Link].self, from: Self.linksFile) ?? [:]
        pending = Storage.load([String: Int].self, from: Self.pendingFile) ?? [:]
    }

    // MARK: Matching

    func entry(for mangaId: String) -> AniListEntry? {
        links[mangaId]?.anilistId.flatMap { AniListLibrary.shared.entry($0, .manga) }
    }
    /// Chapters read according to the list.
    func listProgress(_ mangaId: String) -> Int? {
        guard let e = entry(for: mangaId), e.status != .repeating, e.progress > 0 else { return nil }
        return e.progress
    }

    func choose(_ entry: AniListEntry?, for mangaId: String) {
        links[mangaId] = Link(anilistId: entry?.id, malId: entry?.malId, title: entry?.title, chosen: true)
        Storage.save(links, to: Self.linksFile)
    }

    /// MangaDex names the AniList entry itself. Other sources are matched by exact name only: a near miss would
    /// write progress to somebody else's series.
    @discardableResult
    func link(_ manga: MangaSummary) async -> Link? { try? await match(manga) }

    /// nil when AniList has nothing by that name; throws when it couldn't be asked.
    private func match(_ manga: MangaSummary) async throws -> Link? {
        if let held = links[manga.id], held.chosen || held.anilistId != nil { return held }
        var manga = manga
        // Titles reopened from the reading history carry only a name.
        if manga.serverId == MangaDexClient.serverId, manga.anilistId == nil, manga.malId == nil,
           let full = try await MangaDexClient.shared.detail(manga.id) { manga = full }
        var found: Link?
        if let id = manga.anilistId {
            found = Link(anilistId: id, malId: manga.malId, title: manga.title)
        } else {
            let hits = try await AniListStore.shared.search(manga.title, .manga)
            if let hit = hits.first(where: { manga.malId != nil ? $0.malId == manga.malId : $0.matches(title: manga.title) }) {
                found = Link(anilistId: hit.id, malId: hit.malId, title: hit.title)
            } else if let mal = manga.malId {
                found = Link(anilistId: nil, malId: mal, title: manga.title)
            }
        }
        guard let found else { return nil }
        links[manga.id] = found
        Storage.save(links, to: Self.linksFile)
        return found
    }

    /// The title to read for a list entry: one already linked, MangaDex's own cross-reference, else the same name
    /// on the user's extensions and servers. The source being browsed is asked first.
    func readable(_ e: AniListEntry) async -> MangaSummary? {
        let store = MangaStore.shared
        let linked = links.filter { $0.value.anilistId == e.id }.map(\.key)
        let known = store.progress.map(\.summary) + store.favorites.map(\.summary) + MangaDownloads.shared.titles.map(\.manga)
        if let hit = known.first(where: { linked.contains($0.id) && (store.server($0.serverId) != nil) }) { return hit }
        let names = [e.title] + e.altTitles
        func search(_ server: MangaServer) async -> MangaSummary? {
            guard let client = store.client(for: server.id) else { return nil }
            // Sources file titles under their English or their romaji name.
            for name in names.filter({ $0.allSatisfy(\.isASCII) }).prefix(2) {
                let box = MangaHits()
                try? await client.searchEverySource(name) { await box.add($0) }
                if let hit = await box.items.first(where: { hit in e.matches(title: hit.title) || (hit.altTitles ?? []).contains { e.matches(title: $0) } }) {
                    choose(e, for: hit.id)
                    return hit
                }
            }
            return nil
        }
        let active = store.activeServer.flatMap { $0.id == MangaDexClient.serverId ? nil : $0 }
        if let active, let hit = await search(active) { return hit }
        if store.usesMangaDex, let hit = try? await MangaDexClient.shared.find(anilistId: e.id, titles: names) {
            await link(hit)
            return hit
        }
        for server in store.servers where server.id != MangaDexClient.serverId && server.id != active?.id {
            if let hit = await search(server) { return hit }
        }
        return nil
    }

    // MARK: Progress

    var isOn: Bool {
        (AniListStore.shared.isConnected && AniListStore.shared.mangaSyncEnabled) || (MALStore.shared.isConnected && MALStore.shared.mangaSyncEnabled)
    }

    /// A chapter was finished or marked read. Several in a row become one write, for the furthest.
    func finished(_ chapter: MangaChapter, of manga: MangaSummary) {
        guard isOn, let n = chapter.trackedNumber else { return }
        pending[manga.id] = max(pending[manga.id] ?? 0, n)
        Storage.save(pending, to: Self.pendingFile)
        pushes[manga.id]?.cancel()
        pushes[manga.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            await self?.push(manga)
        }
    }

    private func push(_ manga: MangaSummary) async {
        guard let n = pending[manga.id] else { return }
        let link: Link?
        do { link = try await match(manga) } catch { return }   // offline: stays queued
        var ok = true
        if let id = link?.anilistId, AniListStore.shared.isConnected, AniListStore.shared.mangaSyncEnabled {
            ok = await AniListStore.shared.markRead(mediaId: id, chapter: n, title: manga.title)
        }
        if let id = link?.malId, MALStore.shared.isConnected, MALStore.shared.mangaSyncEnabled {
            ok = await MALStore.shared.markRead(malId: id, chapter: n, title: manga.title) && ok
        }
        if ok, pending[manga.id] == n {
            pending[manga.id] = nil
            Storage.save(pending, to: Self.pendingFile)
        }
    }

    /// Sends what couldn't be sent before (offline, or the service was down).
    func retryPending() async {
        guard isOn, !isRetrying else { return }
        isRetrying = true
        defer { isRetrying = false }
        let known = Dictionary(MangaStore.shared.progress.map { ($0.id, $0.summary) }, uniquingKeysWith: { a, _ in a })
        for id in Array(pending.keys) {
            if let manga = known[id] ?? links[id].map({ MangaSummary(id: id, title: $0.title ?? "", anilistId: $0.anilistId, malId: $0.malId) }) {
                await push(manga)
            }
        }
    }

    func forgetPending() {
        pending = [:]
        Storage.remove(Self.pendingFile)
    }
}

private actor MangaHits {
    private(set) var items: [MangaSummary] = []
    func add(_ more: [MangaSummary]) { items += more }
}
