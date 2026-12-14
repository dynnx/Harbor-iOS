import Foundation
import Network
import Observation
import UIKit

// Offline downloads: direct HTTP(S) video files fetched by a background URLSession, so they keep
// going while Harbor is suspended and are picked back up after a relaunch.

struct DownloadItem: Codable, Identifiable, Hashable {
    enum State: String, Codable { case downloading, paused, completed, failed }

    var id: String
    var media: MediaRef
    var year: String?
    /// "4K · DV · HEVC", from the stream that was picked.
    var quality: String?
    var sourceURL: String
    var headers: [String: String] = [:]
    /// File name inside the downloads folder; empty until the file has landed.
    var fileName: String = ""
    var bytesTotal: Int64 = 0
    var bytesReceived: Int64 = 0
    var state: State = .downloading
    var error: String?
    var addedAt = Date()
    var completedAt: Date?
    var subtitles: [SubtitleTrack] = []
    /// Subtitle address → its file in the downloads folder.
    var subtitleFiles: [String: String]?
    /// The poster's file in the downloads folder.
    var posterFile: String?

    var fraction: Double {
        if state == .completed { return 1 }
        guard bytesTotal > 0 else { return 0 }
        return min(max(Double(bytesReceived) / Double(bytesTotal), 0), 1)
    }

    /// "S1 · E3 — Pilot" for episodes, the title for everything else.
    var displayTitle: String {
        guard let s = media.season, let e = media.episode else { return media.name }
        return ["S\(s) · E\(e)", media.episodeTitle].compactMap { $0 }.joined(separator: " — ")
    }
}

/// One show (or the loose movies) in the downloads list.
struct DownloadGroup: Identifiable {
    var id: String
    var title: String
    var items: [DownloadItem]
}

enum DownloadError: LocalizedError {
    case notDownloadable
    case streamingOnly
    case alreadyThere
    case noSpace(needed: Int64, free: Int64)
    case fileMissing

    var errorDescription: String? {
        switch self {
        case .notDownloadable: "This stream can't be saved for offline. Only direct video files can be downloaded."
        case .streamingOnly: "This stream is a live playlist rather than a single file, so it can't be saved for offline."
        case .alreadyThere: "This is already in your downloads."
        case .noSpace(let needed, let free):
            "Not enough free space. This needs about \(needed.byteString) and \(free.byteString) is available."
        case .fileMissing: "The downloaded file is missing. Delete it and download it again."
        }
    }
}

@MainActor
@Observable
final class DownloadStore {
    static let shared = DownloadStore()

    nonisolated static let sessionIdentifier = "io.github.dynnx.harbor.downloads"
    private static let manifestName = "downloads.json"
    private static let wifiOnlyKey = "downloads.wifiOnly"
    /// Space always left free on the device.
    private static let reserve: Int64 = 500 << 20

    nonisolated static let directory: URL = {
        var dir = Storage.directory.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    private(set) var items: [DownloadItem] = []
    /// True while the device is on cellular or a personal hotspot.
    private(set) var onExpensiveNetwork = false

    /// New downloads only use Wi-Fi when this is on.
    var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: Self.wifiOnlyKey) }
    }

    /// Handed over by the app delegate when iOS relaunches Harbor for finished background transfers.
    @ObservationIgnored var backgroundCompletion: (() -> Void)?

    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var savingExtras: Set<String> = []

    /// Episodes of a season waiting for a stream to be found, by video id.
    private(set) var preparing: Set<String> = []
    @ObservationIgnored private var plan: [Planned] = []
    @ObservationIgnored private var isPlanning = false
    /// What went wrong while finding streams for a season.
    var planProblem: String?

    private init() {
        wifiOnly = UserDefaults.standard.object(forKey: Self.wifiOnlyKey) as? Bool ?? true
        items = Storage.load([DownloadItem].self, from: Self.manifestName) ?? []
        plan = Storage.load([Planned].self, from: Self.planName) ?? []
        preparing = Set(plan.map(\.video.id))

        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.allowsCellularAccess = true          // narrowed per request by the Wi-Fi-only setting
        config.timeoutIntervalForResource = 7 * 24 * 3600
        config.httpMaximumConnectionsPerHost = 3
        session = URLSession(configuration: config, delegate: DownloadSessionDelegate(), delegateQueue: nil)

        session.getAllTasks { [weak self] found in
            Task { @MainActor in self?.adopt(found) }
        }

        monitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive
            Task { @MainActor in self?.onExpensiveNetwork = expensive }
        }
        monitor.start(queue: DispatchQueue(label: "harbor.downloads.path"))
    }

    // MARK: Reading

    var groups: [DownloadGroup] {
        var movies: [DownloadItem] = []
        var shows: [String: DownloadGroup] = [:]
        var order: [String] = []
        for item in items.sorted(by: { $0.addedAt > $1.addedAt }) {
            guard item.media.isEpisode else { movies.append(item); continue }
            if shows[item.media.metaId] == nil {
                shows[item.media.metaId] = DownloadGroup(id: item.media.metaId, title: item.media.name, items: [])
                order.append(item.media.metaId)
            }
            shows[item.media.metaId]?.items.append(item)
        }
        var out: [DownloadGroup] = []
        if !movies.isEmpty { out.append(DownloadGroup(id: "movies", title: "Movies", items: movies)) }
        for id in order {
            guard var g = shows[id] else { continue }
            g.items.sort { ($0.media.season ?? 0, $0.media.episode ?? 0) < ($1.media.season ?? 0, $1.media.episode ?? 0) }
            out.append(g)
        }
        return out
    }

    var activeCount: Int { items.filter { $0.state == .downloading }.count }
    var waitingForWiFi: Bool { wifiOnly && onExpensiveNetwork && activeCount > 0 }

    /// Bytes on disk across finished and partial downloads.
    var bytesUsed: Int64 { items.reduce(0) { $0 + ($1.state == .completed ? max($1.bytesTotal, $1.bytesReceived) : 0) } }

    var freeSpace: Int64 {
        let values = try? Self.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    func item(metaId: String, videoId: String) -> DownloadItem? {
        items.first { $0.media.metaId == metaId && $0.media.videoId == videoId }
    }

    func fileURL(for item: DownloadItem) -> URL? {
        guard item.state == .completed, !item.fileName.isEmpty else { return nil }
        let url = Self.directory.appendingPathComponent(item.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func item(for route: StreamRoute) -> DownloadItem? {
        item(metaId: route.meta.id, videoId: PlaybackBuilder.mediaRef(meta: route.meta, video: route.video).videoId)
    }

    /// The finished download of a title, when its file is really there.
    func saved(for route: StreamRoute) -> DownloadItem? {
        item(for: route).flatMap { fileURL(for: $0) == nil ? nil : $0 }
    }

    /// The poster kept with the file, else its address.
    func poster(for item: DownloadItem) -> URL? {
        if let file = item.posterFile {
            let url = Self.directory.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return item.media.poster.flatMap(URL.init(string:))
    }

    // MARK: Eligibility

    /// Direct files only: no HLS/DASH playlists, no YouTube, and torrents only through a debrid link.
    static func isEligible(_ stream: AddonStream) -> Bool {
        if stream.ytId != nil { return false }
        if let s = stream.url {
            guard let url = URL(string: s), isDirectFile(url) else { return false }
            return true
        }
        if stream.infoHash != nil { return DebridStore.shared.hasLinked }
        return false
    }

    nonisolated static func isDirectFile(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !["m3u8", "m3u", "mpd", "ism"].contains(url.pathExtension.lowercased())
    }

    nonisolated private static let videoExtensions: Set<String> = ["mp4", "mkv", "m4v", "mov", "avi", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg"]

    nonisolated static func videoExtension(_ name: String?) -> String? {
        guard let ext = name.map({ ($0 as NSString).pathExtension.lowercased() }), videoExtensions.contains(ext) else { return nil }
        return ext
    }

    // MARK: Starting

    /// Resolves the stream (debrid included) and starts downloading it.
    @discardableResult
    func enqueue(meta: MetaItem, video: Video?, stream: AddonStream, quality: String? = nil,
                 sizeHint: Int64? = nil, subtitles: [SubtitleTrack] = []) async throws -> DownloadItem {
        guard Self.isEligible(stream) else { throw DownloadError.notDownloadable }
        let media = PlaybackBuilder.mediaRef(meta: meta, video: video)
        if let existing = item(metaId: media.metaId, videoId: media.videoId) {
            guard existing.state == .failed else { throw DownloadError.alreadyThere }
            delete(existing.id)
        }
        let resolved = try await PlaybackBuilder.resolve(stream, video: video)
        guard Self.isDirectFile(resolved.url) else { throw DownloadError.streamingOnly }
        if let need = sizeHint ?? stream.behaviorHints?.videoSize, need > 0 {
            let free = freeSpace
            if free > 0, need > free - Self.reserve { throw DownloadError.noSpace(needed: need, free: free) }
        }
        // A second tap while the first was still resolving.
        if item(metaId: media.metaId, videoId: media.videoId) != nil { throw DownloadError.alreadyThere }

        var subs = stream.subtitles ?? []
        let known = Set(subs.map(\.url))
        subs += subtitles.filter { !known.contains($0.url) }

        var item = DownloadItem(id: UUID().uuidString, media: media, year: meta.year, quality: quality,
                                sourceURL: resolved.url.absoluteString, headers: resolved.headers)
        item.bytesTotal = sizeHint ?? stream.behaviorHints?.videoSize ?? 0
        item.subtitles = Array(subs.prefix(60))
        item.fileName = "\(item.id).\(Self.videoExtension(stream.behaviorHints?.filename) ?? Self.videoExtension(resolved.url.lastPathComponent) ?? "mkv")"
        items.append(item)
        start(item, resumeData: nil)
        save()
        Task { await saveExtras(item.id) }
        return item
    }

    // MARK: Whole seasons

    /// An episode still without a stream, kept on disk so a season goes on after Harbor was closed.
    private struct Planned: Codable {
        var meta: MetaItem
        var video: Video
        var resolution: Int
    }
    private static let planName = "download-plan.json"

    /// Finds a stream near the wanted quality for each episode, one after another, and downloads it.
    func enqueue(_ videos: [Video], of meta: MetaItem, resolution: Resolution) {
        let wanted = videos.filter { v in
            !preparing.contains(v.id) && item(metaId: meta.id, videoId: v.id).map { $0.state == .failed } ?? true
        }
        guard !wanted.isEmpty else { return }
        planProblem = nil
        plan += wanted.map { Planned(meta: meta, video: $0, resolution: resolution.rawValue) }
        savePlan()
        workThroughPlan()
    }

    func stopPreparing() {
        plan = []
        savePlan()
    }

    private func savePlan() {
        preparing = Set(plan.map(\.video.id))
        if plan.isEmpty { Storage.remove(Self.planName) } else { Storage.save(plan, to: Self.planName) }
    }

    /// Goes on where it stopped; called again whenever there is a connection.
    func workThroughPlan() {
        guard !isPlanning, !plan.isEmpty else { return }
        isPlanning = true
        // A little longer after the app is left, to get through the season.
        var time = UIBackgroundTaskIdentifier.invalid
        func release() {
            if time != .invalid { UIApplication.shared.endBackgroundTask(time) }
            time = .invalid
        }
        time = UIApplication.shared.beginBackgroundTask(withName: "Finding streams") { release() }
        Task {
            var missed: [String] = []
            defer {
                isPlanning = false
                release()
                if !missed.isEmpty { planProblem = "Nothing to download was found for " + missed.joined(separator: ", ") + "." }
            }
            while let next = plan.first, OfflineMode.shared.allowsFetching {
                let ranked = await PlaybackBuilder.loadRanked(meta: next.meta, video: next.video)
                // The connection went while asking, so an empty answer says nothing.
                guard OfflineMode.shared.allowsFetching else { return }
                // Cancelled while the addons were answering.
                guard plan.first?.video.id == next.video.id else { continue }
                let name = next.video.episodeTag ?? next.video.displayTitle
                let near = Resolution(rawValue: next.resolution) ?? .p1080
                if let pick = DownloadChoice.pick(from: ranked.all, near: near, minutes: DownloadChoice.minutes(next.meta, next.video)) {
                    do {
                        try await enqueue(meta: next.meta, video: next.video, stream: pick.stream, quality: pick.headline, sizeHint: pick.parsed.size)
                    } catch DownloadError.noSpace(let needed, let free) {
                        planProblem = DownloadError.noSpace(needed: needed, free: free).localizedDescription
                        stopPreparing()
                        return
                    } catch DownloadError.alreadyThere {
                    } catch { missed.append(name) }
                } else { missed.append(name) }
                plan.removeAll { $0.video.id == next.video.id }
                savePlan()
            }
        }
    }

    // MARK: What goes with a file

    /// Keeps the poster and the likeliest subtitles next to the video, since neither is reachable offline.
    private func saveExtras(_ id: String) async {
        guard savingExtras.insert(id).inserted else { return }
        defer { savingExtras.remove(id) }
        guard let item = items.first(where: { $0.id == id }) else { return }
        if item.posterFile == nil, let url = item.media.poster.flatMap(URL.init(string:)), let data = await Self.fetch(url) {
            let name = "\(id)-poster"
            if index(id) != nil, (try? data.write(to: Self.directory.appendingPathComponent(name), options: .atomic)) != nil, let i = index(id) {
                items[i].posterFile = name
            }
        }
        guard item.subtitleFiles == nil else { save(); return }
        var tracks = item.subtitles
        if tracks.isEmpty {
            tracks = Array(await AddonStore.shared.subtitles(type: item.media.type, id: item.media.videoId).prefix(60))
            if let i = index(id) { items[i].subtitles = tracks }
        }
        var files: [String: String] = [:], reached = tracks.isEmpty
        for track in Self.worthKeeping(tracks) {
            guard index(id) != nil else { break }
            guard let url = URL(string: track.url), let data = await Self.fetch(url) else { continue }
            reached = true
            // Archives are for the addon's site, not for a player.
            guard data.count < 8 << 20, !data.starts(with: [0x50, 0x4B]), !data.starts(with: [0x1F, 0x8B]) else { continue }
            let head = String(decoding: data.prefix(400), as: UTF8.self)
            let ext = head.contains("WEBVTT") ? "vtt" : head.contains("[Script Info]") ? "ass" : "srt"
            let name = "\(id)-sub\(files.count).\(ext)"
            if (try? data.write(to: Self.directory.appendingPathComponent(name), options: .atomic)) != nil { files[track.url] = name }
        }
        if let i = index(id) {
            // None reached means no connection: another try comes with the next launch.
            if reached { items[i].subtitleFiles = files }
            save()
        } else {
            for name in files.values + ["\(id)-poster"] { try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(name)) }
        }
    }

    /// Downloads made without a connection to spare, or before Harbor kept these.
    func saveMissingExtras() async {
        guard !OfflineMode.shared.isOn else { return }
        for item in items where item.state != .failed && (item.subtitleFiles == nil || item.posterFile == nil && item.media.poster != nil) { await saveExtras(item.id) }
    }

    /// Three files for each language the user is likely to want.
    private static func worthKeeping(_ tracks: [SubtitleTrack]) -> [SubtitleTrack] {
        let s = AppSettings.shared
        var langs: [String] = []
        for code in [s.subtitleLanguage] + s.preferredLanguages + Locale.preferredLanguages + ["en"] where !code.isEmpty {
            let two = LanguageNames.twoLetter(String(code.prefix { $0 != "-" }))
            if !langs.contains(two) { langs.append(two) }
        }
        return langs.prefix(5).flatMap { lang in tracks.filter { LanguageNames.twoLetter($0.lang) == lang }.prefix(3) }
    }

    nonisolated private static func fetch(_ url: URL) async -> Data? {
        guard let (data, response) = try? await HTTP.session.data(from: url), !data.isEmpty,
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
        return data
    }

    private func start(_ item: DownloadItem, resumeData: Data?) {
        let task: URLSessionDownloadTask
        if let resumeData {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            guard let url = URL(string: item.sourceURL) else { fail(item.id, "This download's address is no longer valid."); return }
            var req = URLRequest(url: url)
            for (k, v) in item.headers { req.setValue(v, forHTTPHeaderField: k) }
            req.allowsCellularAccess = !wifiOnly
            req.allowsExpensiveNetworkAccess = !wifiOnly
            task = session.downloadTask(with: req)
        }
        // The delegate runs off the main actor; it reads the id and target extension from here.
        task.taskDescription = "\(item.id)|\((item.fileName as NSString).pathExtension)"
        tasks[item.id] = task
        task.resume()
    }

    // MARK: Controls

    func pause(_ id: String) {
        guard let i = index(id), items[i].state == .downloading else { return }
        items[i].state = .paused
        save()
        guard let task = tasks.removeValue(forKey: id) else { return }
        task.cancel { data in
            if let data { try? data.write(to: Self.resumeURL(id), options: .atomic) }
        }
    }

    /// Continues a paused download, or retries a failed one.
    func resume(_ id: String) {
        guard let i = index(id), items[i].state == .paused || items[i].state == .failed else { return }
        let resumeURL = Self.resumeURL(id)
        let data = try? Data(contentsOf: resumeURL)
        try? FileManager.default.removeItem(at: resumeURL)
        if data == nil { items[i].bytesReceived = 0 }
        items[i].state = .downloading
        items[i].error = nil
        start(items[i], resumeData: data)
        save()
    }

    func delete(_ id: String) {
        tasks.removeValue(forKey: id)?.cancel()
        guard let i = index(id) else { return }
        let item = items.remove(at: i)
        if !item.fileName.isEmpty {
            try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(item.fileName))
        }
        for file in Array((item.subtitleFiles ?? [:]).values) + [item.posterFile].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(file))
        }
        try? FileManager.default.removeItem(at: Self.resumeURL(id))
        save()
    }

    func deleteAll() {
        stopPreparing()
        for id in items.map(\.id) { delete(id) }
    }

    // MARK: Playback

    /// A request for the local file, with progress tracked like any other playback.
    func playbackRequest(for item: DownloadItem) throws -> PlaybackRequest {
        guard let url = fileURL(for: item) else { throw DownloadError.fileMissing }
        var req = PlaybackRequest(url: url, title: item.media.name)
        req.subtitle = item.media.isEpisode ? item.displayTitle : item.year
        req.artwork = (item.media.background ?? item.media.poster).flatMap(URL.init(string:))
        req.media = item.media
        if OfflineMode.shared.isOn { req.artwork = poster(for: item) }
        // Saved ones first; the rest only while they can be fetched.
        let files = item.subtitleFiles ?? [:]
        req.externalSubtitles = item.subtitles.compactMap { track in
            guard let name = files[track.url] else { return nil }
            var local = track
            local.url = Self.directory.appendingPathComponent(name).absoluteString
            return local
        }
        if !OfflineMode.shared.isOn { req.externalSubtitles += item.subtitles.filter { files[$0.url] == nil } }
        if AppSettings.shared.resumePlayback {
            req.resumeAt = LibraryStore.shared.resumePoint(metaId: item.media.metaId, videoId: item.media.videoId)?.position
        }
        if item.media.isEpisode {
            let id = item.id
            req.nextEpisode = { DownloadStore.shared.nextRequest(after: id) }
        }
        return req
    }

    /// The next downloaded episode of the same show, if there is one.
    func nextRequest(after id: String) -> PlaybackRequest? {
        guard let current = items.first(where: { $0.id == id }) else { return nil }
        let key: (DownloadItem) -> (Int, Int) = { ($0.media.season ?? 0, $0.media.episode ?? 0) }
        let next = items
            .filter { $0.media.metaId == current.media.metaId && $0.state == .completed && key($0) > key(current) }
            .min { key($0) < key($1) }
        return next.flatMap { try? playbackRequest(for: $0) }
    }

    // MARK: Session events (called by the delegate on the main actor)

    fileprivate func progress(_ id: String, written: Int64, expected: Int64) {
        guard let i = index(id), items[i].state == .downloading else { return }
        let firstSize = expected > 0 && items[i].bytesTotal != expected
        items[i].bytesReceived = written
        if expected > 0 { items[i].bytesTotal = expected }
        if firstSize {
            let free = freeSpace
            if free > 0, expected - written > free - Self.reserve {
                tasks.removeValue(forKey: id)?.cancel()
                fail(id, DownloadError.noSpace(needed: expected, free: free).localizedDescription)
                return
            }
        }
        if Date().timeIntervalSince(lastSave) > 5 { save() }
    }

    fileprivate func finished(_ id: String, fileName: String, size: Int64) {
        tasks[id] = nil
        guard let i = index(id) else {
            // Deleted while the last bytes were landing.
            try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(fileName))
            return
        }
        items[i].fileName = fileName
        items[i].bytesReceived = size
        items[i].bytesTotal = size
        items[i].state = .completed
        items[i].error = nil
        items[i].completedAt = Date()
        try? FileManager.default.removeItem(at: Self.resumeURL(id))
        save()
    }

    fileprivate func fail(_ id: String, _ message: String) {
        tasks[id] = nil
        guard let i = index(id), items[i].state != .completed else { return }
        items[i].state = .failed
        items[i].error = message
        save()
    }

    /// The transfer stopped with an error (not one of our own pauses or deletes).
    fileprivate func stopped(_ id: String, message: String, resumeData: Data?) {
        guard let i = index(id), items[i].state == .downloading else { return }
        if let resumeData { try? resumeData.write(to: Self.resumeURL(id), options: .atomic) }
        fail(id, message)
    }

    fileprivate func backgroundEventsFinished() {
        save()
        let done = backgroundCompletion
        backgroundCompletion = nil
        done?()
    }

    // MARK: Relaunch

    /// Re-attaches to transfers the system kept running while Harbor wasn't.
    private func adopt(_ found: [URLSessionTask]) {
        for case let task as URLSessionDownloadTask in found {
            guard let id = task.taskDescription?.split(separator: "|").first.map(String.init),
                  let i = index(id), items[i].state == .downloading, task.state == .running || task.state == .suspended else {
                if task.state == .running || task.state == .suspended { task.cancel() }
                continue
            }
            tasks[id] = task
            if task.state == .suspended { task.resume() }
        }
        // Anything still marked as downloading with no transfer behind it was lost (force-quit, reboot).
        // Give pending delegate callbacks a moment to land first.
        Task {
            try? await Task.sleep(for: .seconds(4))
            for item in items where item.state == .downloading && tasks[item.id] == nil {
                let resumable = FileManager.default.fileExists(atPath: Self.resumeURL(item.id).path)
                guard let i = index(item.id) else { continue }
                items[i].state = resumable ? .paused : .failed
                items[i].error = resumable ? nil : "The download was interrupted. Tap to try again."
            }
            save()
        }
    }

    // MARK: Helpers

    private func index(_ id: String) -> Int? { items.firstIndex { $0.id == id } }

    nonisolated private static func resumeURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).resume")
    }

    private func save() {
        lastSave = Date()
        Storage.save(items, to: Self.manifestName)
    }
}

// MARK: - Session delegate

/// Runs on the session's own queue. Moves finished files into place (which has to happen before
/// the callback returns) and forwards everything else to the store.
private final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate {
    private let lock = NSLock()
    private var lastProgress: [Int: Date] = [:]
    /// Tasks whose outcome was already reported from `didFinishDownloadingTo`.
    private var settled: Set<Int> = []

    private func parts(_ task: URLSessionTask) -> (id: String, ext: String)? {
        guard let p = task.taskDescription?.split(separator: "|", omittingEmptySubsequences: false), let id = p.first else { return nil }
        return (String(id), p.count > 1 ? String(p[1]) : "mkv")
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let (id, _) = parts(downloadTask) else { return }
        let now = Date()
        lock.lock()
        let last = lastProgress[downloadTask.taskIdentifier]
        let due = last == nil || now.timeIntervalSince(last!) >= 0.5
        if due { lastProgress[downloadTask.taskIdentifier] = now }
        lock.unlock()
        guard due else { return }
        Task { @MainActor in
            DownloadStore.shared.progress(id, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didResumeAtOffset fileOffset: Int64,
                    expectedTotalBytes: Int64) {
        guard let (id, _) = parts(downloadTask) else { return }
        Task { @MainActor in DownloadStore.shared.progress(id, written: fileOffset, expected: expectedTotalBytes) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (id, fallbackExt) = parts(downloadTask) else { return }
        lock.lock(); settled.insert(downloadTask.taskIdentifier); lock.unlock()

        let response = downloadTask.response as? HTTPURLResponse
        if let code = response?.statusCode, !(200..<300).contains(code) {
            let message = code == 401 || code == 403 || code == 404 || code == 410
                ? "The link expired or was refused (\(code)). Pick the stream again to download it."
                : HTTPError.status(code).localizedDescription
            Task { @MainActor in DownloadStore.shared.fail(id, message) }
            return
        }
        let mime = response?.mimeType?.lowercased() ?? ""
        if mime.hasPrefix("text/") || mime.contains("mpegurl") || mime.contains("dash+xml") || mime == "application/json" {
            Task { @MainActor in DownloadStore.shared.fail(id, DownloadError.streamingOnly.localizedDescription) }
            return
        }

        let ext = DownloadStore.videoExtension(response?.suggestedFilename) ?? fallbackExt
        let fileName = "\(id).\(ext)"
        let target = DownloadStore.directory.appendingPathComponent(fileName)
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            let size = Int64((try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            Task { @MainActor in DownloadStore.shared.finished(id, fileName: fileName, size: size) }
        } catch {
            let message = "The file couldn't be saved: \(error.localizedDescription)"
            Task { @MainActor in DownloadStore.shared.fail(id, message) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        lastProgress[task.taskIdentifier] = nil
        let wasSettled = settled.remove(task.taskIdentifier) != nil
        lock.unlock()
        guard !wasSettled, let error, let (id, _) = parts(task) else { return }
        let ns = error as NSError
        let resumeData = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        // Our own pause / delete: the store already moved the item out of `.downloading`,
        // so `stopped` ignores it. A system cancel (force-quit) still lands here with resume data.
        let message = ns.code == NSURLErrorCancelled ? "The download was interrupted. Tap to continue." : error.localizedDescription
        Task { @MainActor in DownloadStore.shared.stopped(id, message: message, resumeData: resumeData) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in DownloadStore.shared.backgroundEventsFinished() }
    }
}
