import BackgroundTasks
import Foundation
import Observation

/// Watches the manga being read or favourited for chapters that came out since.
@MainActor
@Observable
final class MangaUpdates {
    private(set) static var shared = MangaUpdates()
    static func useActiveProfile() { shared = MangaUpdates() }
    @ObservationIgnored private let space = ProfileSpace.current
    /// Also listed under BGTaskSchedulerPermittedIdentifiers.
    nonisolated static let taskId = "io.github.dynnx.harbor.manga-refresh"

    struct Update: Codable, Identifiable, Hashable {
        var manga: MangaSummary
        /// The newest chapter there was before.
        var base: Double
        var chapters: [MangaChapter]
        var foundAt: Date
        var id: String { manga.id }
    }

    private struct Saved: Codable { var known: [String: Double] = [:]; var updates: [Update] = []; var checkedAt: Date? }
    private var saved: Saved
    private(set) var isChecking = false
    private static let file = "manga-updates.json"
    private static let every: TimeInterval = 3 * 3600

    private init() { saved = Storage.load(Saved.self, from: ProfileSpace.current.file(Self.file)) ?? Saved() }

    var checkedAt: Date? { saved.checkedAt }

    /// Titles with new chapters still to read, newest find first.
    var unread: [Update] {
        guard !saved.updates.isEmpty else { return [] }
        let ids = Set(followed.map(\.id)), store = MangaStore.shared
        return saved.updates.compactMap { u in
            guard ids.contains(u.id) else { return nil }
            var u = u
            u.chapters = u.chapters.filter { !store.isRead(u.id, $0) }
            return u.chapters.isEmpty ? nil : u
        }
        .sorted { $0.foundAt > $1.foundAt }
    }

    /// One source per series: where it was last read, else where it was favourited.
    private var followed: [MangaSummary] {
        let store = MangaStore.shared, tracking = MangaTracking.shared
        let recent = Date().addingTimeInterval(-150 * 86_400).timeIntervalSince1970 * 1000
        var seen = Set<String>()
        return (store.progress.filter { $0.updatedAt > recent }.map(\.summary) + store.favorites.map(\.summary))
            .filter { store.server($0.serverId) != nil && seen.insert(tracking.series($0.id)).inserted }
    }

    func dismiss(_ u: Update) {
        saved.updates.removeAll { $0.id == u.id }
        save()
    }

    func checkIfStale() async {
        if let at = saved.checkedAt, Date().timeIntervalSince(at) < Self.every { return }
        await check()
    }

    /// Asks each title's source for its chapters. A title seen for the first time only sets the mark to measure from.
    func check() async {
        guard !isChecking, !ParentalStore.shared.hidesAnime else { return }
        let titles = Array(followed.prefix(60))
        guard !titles.isEmpty else { return }
        isChecking = true
        defer { isChecking = false }
        var answered = 0
        var news: [Update] = []
        for start in stride(from: 0, to: titles.count, by: 4) {
            guard !Task.isCancelled else { break }
            await withTaskGroup(of: (MangaSummary, [MangaChapter])?.self) { group in
                for m in titles[start..<min(start + 4, titles.count)] {
                    group.addTask { @MainActor in (try? await MangaStore.shared.chapters(for: m, refresh: true)).map { (m, $0) } }
                }
                for await answer in group {
                    guard let (manga, chapters) = answer, !chapters.isEmpty else { continue }
                    answered += 1
                    if let u = took(manga, chapters) { news.append(u) }
                }
            }
        }
        guard answered > 0 else { return }   // offline: try again soon
        saved.checkedAt = Date()
        save()
        if !news.isEmpty { NotificationsStore.shared.announce(news) }
    }

    /// Notes what a source has now. Returns the chapters nobody was told about yet.
    private func took(_ manga: MangaSummary, _ chapters: [MangaChapter]) -> Update? {
        func number(_ c: MangaChapter) -> Double? { c.chapter.flatMap(Double.init) }
        guard let latest = chapters.compactMap(number).max() else { return nil }
        guard let before = saved.known[manga.id] else { saved.known[manga.id] = latest; return nil }
        guard latest > before else { return nil }
        saved.known[manga.id] = latest
        let old = saved.updates.firstIndex { $0.id == manga.id }
        let base = old.map { saved.updates[$0].base } ?? before
        // Several groups can release the same chapter.
        var seen = Set<Double>()
        let fresh = chapters.filter { c in number(c).map { $0 > base && seen.insert($0).inserted } ?? false }
        if let old { saved.updates.remove(at: old) }
        saved.updates.insert(Update(manga: manga, base: base, chapters: fresh, foundAt: Date()), at: 0)
        saved.updates = Array(saved.updates.prefix(100))
        let untold = fresh.filter { (number($0) ?? 0) > before && !MangaStore.shared.isRead(manga.id, $0) }
        guard !untold.isEmpty else { return nil }
        // Saved ahead only for who is caught up: chapters far past the one being read are no use yet.
        if let here = MangaStore.shared.progressEntry(manga.id)?.chapterNumber.flatMap(Double.init),
           !chapters.contains(where: { c in number(c).map { $0 > here && $0 <= before } ?? false }) {
            MangaDownloads.shared.keepAhead(untold, of: manga)
        }
        return Update(manga: manga, base: before, chapters: untold, foundAt: Date())
    }

    private func save() { Storage.save(saved, to: space.file(Self.file)) }

    // MARK: Background

    /// iOS picks the moment; a few hours is the soonest it may be.
    func scheduleBackground() {
        guard NotificationsStore.shared.mangaEnabled, !followed.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskId)
        request.earliestBeginDate = Date().addingTimeInterval(Self.every)
        try? BGTaskScheduler.shared.submit(request)
    }

    #if DEBUG
    /// `-debugMangaNews 2`: pretends the last two chapters of every title came out since the previous check.
    func debugForget(_ n: Int) {
        for m in followed {
            guard let list = MangaStore.shared.cachedChapters(m.id) else { saved.known[m.id] = 0.5; continue }
            let numbers = Set(list.compactMap { $0.chapter.flatMap(Double.init) }).sorted()
            if numbers.count > n { saved.known[m.id] = numbers[numbers.count - n - 1] }
        }
        saved.updates = []
        saved.checkedAt = nil
    }
    #endif
}
