import Foundation
import Observation

/// Records the live stream that is playing, by pointing mpv's `stream-record` option at a file.
///
/// mpv writes the packets its demuxer reads (no re-encode) into a container picked from the file
/// extension, and overwrites the file whenever a demuxer starts recording to it. A reconnect or a
/// reload opens a new demuxer, so each one gets its own file ("part 2", "part 3"…) instead of
/// wiping what was already recorded. Recording only runs while the player is open: iOS does not
/// allow scheduled or background recording.
@Observable
@MainActor
final class LiveRecorder {
    static let shared = LiveRecorder()

    struct Recording: Identifiable, Hashable, Codable {
        var fileName: String
        var title: String
        var subtitle: String?
        var startedAt: Date
        /// Seconds; 0 when unknown (a recording cut short by the app being closed).
        var duration: Double
        var bytes: Int64

        var id: String { fileName }
        var url: URL { LiveRecorder.directory.appendingPathComponent(fileName) }
    }

    enum Format: String, CaseIterable, Identifiable {
        /// MPEG-TS: survives being cut off at any point. The safe choice for live TV.
        case ts
        /// Matroska: takes any codec, but the end of the file matters more.
        case mkv

        var id: String { rawValue }
        var title: String {
            switch self {
            case .ts: "MPEG-TS (.ts)"
            case .mkv: "Matroska (.mkv)"
            }
        }
    }

    // MARK: State

    /// Finished recordings, newest first.
    private(set) var recordings: [Recording] = []
    private(set) var isRecording = false
    /// Seconds since the current recording started.
    private(set) var elapsed = 0.0
    /// Bytes written by the current recording (all parts).
    private(set) var bytesWritten: Int64 = 0
    private(set) var activeTitle: String?
    /// The last thing that went wrong, for the player's More panel. Cleared on the next start.
    var lastError: String?

    var format: Format { didSet { UserDefaults.standard.set(format.rawValue, forKey: Self.formatKey) } }

    // MARK: Internals

    private struct Segment {
        var fileName: String
        var startedAt: Date
    }

    @ObservationIgnored private weak var vm: PlayerViewModel?
    @ObservationIgnored private var sessionStart = Date()
    @ObservationIgnored private var baseName = ""
    @ObservationIgnored private var fileExtension = "ts"
    @ObservationIgnored private var part = 1
    @ObservationIgnored private var segment: Segment?
    @ObservationIgnored private var finishedBytes: Int64 = 0
    @ObservationIgnored private var recordedURL: URL?
    @ObservationIgnored private var subtitle: String?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var ticks = 0

    private static let formatKey = "recording.format"
    private static let indexName = "index.json"
    /// Refuse to start below this much free space, and stop when it gets this low.
    private static let minimumFreeToStart: Int64 = 300 << 20
    private static let minimumFreeToContinue: Int64 = 120 << 20
    /// Parts smaller than this hold nothing worth keeping.
    private static let minimumUsefulBytes: Int64 = 64 << 10

    /// Application Support/Recordings. Kept out of iCloud/iTunes backups: the files are large.
    nonisolated static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    private init() {
        format = UserDefaults.standard.string(forKey: Self.formatKey).flatMap(Format.init(rawValue:)) ?? .ts
        loadIndex()
    }

    // MARK: Queries

    func isRecording(_ vm: PlayerViewModel) -> Bool { isRecording && self.vm === vm }

    var totalBytes: Int64 { recordings.reduce(0) { $0 + $1.bytes } }

    static var freeSpace: Int64? {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: Start / stop

    func toggle(_ vm: PlayerViewModel) {
        if isRecording(vm) { stop() } else { start(vm) }
    }

    /// Starts recording what `vm` is playing. Sets `lastError` and returns false when it can't.
    @discardableResult
    func start(_ vm: PlayerViewModel) -> Bool {
        if isRecording { stop() }
        lastError = nil
        guard vm.isLive else {
            lastError = "Only live channels can be recorded."
            return false
        }
        guard vm.engine != nil, vm.phase == .playing else {
            lastError = "Wait for the channel to start, then try again."
            return false
        }
        if let free = Self.freeSpace, free < Self.minimumFreeToStart {
            lastError = "Not enough free storage to record."
            return false
        }
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)

        self.vm = vm
        sessionStart = Date()
        activeTitle = vm.title
        subtitle = vm.subtitle?.nilIfBlank
        recordedURL = vm.currentURL
        fileExtension = format.rawValue
        baseName = Self.fileBase(title: vm.title, date: sessionStart)
        part = 1
        finishedBytes = 0
        bytesWritten = 0
        elapsed = 0
        ticks = 0
        isRecording = true
        beginSegment()
        observePlayer()
        startTicker()
        Haptics.success()
        return true
    }

    /// Stops and files the recording. Safe to call when nothing is recording.
    func stop() {
        guard isRecording else { return }
        vm?.engine?.set("stream-record", "")
        finish()
    }

    /// The player went away (its engine is shut down, which closes the file).
    func playerClosed(_ vm: PlayerViewModel) {
        guard isRecording(vm) else { return }
        finish()
    }

    private func finish() {
        ticker?.cancel()
        ticker = nil
        closeSegment()
        isRecording = false
        activeTitle = nil
        vm = nil
        recordedURL = nil
        elapsed = 0
        bytesWritten = 0
    }

    // MARK: Segments

    private func beginSegment() {
        let name = part == 1 ? "\(baseName).\(fileExtension)" : "\(baseName) (part \(part)).\(fileExtension)"
        segment = Segment(fileName: name, startedAt: Date())
        vm?.engine?.set("stream-record", Self.directory.appendingPathComponent(name).path)
    }

    /// Files the current part as a recording, or deletes it when it holds nothing.
    private func closeSegment() {
        guard let segment else { return }
        self.segment = nil
        let url = Self.directory.appendingPathComponent(segment.fileName)
        let bytes = Self.fileSize(url)
        guard bytes >= Self.minimumUsefulBytes else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        finishedBytes += bytes
        recordings.insert(Recording(fileName: segment.fileName, title: activeTitle ?? "Recording", subtitle: subtitle,
                                    startedAt: segment.startedAt, duration: Date().timeIntervalSince(segment.startedAt),
                                    bytes: bytes), at: 0)
        saveIndex()
    }

    /// The stream is being reopened: continue in a new file so mpv doesn't overwrite this one.
    private func rollSegment() {
        guard let segment else { return }
        // Nothing written yet: reusing the same file loses nothing.
        guard Self.fileSize(Self.directory.appendingPathComponent(segment.fileName)) > 0 else { return }
        closeSegment()
        part += 1
        beginSegment()
    }

    // MARK: Following the player

    private func observePlayer() {
        guard let vm else { return }
        withObservationTracking {
            _ = vm.phase
            _ = vm.channelIndex
        } onChange: { [weak self] in
            Task { @MainActor in self?.playerChanged() }
        }
    }

    private func playerChanged() {
        guard isRecording, let vm else { return }
        if vm.engine == nil {
            finish()
            return
        }
        if vm.currentURL != recordedURL {
            // Another channel: this recording is over.
            stop()
            return
        }
        switch vm.phase {
        case .loading:
            rollSegment()
        case .failed:
            stop()
            lastError = "Recording stopped: the channel went offline."
            return
        case .playing:
            break
        }
        observePlayer()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        guard isRecording else { return }
        guard let vm, vm.engine != nil else {
            finish()
            return
        }
        ticks += 1
        elapsed = Date().timeIntervalSince(sessionStart)
        let current = segment.map { Self.fileSize(Self.directory.appendingPathComponent($0.fileName)) } ?? 0
        bytesWritten = finishedBytes + current

        // mpv could not open the file or the container can't hold this stream.
        if let segment, current == 0, vm.phase == .playing, Date().timeIntervalSince(segment.startedAt) > 12 {
            stop()
            lastError = "This channel can't be recorded."
            Haptics.warn()
            return
        }
        if ticks % 5 == 0, let free = Self.freeSpace, free < Self.minimumFreeToContinue {
            stop()
            lastError = "Recording stopped: storage is almost full."
            Haptics.warn()
        }
    }

    // MARK: Library

    func delete(_ recording: Recording) {
        try? FileManager.default.removeItem(at: recording.url)
        recordings.removeAll { $0.id == recording.id }
        saveIndex()
    }

    func deleteAll() {
        for recording in recordings { try? FileManager.default.removeItem(at: recording.url) }
        recordings.removeAll()
        saveIndex()
    }

    /// Re-reads the folder: drops entries whose file is gone, adopts files with no entry (left
    /// behind when the app was closed mid-recording) and refreshes sizes.
    func refresh() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .creationDateKey]
        let files = (try? fm.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: keys)) ?? []
        let active = segment?.fileName
        var onDisk: [String: (bytes: Int64, created: Date)] = [:]
        for file in files where file.lastPathComponent != Self.indexName && file.lastPathComponent != active {
            let values = try? file.resourceValues(forKeys: Set(keys))
            onDisk[file.lastPathComponent] = (Int64(values?.fileSize ?? 0), values?.creationDate ?? Date())
        }
        var updated: [Recording] = []
        for var recording in recordings {
            guard let file = onDisk.removeValue(forKey: recording.fileName) else { continue }
            recording.bytes = file.bytes
            updated.append(recording)
        }
        for (name, file) in onDisk {
            guard file.bytes >= Self.minimumUsefulBytes else {
                try? fm.removeItem(at: Self.directory.appendingPathComponent(name))
                continue
            }
            updated.append(Recording(fileName: name, title: Self.title(fromFileName: name), subtitle: nil,
                                     startedAt: file.created, duration: 0, bytes: file.bytes))
        }
        updated.sort { $0.startedAt > $1.startedAt }
        if updated != recordings {
            recordings = updated
            saveIndex()
        }
    }

    private func loadIndex() {
        let url = Self.directory.appendingPathComponent(Self.indexName)
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([Recording].self, from: data) {
            recordings = saved
        }
        refresh()
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(recordings) else { return }
        try? data.write(to: Self.directory.appendingPathComponent(Self.indexName), options: .atomic)
    }

    // MARK: Helpers

    private static func fileSize(_ url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// "BBC One 2026-12-12 21.05.33": safe on every file system and still readable in Files.
    private static func fileBase(title: String, date: Date) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t").union(.controlCharacters)
        var name = title.components(separatedBy: illegal).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        if name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "Recording" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(String(name.prefix(60))) \(formatter.string(from: date))"
    }

    /// Undoes `fileBase` well enough to title a file that lost its index entry.
    private static func title(fromFileName name: String) -> String {
        var base = (name as NSString).deletingPathExtension
        if let range = base.range(of: #" \d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2}.*$"#, options: .regularExpression) {
            base.removeSubrange(range)
        }
        return base.isEmpty ? "Recording" : base
    }
}
