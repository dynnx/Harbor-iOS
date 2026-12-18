import Foundation
import Observation
import UIKit

/// Manga on the paired screens: follows and reading places kept the same on all of them, chapters sent there to be read, and
/// extensions of every kind installed from the links they were added from here. The TV side is HarborTV/Services/Remote/RemoteManga.swift.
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
    /// What the TV said it has, and which TV that was.
    private var listed: (tv: String, ids: Set<String>)?
    private var tvExtensions: Set<String>? { listed.flatMap { $0.tv == target?.id ? $0.ids : nil } }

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
    private static func shared(_ id: String) -> String? { 
        id.hasPrefix(MangaDexClient.serverId + "~") || id.hasPrefix(MangaExtensionStore.prefix) || id.hasPrefix(ForeignAddons.mangaPrefix) ? id : nil
    }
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
        if isSelected, let tv = target?.id { listed = library.extensions.map { (tv, Set($0)) } }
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

    /// An extension on this phone, the way the TV is told about it.
    struct Outgoing {
        /// What the TV lists it as once it has it.
        var listedAs: String
        var id: String
        var name: String
        var url: String
        /// Nothing for Seanime's manga extensions: their address says it all.
        var format: String?
        var hasSettings: Bool
    }

    /// Installed here from a link, and not on the TV as far as its last answer says. With the lists off nobody asked it yet.
    var missingExtensions: [Outgoing] {
        guard target != nil, let has = tvExtensions ?? (isOn ? nil : []) else { return [] }
        let manga = MangaExtensionStore.shared, others = ForeignAddons.shared, sites = VideoSites.shared
        var all: [Outgoing] = manga.isBlocked ? [] : manga.installed.compactMap { e in
            guard e.isEnabled, let url = e.manifest.manifestURI, url.hasPrefix("https://"), !MangaStore.shared.shuffledServers.contains(e.serverId) else { return nil }
            return Outgoing(listedAs: e.id, id: e.id, name: e.manifest.name, url: url, hasSettings: !e.values.isEmpty || e.manifest.userConfig?.requiresConfig == true)
        }
        all += others.installed.compactMap { a in
            guard a.isOn, !others.isBlocked(a.kind), let url = a.home else { return nil }
            return Outgoing(listedAs: a.id, id: a.entry.id, name: a.entry.name, url: url, format: a.entry.format, hasSettings: !a.fields.isEmpty)
        }
        all += sites.usable.map { Outgoing(listedAs: $0.id, id: $0.id, name: $0.name, url: $0.address, format: "grayjay", hasSettings: !$0.settings.isEmpty) }
        return all.filter { !has.contains($0.listedAs) }
    }

    /// The TV downloads them itself, from where this phone did. Their settings stay here.
    func sendExtensions() async {
        struct Answer: Codable {
            struct Failed: Codable { var url: String?; var id: String?; var message: String }
            var added: [String]
            /// Missing on a TV that only knows Seanime's manga extensions and ignored the others.
            var waiting: [String]?
            var failed: [Failed]
            var extensions: [String]
        }
        let missing = missingExtensions
        guard let target, !missing.isEmpty, !isSendingExtensions else { return }
        isSendingExtensions = true
        extensionsNote = nil
        defer { isSendingExtensions = false }
        var added: [String] = [], waiting: [String] = [], failed: [Answer.Failed] = [], tooNew: [Outgoing] = [], taken: [Outgoing] = [], problem: String?
        // It takes twelve of each kind at a time.
        let manga = missing.filter { $0.format == nil }, others = missing.filter { $0.format != nil }
        for start in stride(from: 0, to: max(manga.count, others.count), by: 12) {
            let urls = Array(manga.dropFirst(start).prefix(12)), addons = tooNew.isEmpty ? Array(others.dropFirst(start).prefix(12)) : []
            tooNew += tooNew.isEmpty ? [] : Array(others.dropFirst(start).prefix(12))
            if urls.isEmpty, addons.isEmpty { continue }
            do {
                var body: [String: Any] = ["urls": urls.map(\.url)]
                if !addons.isEmpty { body["addons"] = addons.map { ["url": $0.url, "format": $0.format ?? "", "id": $0.id, "name": String($0.name.prefix(120))] } }
                let answer = try JSONDecoder().decode(Answer.self, from: try await TVRemoteAPI(target).manga("extensions", body: body, timeout: 180))
                listed = (target.id, Set(answer.extensions))
                added += answer.added
                waiting += answer.waiting ?? []
                failed += answer.failed
                if answer.waiting == nil { tooNew += addons }
                taken += (urls + (answer.waiting == nil ? [] : addons)).filter { one in
                    !answer.failed.contains { $0.id.map { id in one.format != nil && id == one.id } ?? (one.format == nil && $0.url == one.url) }
                }
            } catch TVRemoteError.refused where urls.isEmpty && added.isEmpty && waiting.isEmpty && failed.isEmpty {
                // With no manga extension in it, an older TV finds the message empty.
                tooNew += addons
            } catch {
                problem = error is DecodingError || error as? TVRemoteError == .server(404) ? "Update Harbor on the TV to send extensions to it." : error.localizedDescription
                break
            }
        }
        let setUp = taken.filter { one in
            one.hasSettings || one.format == "grayjay" && VideoSites.shared.site(one.id).map { !VideoSites.shared.fields($0).isEmpty } == true
        }.map(\.name)
        extensionsNote = [added.isEmpty ? nil : "Added \(added.formatted()).",
                          waiting.isEmpty ? nil : "Say yes on the TV to add \(waiting.formatted()).",
                          tooNew.isEmpty ? nil : "Update Harbor on the TV to add \(tooNew.map(\.name).formatted()).",
                          failed.first.map { "\(failed.count) couldn't be added: \($0.message)" },
                          setUp.isEmpty ? nil : "Settings aren't sent, so set up \(setUp.formatted()) on the TV.",
                          problem].compactMap { $0 }.joined(separator: " ")
        if failed.isEmpty, tooNew.isEmpty, problem == nil { Haptics.success() } else { Haptics.warn() }
    }
}
