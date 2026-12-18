import AVFoundation
import Observation
import UIKit

/// Where somebody is in an audiobook or an episode, kept on the phone as well as on the server.
struct SavedListening: Codable, Identifiable, Sendable {
    var title: AudioTitle
    var time: Double
    var duration: Double
    var isFinished = false
    var updatedAt = Date()
    /// The server hasn't heard of this place yet.
    var isUnsent = false
    var id: String { title.serverId + "/" + title.rowId }
}

/// Plays audiobooks and podcasts from Audiobookshelf. A book in many files is one timeline; the place goes back to the server.
@Observable @MainActor
final class AudiobookPlayer {
    private(set) static var shared = AudiobookPlayer()
    static func useActiveProfile() { shared.stop(); shared = AudiobookPlayer() }
    static let speeds: [Float] = [0.75, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    private static let file = "audiobooks.json"
    private static let reportEvery = 15.0

    enum Sleep: Equatable { case at(Date), chapterEnd }

    private(set) var title: AudioTitle?
    private(set) var chapters: [AudioChapter] = []
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var cover: UIImage?
    private(set) var sleep: Sleep?
    private(set) var saved: [SavedListening]
    var speed: Float {
        didSet {
            space.defaults.set(speed, forKey: "library.audioSpeed")
            player.defaultRate = speed
            if isPlaying { player.rate = speed }
            publish()
        }
    }

    @ObservationIgnored private let space = ProfileSpace.current
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let nowPlaying = NowPlayingController()
    @ObservationIgnored private var hasLockScreen = false
    @ObservationIgnored private var session: AudioPlaySession?
    @ObservationIgnored private var track = 0
    @ObservationIgnored private var ticker: Any?
    @ObservationIgnored private var stallWatch: NSKeyValueObservation?
    @ObservationIgnored private var restarts = 0
    @ObservationIgnored private var itemWatch: [Any] = []
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var listened = 0.0
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var resumeAfterCall = false
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var seeks = 0
    /// Where to go once the file is ready; a player that isn't ready refuses to be moved.
    @ObservationIgnored private var waiting: CMTime?
    @ObservationIgnored private var freezeWatch: Task<Void, Never>?
    @ObservationIgnored private var reloads = 0
    @ObservationIgnored private var reopened = Date.distantPast
    @ObservationIgnored private var shownChapter: Int?

    private init() {
        let space = ProfileSpace.current
        saved = Storage.load([SavedListening].self, from: space.file(Self.file)) ?? []
        speed = (space.defaults.object(forKey: "library.audioSpeed") as? NSNumber)?.floatValue ?? 1
        player.defaultRate = speed
        player.automaticallyWaitsToMinimizeStalling = true
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        stallWatch = player.observe(\.timeControlStatus) { [weak self] player, _ in
            if player.timeControlStatus == .paused { Task { @MainActor in await self?.stoppedByItself() } }
        }
    }

    var chapter: AudioChapter? { chapters.last { $0.start <= time + 0.2 } }
    var unfinished: [SavedListening] { saved.filter { !$0.isFinished }.sorted { $0.updatedAt > $1.updatedAt } }
    func isCurrent(_ t: AudioTitle) -> Bool { title?.serverId == t.serverId && title?.rowId == t.rowId }
    func place(of t: AudioTitle) -> SavedListening? { saved.first { $0.id == t.serverId + "/" + t.rowId } }

    private static var device: String {
        let d = UserDefaults.standard, key = "audiobooks.device"
        if let id = d.string(forKey: key) { return id }
        let id = "harbor-" + UUID().uuidString.lowercased()
        d.set(id, forKey: key)
        return id
    }

    // MARK: Opening

    /// For a podcast the title carries its episode. `at` starts somewhere else than where the listener was.
    func play(_ t: AudioTitle, at start: Double? = nil) {
        if isCurrent(t), session != nil, error == nil {
            if let start { seek(to: start) }
            resume()
            return
        }
        stop()
        title = t
        isLoading = true; error = nil
        time = start ?? place(of: t)?.time ?? 0
        duration = place(of: t)?.duration ?? t.episode?.duration ?? t.duration ?? 0
        takeLockScreen(t)
        opening = Task { await open(t, at: start) }
    }

    func retry() { if let t = title { let at = time; stop(); play(t, at: at > 1 ? at : nil) } }

    private func open(_ t: AudioTitle, at start: Double?) async {
        guard let client = OwnServerStore.shared.audio(t.serverId) else { fail("The server this came from is no longer added."); return }
        do {
            let opened = try await client.startPlaying(t.id, episode: t.episode?.id, device: Self.device)
            guard !Task.isCancelled, isCurrent(t) else { _ = await client.report(opened.id, time: opened.time, listened: 0, duration: opened.duration, closing: true); return }
            var from = opened.time
            // A place the server never heard of wins, unless somebody listened elsewhere since.
            if let local = place(of: t), local.isUnsent {
                let there = await client.progress(t.id, episode: t.episode?.id)
                if there == nil || there!.updatedAt < local.updatedAt { from = local.time }
            }
            if let start { from = start }
            guard !Task.isCancelled, isCurrent(t) else { return }
            session = opened
            chapters = opened.chapters
            duration = opened.duration
            if from >= opened.duration - 3 { from = 0 }
            time = from
            isPlaying = true
            go(to: from)
        } catch is CancellationError {} catch { fail(error.localizedDescription) }
    }

    private func fail(_ message: String) {
        error = message
        isLoading = false
        isPlaying = false
        player.pause()
        publish()
    }

    // MARK: The timeline

    /// Opens the file that holds this second, unless it is the one that is open.
    private func go(to t: Double) {
        guard let session else { return }
        let wanted = session.tracks.lastIndex { $0.start <= t + 0.01 } ?? 0
        let inside = CMTime(seconds: max(0, t - session.tracks[wanted].start), preferredTimescale: 600)
        if wanted != track || player.currentItem == nil || player.currentItem?.status == .failed {
            track = wanted
            load(session.tracks[wanted])
        }
        seeking = true
        if player.currentItem?.status == .readyToPlay { move(to: inside); start() } else { waiting = inside }
        publish()
    }

    private func move(to inside: CMTime) {
        waiting = nil
        seeks += 1
        let mine = seeks
        player.seek(to: inside, toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.3, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in if let self, self.seeks == mine { self.seeking = false } }
        }
    }

    private func start() {
        guard isPlaying, player.currentItem?.status == .readyToPlay else { return }
        player.defaultRate = speed
        player.play()
        watchForFreeze()
    }

    /// Now and then the player says it is playing while its clock stands still, and it stays that way.
    /// Opening the file again at the same place gets it going.
    private func watchForFreeze() {
        freezeWatch?.cancel()
        freezeWatch = Task { [weak self] in
            var last = -1.0, still = 0
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isPlaying, let session = self.session else { return }
                let now = self.player.currentTime().seconds
                guard self.player.timeControlStatus == .playing, !self.seeking else { still = 0; last = now; continue }
                if abs(now - last) > 0.05 { still = 0; if last >= 0 { self.reloads = 0 } } else { still += 1 }
                last = now
                guard still >= 2 else { continue }
                if self.reloads >= 3 { self.reloads = 0; self.fail("The sound stopped. Try again."); return }
                self.reloads += 1
                self.seeking = true
                self.waiting = CMTime(seconds: max(0, self.time - session.tracks[self.track].start), preferredTimescale: 600)
                self.load(session.tracks[self.track])
                return
            }
        }
    }

    /// The system sometimes stops the sound without an error, for one while the speaker is still waking up.
    /// Start it again, and say so when that doesn't help.
    private func stoppedByItself() async {
        try? await Task.sleep(for: .milliseconds(400))
        guard isPlaying, !seeking, player.timeControlStatus == .paused, let item = player.currentItem, item.status == .readyToPlay,
              item.duration.seconds - item.currentTime().seconds > 0.5 else { return }
        if restarts < 3 { restarts += 1; start() } else { restarts = 0; pause() }
    }

    private func load(_ t: AudioTrack) {
        let asset = AVURLAsset(url: t.url, options: t.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": t.headers])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        isLoading = true
        itemWatch.forEach { if let o = $0 as? NSObjectProtocol, !($0 is NSKeyValueObservation) { NotificationCenter.default.removeObserver(o) } }
        itemWatch = [
            item.observe(\.status) { [weak self] item, _ in Task { @MainActor in self?.itemChanged(item) } },
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.trackEnded() }
            },
        ]
        player.replaceCurrentItem(with: item)
    }

    private func itemChanged(_ item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            isLoading = false
            if let waiting { move(to: waiting) }
            start()
            publish()
        case .failed:
            // The server forgets a session after a while, and its addresses with it: ask once for a new one.
            if let t = title, Date().timeIntervalSince(reopened) > 60 {
                reopened = Date()
                let at = time
                session = nil
                opening = Task { await open(t, at: at) }
            } else { fail("This couldn't be played. Check the connection to the server.") }
        default: break
        }
    }

    private func trackEnded() {
        guard let session else { return }
        if track + 1 < session.tracks.count { go(to: session.tracks[track + 1].start + 0.02); return }
        time = duration
        isPlaying = false
        listenedNow()
        save(finished: true)
        publish()
        reportInBackground(closing: false)
    }

    private func tick(_ inTrack: Double) {
        guard let session, !seeking, inTrack.isFinite, player.currentItem?.status == .readyToPlay else { return }
        time = min(duration > 0 ? duration : .infinity, session.tracks[track].start + inTrack)
        guard isPlaying else { return }
        if player.timeControlStatus == .playing { isLoading = false; listenedNow() } else { lastTick = nil }
        if player.timeControlStatus == .playing, inTrack > 2 { restarts = 0 }
        if chapter?.id != shownChapter { shownChapter = chapter?.id; chapterChanged() }
        if case .at(let date) = sleep, date <= Date() { sleep = nil; pause() }
        if listened >= Self.reportEvery { save(finished: false); publish(); reportInBackground(closing: false) }
    }

    private func chapterChanged() {
        if sleep == .chapterEnd, let start = chapter?.start, time > 1, time - start < 2 { sleep = nil; pause() }
        nowPlaying.setAudio(cover: cover, chapter: chapter?.title)
    }

    private func listenedNow() {
        let now = Date()
        if let lastTick { listened += min(2, now.timeIntervalSince(lastTick)) }
        lastTick = now
    }

    // MARK: Controls

    func resume() {
        guard session != nil else { if let t = title, !isLoading { play(t) }; return }
        if !hasLockScreen, let title { takeLockScreen(title) }
        isPlaying = true
        lastTick = nil
        if time >= duration - 1, duration > 0 { time = 0; go(to: 0) } else if player.currentItem?.status == .failed { go(to: time) } else { start() }
        publish()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        player.pause()
        listenedNow(); lastTick = nil
        save(finished: false)
        publish()
        reportInBackground(closing: false)
    }

    func toggle() { isPlaying ? pause() : resume() }
    func skip(_ seconds: Double) { seek(to: time + seconds) }

    func seek(to t: Double) {
        guard session != nil else { return }
        time = max(0, min(t, max(0, duration - 1)))
        lastTick = nil
        shownChapter = chapter?.id
        nowPlaying.setAudio(cover: cover, chapter: chapter?.title)
        go(to: time)
    }

    func nextChapter() {
        if let next = chapters.first(where: { $0.start > time + 0.5 }) { seek(to: next.start) }
    }
    /// Back to the start of the chapter, or to the one before when it has only just begun.
    func previousChapter() {
        guard let now = chapter else { seek(to: 0); return }
        if time - now.start > 4 { seek(to: now.start) } else { seek(to: chapters.last { $0.start < now.start }?.start ?? 0) }
    }

    func setSleep(minutes: Int?) { sleep = minutes.map { .at(Date().addingTimeInterval(Double($0) * 60)) } }
    func sleepAtChapterEnd() { sleep = .chapterEnd }

    /// Closes the book. The place is kept here and sent to the server.
    func stop() {
        opening?.cancel(); opening = nil
        freezeWatch?.cancel(); reloads = 0
        guard title != nil else { return }
        if isPlaying { listenedNow() }
        isPlaying = false
        player.pause()
        if session != nil { save(finished: false); reportInBackground(closing: true) }
        player.replaceCurrentItem(with: nil)
        itemWatch.forEach { if let o = $0 as? NSObjectProtocol, !($0 is NSKeyValueObservation) { NotificationCenter.default.removeObserver(o) } }
        itemWatch = []
        session = nil; title = nil; chapters = []; cover = nil; error = nil; sleep = nil
        isLoading = false; time = 0; duration = 0; track = 0; listened = 0; lastTick = nil; shownChapter = nil; seeking = false; waiting = nil
        if hasLockScreen {
            hasLockScreen = false
            nowPlaying.deactivate()
            NowPlayingController.releaseAudioSession()
        }
    }

    // MARK: Lock screen

    private func takeLockScreen(_ t: AudioTitle) {
        hasLockScreen = true
        nowPlaying.activate(handlers: .init(
            play: { [weak self] in self?.resume() }, pause: { [weak self] in self?.pause() }, toggle: { [weak self] in self?.toggle() },
            skip: { [weak self] in self?.skip($0) }, seek: { [weak self] in self?.seek(to: $0) }, next: { [weak self] in self?.nextChapter() },
            interruptionBegan: { [weak self] in self?.resumeAfterCall = self?.isPlaying == true; self?.pause() },
            interruptionEnded: { [weak self] resume in if resume, self?.resumeAfterCall == true { self?.resume() }; self?.resumeAfterCall = false },
            outputLost: { [weak self] in self?.pause() },
            replaced: { [weak self] in self?.stop() }), seekStep: 30, seekBackStep: 15, isLive: false)
        nowPlaying.setMetadata(title: t.episode?.title ?? t.title, subtitle: t.episode == nil ? t.author : t.title, artwork: nil, isLive: false)
        nowPlaying.setAudio(cover: nil, chapter: nil)
        Task {
            guard let url = t.cover.flatMap(URL.init(string:)), let image = await MangaImageLoader.shared.image(url, widthPx: 900), isCurrent(t) else { return }
            cover = image
            nowPlaying.setAudio(cover: image, chapter: chapter?.title)
        }
    }

    private func publish() { nowPlaying.update(position: time, duration: duration, rate: Double(speed), paused: !isPlaying) }

    // MARK: The place

    private func save(finished: Bool) {
        guard let title, duration > 0 else { return }
        let entry = SavedListening(title: title, time: time, duration: duration, isFinished: finished || time > duration - 5, isUnsent: true)
        saved.removeAll { $0.id == entry.id }
        saved.insert(entry, at: 0)
        if saved.count > 200 { saved.removeLast(saved.count - 200) }
        Storage.save(saved, to: space.file(Self.file))
    }

    func forget(_ id: String) {
        saved.removeAll { $0.id == id }
        Storage.save(saved, to: space.file(Self.file))
    }

    private func reportInBackground(closing: Bool) {
        guard let heard = heard() else { return }
        let task = UIApplication.shared.beginBackgroundTask()
        Task { await send(heard, closing: closing); UIApplication.shared.endBackgroundTask(task) }
    }

    private struct Heard { var title: AudioTitle; var client: AudiobookshelfClient; var session: String; var time: Double; var listened: Double; var duration: Double }

    /// What there is to tell the server now; taken at once, since the player may be closed or on another book a moment later.
    private func heard() -> Heard? {
        guard let title, let session, let client = OwnServerStore.shared.audio(title.serverId) else { return nil }
        defer { listened = 0 }
        return Heard(title: title, client: client, session: session.id, time: time, listened: listened, duration: duration)
    }

    /// Sends the place. When the session is gone it is written to the title itself.
    private func send(_ h: Heard, closing: Bool) async {
        let finished = h.time > h.duration - 5
        var sent = await h.client.report(h.session, time: h.time, listened: h.listened, duration: h.duration, closing: closing)
        if !sent || finished { sent = await h.client.setProgress(h.title.id, episode: h.title.episode?.id, time: h.time, duration: h.duration, finished: finished) || sent }
        guard sent else { return }
        let id = h.title.serverId + "/" + h.title.rowId
        if let i = saved.firstIndex(where: { $0.id == id && $0.time == h.time }) {
            saved[i].isUnsent = false
            Storage.save(saved, to: space.file(Self.file))
        }
    }
}
