import Foundation
import Observation
import UIKit

/// Manga on the paired screens: follows and reading places kept the same on all of them, chapters sent there to be read, and
/// extensions installed from the links they were added from here. The TV side is HarborTV/Services/Remote/RemoteManga.swift.
///
/// Both sides keep when a title was read, saved or taken off, and whatever happened last wins, so it doesn't matter how
/// often or in which order they talk.
@Observable
@MainActor
final class TVMangaLink {
    static let shared = TVMangaLink()

    enum List: String { case follow = "f", reading = "r" }

    /// One title on the wire. Pages count from 0 here and on the TV, from 1 in `MangaProgressEntry`.
    struct Item: Codable {
        var id: String?
        var al: Int?
        var mal: Int?
        var title: String
        var cover: String?
        var at: Double
        var chapterId: String?
        var chapter: String?
        var label: String?
        var page: Int?
        var pages: Int?
        var done: Bool?
    }
    struct Library: Codable {
        var reading: [Item]?
        var follows: [Item]?
        var removed: [String: Double]?
        /// Ids of the extensions the TV has.
        var extensions: [String]?
    }

    var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.onKey)
            if isOn { sync() }
        }
    }
    private(set) var syncedAt: Date?
    /// Why the last sync didn't work.
    private(set) var problem: String?
    /// The TV is looking for this chapter (or title).
    private(set) var opening: String?
    /// What the viewer should know about the chapter they sent.
    var failure: String?
    private(set) var isSendingExtensions = false
    private(set) var extensionsNote: String?
    private(set) var tvExtensions: Set<String>?

    private static let onKey = "tv.mangaLink", removalsKey = "tv.mangaRemovals"
    private static let unsourced = "anilist-"
    @ObservationIgnored private var removals: [String: Double] = [:]
    /// Whose removals these are.
    @ObservationIgnored private var space = ProfileSpace.current
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false

    private init() {
        isOn = UserDefaults.standard.object(forKey: Self.onKey) as? Bool ?? true
        openSpace()
        NotificationCenter.default.addObserver(forName: .harborProfileChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TVMangaLink.shared.openSpace() }
        }
    }

    private func openSpace() {
        running?.cancel()
        space = .current
        removals = space.defaults.dictionary(forKey: Self.removalsKey) as? [String: Double] ?? [:]
    }

    /// Nobody can tell which titles are adult, so with the adult filter locked nothing comes over.
    private var target: TVRemoteTarget? { ParentalStore.shared.locksAdult ? nil : TVRemoteStore.shared.target }
    /// Every paired screen that shares this person's lists.
    private var screens: [TVRemoteTarget] { ParentalStore.shared.locksAdult ? [] : LinkCenter.shared.screens.filter(\.keepsInSync) }
    var tvName: String? { target?.name }

    // MARK: Ids

    /// MangaDex and extension titles have the same id in both apps. A Suwayomi server's are only known to this phone.
    private static func shared(_ id: String) -> String? { id.hasPrefix(MangaDexClient.serverId + "~") || id.hasPrefix(MangaExtensionStore.prefix) ? id : nil }
    private static func source(of id: String) -> String? { id.firstIndex(of: "~").map { String(id[..<$0]) } }
    private static func anilistId(_ mangaId: String) -> Int? {
        MangaTracking.shared.links[mangaId]?.anilistId ?? (mangaId.hasPrefix(unsourced) ? Int(mangaId.dropFirst(unsourced.count)) : nil)
    }
    /// A title the TV sent that none of the sources here has been matched to yet. Its page looks for one.
    static func needsSource(_ mangaId: String) -> Bool { mangaId.hasPrefix(unsourced) }

    private static func keys(_ list: List, id: String?, al: Int?) -> [String] { [id, al.map { "a:\($0)" }].compactMap { $0.map { "\(list.rawValue)|\($0)" } } }
    private static func isSame(_ mangaId: String, _ item: Item) -> Bool {
        if let id = item.id, mangaId == id { return true }
        return item.al != nil && anilistId(mangaId) == item.al
    }

    // MARK: Removals

    /// Remembers that a title was taken off a list (or put back), so the TV's copy doesn't undo it.
    func changed(_ mangaId: String, in list: List, removed: Bool) {
        for key in Self.keys(list, id: Self.shared(mangaId), al: Self.anilistId(mangaId)) { removals[key] = removed ? Self.now : nil }
        saveRemovals()
        sync()
    }
    private static var now: Double { (Date().timeIntervalSince1970 * 1000).rounded() }
    private func saveRemovals() {
        let oldest = Self.now - 90 * 86_400_000
        removals = removals.filter { $0.value > oldest }
        if removals.count > 300 { removals = Dictionary(uniqueKeysWithValues: removals.sorted { $0.value > $1.value }.prefix(300).map { ($0.key, $0.value) }) }
        space.defaults.set(removals, forKey: Self.removalsKey)
    }
    private func isRemoved(_ list: List, id: String?, al: Int?, at: Double) -> Bool { Self.keys(list, id: id, al: al).contains { (removals[$0] ?? -1) >= at } }

    // MARK: Sync

    /// Exchanges lists with the TV. Says nothing when the TV is off: the next time both are on settles it.
    func sync() {
        guard isOn, !screens.isEmpty else { return }
        guard running == nil else { again = true; return }
        running = Task {
            repeat {
                again = false
                for screen in screens where !Task.isCancelled { await exchange(screen) }
            } while again && !Task.isCancelled
            running = nil
        }
    }

    /// Waits for what `sync` started, before iOS stops the app.
    func finish() async { await running?.value }

    private func exchange(_ screen: TVRemoteTarget) async {
        // What another screen says, or doesn't, isn't this one's problem.
        let isSelected = screen.id == target?.id
        do {
            let answer = try await TVRemoteAPI(screen).manga("sync", body: outgoing())
            try Task.checkCancellation()
            guard isOn, screens.contains(where: { $0.id == screen.id }) else { return }
            let before = removals.count + MangaStore.shared.progress.count + MangaStore.shared.favorites.count
            take(try JSONDecoder().decode(Library.self, from: answer), isSelected: isSelected)
            // Something new for the screens that came before this one.
            if screens.count > 1, removals.count + MangaStore.shared.progress.count + MangaStore.shared.favorites.count != before { again = true }
            if isSelected {
                syncedAt = Date()
                problem = nil
            }
        } catch is CancellationError {
        } catch { if isSelected { problem = Self.message(error) } }
    }

    private static func message(_ error: Error) -> String {
        if case TVRemoteError.server(404)? = error as? TVRemoteError { return "Update Harbor on the TV to share manga with it." }
        return error is DecodingError ? "The TV sent something this version of Harbor can't read." : error.localizedDescription
    }

    private static func item(_ id: String, title: String, cover: String?, at: Double) -> Item? {
        let known = shared(id), al = anilistId(id)
        guard known != nil || al != nil else { return nil }
        // A server of the viewer's own serves its covers with a password.
        let cover = cover.flatMap { (known != nil || needsSource(id)) && $0.hasPrefix("https://") ? $0 : nil }
        return Item(id: known, al: al, mal: MangaTracking.shared.links[id]?.malId, title: title, cover: cover, at: at.rounded())
    }

    /// The TV takes 64 KB at a time; the oldest titles stay behind if there are that many.
    private func outgoing() -> [String: Any] {
        let store = MangaStore.shared
        var reading: [Item] = store.progress.prefix(60).compactMap { p in
            guard var i = Self.item(p.id, title: p.title, cover: p.cover, at: p.updatedAt) else { return nil }
            i.chapterId = Self.shared(p.chapterId)
            i.chapter = p.chapterNumber
            i.label = p.chapterLabel
            i.page = max(0, p.page - 1)
            i.pages = p.totalPages
            i.done = p.completed == true
            return i
        }
        var follows = store.favorites.prefix(200).compactMap { Self.item($0.id, title: $0.title, cover: $0.cover, at: $0.addedAt) }
        while true {
            let library = Library(reading: reading, follows: follows, removed: removals)
            guard let data = try? JSONEncoder().encode(library) else { return [:] }
            if data.count < 60_000 || (reading.count < 10 && follows.count < 10) {
                return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            }
            if follows.count >= reading.count { follows.removeLast(max(1, follows.count / 5)) } else { reading.removeLast(max(1, reading.count / 5)) }
        }
    }

    private func take(_ library: Library, isSelected: Bool) {
        let store = MangaStore.shared, tracking = MangaTracking.shared, now = Self.now
        for (key, at) in library.removed ?? [:] where removals[key] ?? 0 < at { removals[key] = min(at, now) }
        saveRemovals()
        var progress = store.progress.filter { !isRemoved(.reading, id: Self.shared($0.id), al: Self.anilistId($0.id), at: $0.updatedAt.rounded()) }
        var favorites = store.favorites.filter { !isRemoved(.follow, id: Self.shared($0.id), al: Self.anilistId($0.id), at: $0.addedAt.rounded()) }
        var read: [(mangaId: String, chapterId: String)] = []

        /// Where the title lives here: in its own source, else wherever its page finds it.
        func place(_ i: Item) -> (id: String, source: String?)? {
            if let id = i.id, let source = Self.source(of: id), store.server(source) != nil { return (id, source) }
            return i.al.map { (Self.unsourced + "\($0)", nil) }
        }
        for i in library.reading ?? [] {
            let at = min(i.at, now)
            guard let label = i.label, !isRemoved(.reading, id: i.id, al: i.al, at: at) else { continue }
            let held = progress.firstIndex { Self.isSame($0.id, i) }
            // Half a second either way is the same moment, rounded.
            if let held, progress[held].updatedAt + 500 >= at { continue }
            guard let home = place(i) else { continue }
            if let al = i.al { tracking.adopt(al, malId: i.mal, title: i.title, for: home.id) }
            let pages = max(0, i.pages ?? 0), done = i.done == true
            let entry = MangaProgressEntry(id: home.id, title: i.title, cover: i.cover ?? held.flatMap { progress[$0].cover }, sourceId: home.source,
                                           chapterId: home.source == nil ? "" : i.chapterId ?? "", chapterNumber: i.chapter, chapterLabel: label,
                                           page: done ? pages : min((i.page ?? 0) + 1, max(1, pages)), totalPages: pages, updatedAt: at, completed: done)
            if let held { progress.remove(at: held) }
            progress.append(entry)
            if done, !entry.chapterId.isEmpty { read.append((home.id, entry.chapterId)) }
            if i.al != nil, let n = i.chapter.flatMap(Double.init), (0..<100_000).contains(n) { tracking.noteRead(done ? Int(n) : Int(n) - 1, series: tracking.series(home.id)) }
        }
        for i in library.follows ?? [] {
            let at = min(i.at, now)
            guard !isRemoved(.follow, id: i.id, al: i.al, at: at), !favorites.contains(where: { Self.isSame($0.id, i) }), let home = place(i) else { continue }
            if let al = i.al { tracking.adopt(al, malId: i.mal, title: i.title, for: home.id) }
            favorites.append(MangaFavEntry(id: home.id, title: i.title, cover: i.cover, sourceId: home.source, addedAt: at))
        }
        store.adopt(progress: progress, favorites: favorites, read: read)
        if isSelected { tvExtensions = library.extensions.map(Set.init) }
    }

    // MARK: Reading on the TV

    /// Opens a chapter in the TV's reader; without one, wherever reading stands. True once it is on the TV's screen.
    /// `page` counts from 0.
    @discardableResult
    func read(_ manga: MangaSummary, chapter: MangaChapter?, page: Int?, pages: Int?) async -> Bool {
        guard let target, opening == nil else { return false }
        failure = nil
        opening = chapter?.id ?? manga.id
        defer { opening = nil }
        await MangaTracking.shared.link(manga)
        var item = Self.item(manga.id, title: manga.title, cover: manga.cover, at: Self.now)
            ?? Item(title: manga.title, at: Self.now)
        if item.al == nil { item.al = manga.anilistId }
        guard item.id != nil || item.al != nil else {
            failure = "The TV can't reach this title's source, and it has no AniList page to find it by."
            return false
        }
        if let chapter {
            item.chapterId = Self.shared(chapter.id)
            item.chapter = chapter.chapter
            item.label = chapter.label
            // A place in shuffled pages means nothing in another source.
            let isShuffled = MangaStore.shared.shuffledServers.contains(manga.serverId)
            item.page = isShuffled ? 0 : page
            item.pages = isShuffled ? nil : pages
        }
        do {
            let api = TVRemoteAPI(target)
            guard let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any] else { return false }
            _ = try await api.manga("open", body: body)
            // It looks through its own sources first.
            for _ in 0..<60 {
                try await Task.sleep(for: .seconds(1))
                let state = try await api.state()
                guard state.opening == nil else { continue }
                failure = state.openError
                return state.openError == nil
            }
            failure = "The TV is still looking for a source."
        } catch is CancellationError {
        } catch { failure = Self.message(error) }
        return false
    }

    // MARK: Extensions

    /// Installed here from a link, and not on the TV as far as its last answer says.
    var missingExtensions: [MangaExtensionStore.Installed] {
        guard let tvExtensions, !MangaExtensionStore.shared.isBlocked else { return [] }
        return MangaExtensionStore.shared.installed.filter { $0.isEnabled && $0.manifest.manifestURI?.hasPrefix("https://") == true && !tvExtensions.contains($0.id)
            && !MangaStore.shared.shuffledServers.contains($0.serverId) }
    }

    /// The TV downloads them itself, from where this phone did. Their settings stay here.
    func sendExtensions() async {
        struct Answer: Codable { struct Failed: Codable { var message: String }; var added: [String]; var failed: [Failed]; var extensions: [String] }
        let missing = missingExtensions
        guard let target, !missing.isEmpty, !isSendingExtensions else { return }
        isSendingExtensions = true
        extensionsNote = nil
        defer { isSendingExtensions = false }
        do {
            let data = try await TVRemoteAPI(target).manga("extensions", body: ["urls": missing.prefix(12).compactMap(\.manifest.manifestURI)], timeout: 180)
            let answer = try JSONDecoder().decode(Answer.self, from: data)
            tvExtensions = Set(answer.extensions)
            let setUp = missing.filter { !$0.values.isEmpty || $0.manifest.userConfig?.requiresConfig == true }.map(\.manifest.name)
            extensionsNote = ([answer.failed.first.map { "\(answer.failed.count) couldn't be added: \($0.message)" },
                               setUp.isEmpty ? nil : "Set up \(setUp.formatted()) on the TV; settings aren't sent."] as [String?]).compactMap { $0 }.joined(separator: " ")
            if answer.failed.isEmpty { Haptics.success() } else { Haptics.warn() }
        } catch { extensionsNote = Self.message(error) }
    }
}
