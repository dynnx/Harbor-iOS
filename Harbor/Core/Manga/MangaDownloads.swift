import Foundation
import Observation
import UIKit

/// Chapters saved on the device. Pages are plain image files in Application Support/Harbor/Manga/<chapter>,
/// left out of backups; the reader opens them from there without touching the network.
@MainActor
@Observable
final class MangaDownloads {
    static let shared = MangaDownloads()

    struct Saved: Codable, Hashable, Identifiable {
        var chapter: MangaChapter
        var manga: MangaSummary
        var files: [String]
        var bytes: Int64
        var savedAt: Date
        var id: String { chapter.id }
    }

    private(set) var saved: [String: Saved] = [:]
    /// Chapter id → share of its pages fetched so far.
    private(set) var active: [String: Double] = [:]
    private(set) var failed: Set<String> = []

    private struct Job: Codable { var manga: MangaSummary; var chapter: MangaChapter }
    /// Still to fetch, kept on disk so a download survives the app being closed.
    @ObservationIgnored private var queue: [Job] = [] { didSet { saveQueue() } }
    @ObservationIgnored private var running: Job?
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    private static let queueFile = "manga-download-queue.json"
    /// Read chapters to delete once the reader is closed; their pages may still be on screen.
    private static let spentKey = "manga.spentDownloads"
    @ObservationIgnored private var worker: Task<Void, Never>?
    private static let index = "manga-downloads.json"
    private static let root: URL = {
        var u = Storage.url("Manga")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return u
    }()

    private init() {
        saved = Storage.load([String: Saved].self, from: Self.index) ?? [:]
        let left = (Storage.load([Job].self, from: Self.queueFile) ?? []).filter { saved[$0.chapter.id] == nil }
        for job in left { active[job.chapter.id] = 0 }
        queue = left
    }

    private func saveQueue() { Storage.save((running.map { [$0] } ?? []) + queue, to: Self.queueFile) }

    /// Goes on with what was left when the app was last closed, and clears out what was read.
    func resume() {
        sweep()
        saveMissingCovers()
        work()
    }

    /// The connection is back.
    func reconnected() {
        saveMissingCovers()
        work()
    }

    private static func folder(_ chapterId: String) -> URL {
        var name = chapterId.replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "_", options: .regularExpression)
        // Ids from an OPDS feed hold a whole address, longer than a folder's name may be.
        if name.utf8.count > 200 { name = name.prefix(60) + "_" + ZipArchive.stableName(chapterId) }
        return root.appendingPathComponent(name, isDirectory: true)
    }

    func isSaved(_ chapterId: String) -> Bool { saved[chapterId] != nil }
    func isBusy(_ chapterId: String) -> Bool { active[chapterId] != nil }
    var totalBytes: Int64 { saved.values.reduce(0) { $0 + $1.bytes } }

    /// The saved pages, or nil when the chapter isn't (fully) on the device.
    func pages(_ chapterId: String) -> [URL]? {
        guard let s = saved[chapterId], !s.files.isEmpty else { return nil }
        let dir = Self.folder(chapterId)
        let urls = s.files.map { dir.appendingPathComponent($0) }
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return urls
    }

    /// Saved chapters of a title, in reading order.
    func chapters(of mangaId: String) -> [MangaChapter] {
        saved.values.filter { $0.manga.id == mangaId }.map(\.chapter)
            .sorted { ($0.chapter.flatMap(Double.init) ?? -1) < ($1.chapter.flatMap(Double.init) ?? -1) }
    }

    private static func coverFile(_ mangaId: String) -> URL { folder("cover-" + mangaId) }

    /// The cover kept with the chapters, else its address.
    func cover(of manga: MangaSummary) -> String? {
        let file = Self.coverFile(manga.id)
        return FileManager.default.fileExists(atPath: file.path) ? file.absoluteString : manga.cover
    }

    private func saveCover(of manga: MangaSummary) async {
        let file = Self.coverFile(manga.id)
        guard !FileManager.default.fileExists(atPath: file.path), let url = manga.cover.flatMap(URL.init(string:)),
              let data = await MangaImageLoader.shared.file(url) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// For chapters saved before covers were.
    private func saveMissingCovers() {
        guard !OfflineMode.shared.isOn else { return }
        let all = titles.map(\.manga)
        Task { for m in all { await saveCover(of: m) } }
    }

    /// Titles with something saved, most recently saved first.
    var titles: [(manga: MangaSummary, chapters: [Saved])] {
        Dictionary(grouping: saved.values, by: \.manga.id).values
            .map { list in (list[0].manga, list.sorted { $0.savedAt > $1.savedAt }) }
            .sorted { $0.1[0].savedAt > $1.1[0].savedAt }
    }

    func download(_ chapters: [MangaChapter], of manga: MangaSummary) {
        for c in chapters where !isSaved(c.id) && !isBusy(c.id) && c.externalURL == nil {
            failed.remove(c.id)
            active[c.id] = 0
            queue.append(Job(manga: manga, chapter: c))
        }
        work()
    }

    private func work() {
        // Without a connection every chapter would fail; `resume` is called again once there is one.
        guard worker == nil, !queue.isEmpty, OfflineMode.shared.allowsFetching else { return }
        // A little longer after the app is left, for the chapter under way.
        if background == .invalid {
            background = UIApplication.shared.beginBackgroundTask(withName: "Manga download") { [weak self] in self?.endBackground() }
        }
        worker = Task { [weak self] in
            while let self, !self.queue.isEmpty, OfflineMode.shared.allowsFetching {
                // Marked first: taking it off the queue saves the queue, and it has to stay in there until it is done.
                let job = self.queue[0]
                self.running = job
                self.queue.removeFirst()
                guard self.active[job.chapter.id] != nil else { self.running = nil; self.saveQueue(); continue }   // cancelled while waiting
                await self.run(job.manga, job.chapter)
                self.running = nil
                self.saveQueue()
            }
            self?.worker = nil
            self?.endBackground()
        }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    var waiting: Int { active.count }
    func cancelAll() {
        active = [:]
        queue = []
    }

    // MARK: Looking after itself

    /// A chapter was read: the ones after it are fetched and it makes room, when those are switched on.
    func finished(_ chapter: MangaChapter, of manga: MangaSummary) {
        let prefs = MangaStore.shared.prefs
        if prefs.deleteRead, isSaved(chapter.id) {
            UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: Self.spentKey) ?? []) + [chapter.id], forKey: Self.spentKey)
        }
        guard let all = MangaStore.shared.cachedChapters(manga.id), let i = all.firstIndex(where: { $0.id == chapter.id }) else { return }
        let ahead = all[(i + 1)...].filter { !MangaStore.shared.isRead(manga.id, $0) }
        keepAhead(Array(ahead), of: manga)
    }

    /// Downloads nobody asked for one by one, so only where data is free.
    func keepAhead(_ chapters: [MangaChapter], of manga: MangaSummary) {
        let n = MangaStore.shared.prefs.keepSaved
        guard n > 0, !(DownloadStore.shared.wifiOnly && DownloadStore.shared.onExpensiveNetwork) else { return }
        download(Array(chapters.filter { $0.externalURL == nil }.prefix(n)), of: manga)
    }

    func sweep() {
        let spent = UserDefaults.standard.stringArray(forKey: Self.spentKey) ?? []
        guard !spent.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: Self.spentKey)
        spent.filter(isSaved).forEach(remove)
    }

    func cancel(_ chapterId: String) {
        active[chapterId] = nil
        queue.removeAll { $0.chapter.id == chapterId }
    }

    func remove(_ chapterId: String) {
        let manga = saved.removeValue(forKey: chapterId)?.manga.id
        if let manga, !saved.values.contains(where: { $0.manga.id == manga }) { try? FileManager.default.removeItem(at: Self.coverFile(manga)) }
        try? FileManager.default.removeItem(at: Self.folder(chapterId))
        Storage.save(saved, to: Self.index)
    }

    func removeAll(of mangaId: String) {
        for s in saved.values where s.manga.id == mangaId { remove(s.id) }
    }

    private func run(_ manga: MangaSummary, _ chapter: MangaChapter) async {
        let id = chapter.id, dir = Self.folder(id)
        guard let client = MangaStore.shared.client(owning: manga),
              let urls = try? await client.pageUrls(id).compactMap(URL.init(string:)), !urls.isEmpty else { fail(id, dir); return }
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var files: [String] = [], bytes: Int64 = 0
        // Four pages at a time: quicker, and still gentle on the source.
        for start in stride(from: 0, to: urls.count, by: 4) {
            guard active[id] != nil else { try? FileManager.default.removeItem(at: dir); return }
            let batch = Array(urls[start..<min(start + 4, urls.count)].enumerated())
            let got = await withTaskGroup(of: (Int, String, Int)?.self) { group in
                for (n, url) in batch { group.addTask { await Self.fetch(url, number: start + n, into: dir) } }
                var out: [(Int, String, Int)] = []
                for await page in group { if let page { out.append(page) } }
                return out.sorted { $0.0 < $1.0 }
            }
            guard got.count == batch.count else { fail(id, dir); return }
            files += got.map(\.1)
            bytes += Int64(got.reduce(0) { $0 + $1.2 })
            if active[id] != nil { active[id] = Double(files.count) / Double(urls.count) }
        }
        guard active[id] != nil else { try? FileManager.default.removeItem(at: dir); return }
        active[id] = nil
        var kept = chapter
        kept.pages = files.count
        saved[id] = Saved(chapter: kept, manga: manga, files: files, bytes: bytes, savedAt: Date())
        Storage.save(saved, to: Self.index)
        await saveCover(of: manga)
    }

    nonisolated private static func fetch(_ url: URL, number: Int, into dir: URL) async -> (Int, String, Int)? {
        for wait in [0.0, 1, 4] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard let data = await MangaImageLoader.shared.file(url) else { continue }
            let name = String(format: "%04d", number) + "." + (url.pathExtension.nilIfEmpty ?? "img")
            return (try? data.write(to: dir.appendingPathComponent(name), options: .atomic)) == nil ? nil : (number, name, data.count)
        }
        return nil
    }

    private func fail(_ id: String, _ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
        // The connection went, not the chapter: it waits in line for the next one.
        if !OfflineMode.shared.canFetch, active[id] != nil, let job = running {
            active[id] = 0
            queue.insert(job, at: 0)
            return
        }
        if active[id] != nil { failed.insert(id) }
        active[id] = nil
    }
}
