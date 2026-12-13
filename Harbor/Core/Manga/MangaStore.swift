import Foundation
import Observation

/// Manga state: the Suwayomi servers the user added, favourites, reading progress and reader preferences.
/// Mirrors desktop's manga sources / manga-favorites / manga-progress stores. Sources are MangaDex (built in)
/// and any Suwayomi servers the user adds.
@Observable
@MainActor
final class MangaStore {
    static let shared = MangaStore()

    /// Desktop's CONTINUE_READING_LIMIT.
    static let continueLimit = 24

    /// Every source: MangaDex unless it was switched off, the installed extensions, then the user's own servers.
    var servers: [MangaServer] { (usesMangaDex ? [MangaDexClient.server] : []) + MangaExtensionStore.shared.servers + ownServers }
    /// Suwayomi servers the user added.
    private(set) var ownServers: [MangaServer] = []
    var usesMangaDex: Bool {
        didSet {
            UserDefaults.standard.set(usesMangaDex, forKey: "manga.usesMangaDex")
            if !servers.contains(where: { $0.id == activeServerId }) { activeServerId = servers.first?.id ?? "" }
        }
    }
    /// Titles read in another language than the usual one: manga id → language code.
    private(set) var titleLanguages: [String: String] = [:]
    var activeServerId: String {
        didSet { UserDefaults.standard.set(activeServerId, forKey: Self.activeKey) }
    }
    private(set) var favorites: [MangaFavEntry] = []
    /// Newest first.
    private(set) var progress: [MangaProgressEntry] = []
    /// Manga id → chapter ids marked read on this device.
    private(set) var readChapters: [String: [String]] = [:]
    var prefs: MangaReaderPrefs {
        didSet { if let d = try? JSONEncoder().encode(prefs) { UserDefaults.standard.set(d, forKey: Self.prefsKey) } }
    }

    private static let activeKey = "manga.activeServer"
    private static let prefsKey = "manga.readerPrefs"
    private static let serversFile = "manga-servers.json"
    private static let favoritesFile = "manga-favorites.json"
    private static let progressFile = "manga-progress.json"
    private static let readFile = "manga-read.json"

    @ObservationIgnored private var clients: [String: SuwayomiClient] = [:]
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var pushTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var chapterCache: [String: [MangaChapter]] = [:]

    private init() {
        ownServers = Storage.load([MangaServer].self, from: Self.serversFile) ?? []
        usesMangaDex = UserDefaults.standard.object(forKey: "manga.usesMangaDex") as? Bool ?? true
        titleLanguages = UserDefaults.standard.dictionary(forKey: "manga.titleLanguages") as? [String: String] ?? [:]
        favorites = Storage.load([MangaFavEntry].self, from: Self.favoritesFile) ?? []
        progress = (Storage.load([MangaProgressEntry].self, from: Self.progressFile) ?? []).sorted { $0.updatedAt > $1.updatedAt }
        readChapters = Storage.load([String: [String]].self, from: Self.readFile) ?? [:]
        activeServerId = UserDefaults.standard.string(forKey: Self.activeKey) ?? ""
        prefs = UserDefaults.standard.data(forKey: Self.prefsKey)
            .flatMap { try? JSONDecoder().decode(MangaReaderPrefs.self, from: $0) } ?? MangaReaderPrefs()
        if !servers.contains(where: { $0.id == activeServerId }) { activeServerId = servers.first?.id ?? "" }
        syncImageAuth()
    }

    // MARK: Servers

    var activeServer: MangaServer? { servers.first { $0.id == activeServerId } ?? servers.first }

    func server(_ id: String) -> MangaServer? { servers.first { $0.id == id } }

    func client(for serverId: String) -> (any MangaSourceClient)? {
        if serverId == MangaDexClient.serverId { return MangaDexClient.shared }
        if serverId.hasPrefix(MangaExtensionStore.prefix) { return MangaExtensionStore.shared.client(for: serverId) }
        if let c = clients[serverId] { return c }
        guard let s = server(serverId) else { return nil }
        let c = SuwayomiClient(serverId: s.id, base: s.baseUrl, user: s.username, password: MangaKeychain.get(s.id))
        clients[serverId] = c
        return c
    }

    /// The client that owns a title: its recorded server, else the active one.
    func client(owning manga: MangaSummary) -> (any MangaSourceClient)? {
        if manga.serverId.hasPrefix(MangaExtensionStore.prefix) { return client(for: manga.serverId) }   // its ids mean nothing elsewhere
        return client(for: manga.serverId) ?? activeServer.flatMap { client(for: $0.id) }
    }

    /// Checks the address against a live server, then saves it and makes it the active source.
    /// Returns the probe so the caller can show why it failed.
    func addServer(name: String, address: String, username: String, password: String) async -> SuwayomiProbe {
        guard let n = SuwayomiURL.normalize(address) else { return SuwayomiProbe(ok: false, reason: .notFound) }
        let user = username.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? n.user
        let pass = username.trimmingCharacters(in: .whitespaces).isEmpty ? (n.pass ?? "") : password
        // Desktop's id: "custom-suwayomi-" + the credential-free address, slugged, at most 72 characters.
        let slug = n.base.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
        let id = String("custom-suwayomi-\(slug)".prefix(72))
        let probe = await SuwayomiClient(serverId: id, base: n.base, user: user, password: pass).probe()
        guard probe.ok else { return probe }
        let server = MangaServer(id: id, name: name.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? probe.name ?? n.base,
                                 baseUrl: n.base, username: user)
        if user != nil { MangaKeychain.set(pass, for: id) } else { MangaKeychain.remove(id) }
        ownServers.removeAll { $0.id == id }
        ownServers.append(server)
        clients[id] = nil
        activeServerId = id
        persistServers()
        return probe
    }

    func removeServer(_ id: String) {
        guard id != MangaDexClient.serverId else { usesMangaDex = false; return }
        ownServers.removeAll { $0.id == id }
        clients[id] = nil
        MangaKeychain.remove(id)
        if activeServerId == id { activeServerId = servers.first?.id ?? "" }
        persistServers()
    }

    /// An extension was added, removed, updated or switched.
    func sourcesChanged() {
        if !servers.contains(where: { $0.id == activeServerId }) { activeServerId = servers.first?.id ?? "" }
        forgetChapters()
    }

    private func persistServers() {
        Storage.save(ownServers, to: Self.serversFile)
        syncImageAuth()
    }

    /// Covers and pages are served by the Suwayomi server itself, so its basic-auth header goes with them.
    private func syncImageAuth() {
        var map: [String: String] = [:]
        for s in servers {
            guard let user = s.username, !user.isEmpty else { continue }
            let pass = MangaKeychain.get(s.id) ?? ""
            map[s.baseUrl] = "Basic " + Data("\(user):\(pass)".utf8).base64EncodedString()
        }
        MangaImageLoader.shared.setAuth(map)
    }

    // MARK: Chapters (memory cache so the reader and the title page share one list)

    func language(for mangaId: String) -> String { titleLanguages[mangaId] ?? prefs.language }

    func setLanguage(_ code: String, for mangaId: String) {
        titleLanguages[mangaId] = code == prefs.language ? nil : code
        chapterCache[mangaId] = nil
        UserDefaults.standard.set(titleLanguages, forKey: "manga.titleLanguages")
    }

    /// The reading language changed, so every cached chapter list is for the wrong one.
    func forgetChapters() { chapterCache = [:] }

    func cachedChapters(_ mangaId: String) -> [MangaChapter]? { chapterCache[mangaId] }

    func chapters(for manga: MangaSummary, refresh: Bool = false) async throws -> [MangaChapter] {
        if !refresh, let hit = chapterCache[manga.id], !hit.isEmpty { return hit }
        guard let client = client(owning: manga) else { throw SuwayomiError(message: "The source this title came from is no longer added.") }
        do {
            let list = try await client.chapters(manga.id, refresh: refresh)
            if !list.isEmpty { chapterCache[manga.id] = list }
            return list
        } catch {
            // Offline: what is saved on the device can still be read.
            let local = MangaDownloads.shared.chapters(of: manga.id)
            if !local.isEmpty { return local }
            throw error
        }
    }

    // MARK: Favourites

    func isFavorite(_ id: String) -> Bool { favorites.contains { $0.id == id } }

    /// Toggles a favourite and mirrors it into the Suwayomi server's own library, as desktop does.
    func toggleFavorite(_ manga: MangaSummary) {
        let adding = !isFavorite(manga.id)
        if adding {
            favorites.insert(MangaFavEntry(id: manga.id, title: manga.title, cover: manga.cover,
                                           sourceId: manga.serverId.nilIfEmpty ?? activeServer?.id,
                                           addedAt: Date().timeIntervalSince1970 * 1000), at: 0)
        } else {
            favorites.removeAll { $0.id == manga.id }
        }
        Storage.save(favorites, to: Self.favoritesFile)
        if let client = client(owning: manga) {
            Task { try? await client.setLibrary(manga.id, inLibrary: adding) }
        }
    }

    // MARK: Progress

    func progressEntry(_ mangaId: String) -> MangaProgressEntry? { progress.first { $0.id == mangaId } }

    /// Desktop's `resumePageForChapter`: the zero-based page to reopen a chapter at, when it is the one in progress.
    func resumePage(mangaId: String, chapterId: String) -> Int? {
        guard let e = progressEntry(mangaId), e.chapterId == chapterId, e.completed != true else { return nil }
        return max(0, e.page - 1)
    }

    func isRead(_ mangaId: String, _ chapter: MangaChapter) -> Bool {
        if chapter.serverRead || (readChapters[mangaId]?.contains(chapter.id) ?? false) { return true }
        // Read somewhere else, according to AniList.
        guard let n = chapter.chapter.flatMap(Double.init), let done = MangaTracking.shared.listProgress(mangaId) else { return false }
        return n <= Double(done)
    }

    /// Desktop's `recordMangaProgress`: moves the title to the front of the continue list, marks the chapter
    /// read when completed, and pushes the position to the server after a 1.5 s pause.
    func record(manga: MangaSummary, chapter: MangaChapter, page: Int, totalPages: Int, completed: Bool) {
        guard !manga.id.isEmpty, !manga.title.isEmpty else { return }
        let entry = MangaProgressEntry(id: manga.id, title: manga.title, cover: manga.cover,
                                       sourceId: manga.serverId.nilIfEmpty ?? activeServer?.id,
                                       chapterId: chapter.id, chapterNumber: chapter.chapter, chapterLabel: chapter.label,
                                       page: page, totalPages: totalPages,
                                       updatedAt: Date().timeIntervalSince1970 * 1000, completed: completed)
        progress.removeAll { $0.id == manga.id }
        progress.insert(entry, at: 0)
        if completed {
            let isNew = !(readChapters[manga.id]?.contains(chapter.id) ?? false)
            setRead(manga.id, chapter.id, true, save: false)
            if isNew { MangaTracking.shared.finished(chapter, of: manga) }
        }
        scheduleSave()

        guard let client = client(owning: manga) else { return }
        let key = chapter.id
        pushTasks[key]?.cancel()
        pushTasks[key] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            await client.pushProgress(chapterId: key, page: max(0, page - 1), totalPages: totalPages, completed: completed)
            self?.pushTasks[key] = nil
        }
    }

    func removeProgress(_ mangaId: String) {
        progress.removeAll { $0.id == mangaId }
        scheduleSave()
    }

    func setRead(_ mangaId: String, _ chapterId: String, _ read: Bool, save: Bool = true) {
        var list = readChapters[mangaId] ?? []
        if read {
            guard !list.contains(chapterId) else { return }
            list.insert(chapterId, at: 0)
        } else {
            guard list.contains(chapterId) else { return }
            list.removeAll { $0 == chapterId }
        }
        readChapters[mangaId] = list.isEmpty ? nil : list
        if save { scheduleSave() }
    }

    /// Marks a chapter read from the chapter list and tells the server (which only ever sets "read").
    func markRead(manga: MangaSummary, chapter: MangaChapter, read: Bool) {
        setRead(manga.id, chapter.id, read)
        if read { MangaTracking.shared.finished(chapter, of: manga) }
        guard read, let client = client(owning: manga) else { return }
        Task { await client.pushProgress(chapterId: chapter.id, page: max(0, chapter.pages - 1), totalPages: chapter.pages, completed: true) }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes progress now (call when the reader closes).
    func flush() {
        saveTask?.cancel()
        Storage.save(progress, to: Self.progressFile)
        Storage.save(readChapters, to: Self.readFile)
    }
}
