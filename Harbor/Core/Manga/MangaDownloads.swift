import Foundation
import Observation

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

    @ObservationIgnored private var queue: [(manga: MangaSummary, chapter: MangaChapter)] = []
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

    private init() { saved = Storage.load([String: Saved].self, from: Self.index) ?? [:] }

    private static func folder(_ chapterId: String) -> URL {
        root.appendingPathComponent(chapterId.replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "_", options: .regularExpression), isDirectory: true)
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
            queue.append((manga, c))
        }
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !self.queue.isEmpty {
                let job = self.queue.removeFirst()
                guard self.active[job.chapter.id] != nil else { continue }   // cancelled while waiting
                await self.run(job.manga, job.chapter)
            }
            self?.worker = nil
        }
    }

    func cancel(_ chapterId: String) {
        active[chapterId] = nil
        queue.removeAll { $0.chapter.id == chapterId }
    }

    func remove(_ chapterId: String) {
        saved[chapterId] = nil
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
        for (i, url) in urls.enumerated() {
            guard active[id] != nil else { try? FileManager.default.removeItem(at: dir); return }
            var data = await MangaImageLoader.shared.file(url)
            if data == nil {
                try? await Task.sleep(for: .seconds(1))
                data = await MangaImageLoader.shared.file(url)
            }
            let name = String(format: "%04d", i) + "." + (url.pathExtension.nilIfEmpty ?? "img")
            guard let data, (try? data.write(to: dir.appendingPathComponent(name), options: .atomic)) != nil else { fail(id, dir); return }
            files.append(name)
            bytes += Int64(data.count)
            if active[id] != nil { active[id] = Double(i + 1) / Double(urls.count) }
        }
        guard active[id] != nil else { try? FileManager.default.removeItem(at: dir); return }
        active[id] = nil
        var kept = chapter
        kept.pages = files.count
        saved[id] = Saved(chapter: kept, manga: manga, files: files, bytes: bytes, savedAt: Date())
        Storage.save(saved, to: Self.index)
    }

    private func fail(_ id: String, _ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
        if active[id] != nil { failed.insert(id) }
        active[id] = nil
    }
}
