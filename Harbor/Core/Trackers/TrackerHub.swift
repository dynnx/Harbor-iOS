import Foundation

/// Fans playback and library changes out to every linked tracker.
///
/// The library store calls in from the two places it already records state (progress reports and
/// watched / watchlist changes), so the player needs to know nothing about trackers. Every call
/// returns at once; network work runs in the background and failures never reach playback.
@MainActor
final class TrackerHub {
    static let shared = TrackerHub()

    private struct Active {
        var target: TrackerTarget
        /// True while the trackers believe this title is playing.
        var playing: Bool
        var percent: Double
    }

    /// The player reports every 5 seconds while playing and goes quiet when paused, so a gap
    /// this long is treated as a pause.
    private static let pauseAfter: Duration = .seconds(13)
    /// Clips shorter than this (trailers, stubs) aren't worth a scrobble.
    private static let minimumDuration: Double = 150

    private var active: Active?
    private var watchdog: Task<Void, Never>?
    private var lastFinished: (key: String, at: Date)?

    private var trakt: TraktStore { .shared }
    private var simkl: SimklStore { .shared }
    private var anilist: AniListStore { .shared }
    private var mal: MALStore { .shared }

    private init() {}

    /// Any tracker signed in.
    var hasLinked: Bool { trakt.isConnected || simkl.isConnected || anilist.isConnected || mal.isConnected }
    var linkedNames: [String] {
        var out: [String] = []
        if trakt.isConnected { out.append("Trakt") }
        if simkl.isConnected { out.append("Simkl") }
        if anilist.isConnected { out.append("AniList") }
        if mal.isConnected { out.append("MyAnimeList") }
        return out
    }

    private var scrobbles: Bool {
        (trakt.isConnected && trakt.scrobbleEnabled) || (simkl.isConnected && simkl.scrobbleEnabled)
    }

    /// Called once shortly after launch: refreshes what the trackers know.
    func appLaunched() {
        Task { await trakt.syncIfStale() }
        Task { await simkl.syncIfStale() }
        Task { await AniListLibrary.shared.refreshIfStale() }
    }

    private static func percent(_ position: Double, _ duration: Double) -> Double {
        duration > 0 ? min(max(position / duration * 100, 0), 100) : 0
    }

    // MARK: Playback

    func playbackStarted(media: MediaRef, position: Double, duration: Double) {
        guard scrobbles, duration >= Self.minimumDuration, let target = TrackerTarget(media: media) else { return }
        let pct = Self.percent(position, duration)
        if let old = active, old.target.key != target.key, old.playing {
            send(.pause, old.target, old.percent)
        }
        active = Active(target: target, playing: true, percent: pct)
        send(.start, target, pct)
        armWatchdog()
    }

    /// Progress while playing. Starts (or resumes) the scrobble when needed; otherwise only keeps the session alive.
    func playbackProgress(media: MediaRef, position: Double, duration: Double) {
        guard scrobbles, duration >= Self.minimumDuration, let target = TrackerTarget(media: media) else { return }
        guard var current = active, current.target.key == target.key, current.playing else {
            playbackStarted(media: media, position: position, duration: duration)
            return
        }
        current.percent = Self.percent(position, duration)
        active = current
        armWatchdog()
    }

    func playbackPaused(media: MediaRef, position: Double, duration: Double) {
        guard var current = active, current.playing, let target = TrackerTarget(media: media),
              current.target.key == target.key else { return }
        watchdog?.cancel()
        current.playing = false
        current.percent = Self.percent(position, duration)
        active = current
        send(.pause, target, current.percent)
    }

    /// The player closed or moved on. `finished` means the title counts as watched.
    func playbackStopped(media: MediaRef, position: Double, duration: Double, finished: Bool = false) {
        watchdog?.cancel()
        guard let target = TrackerTarget(media: media) else { active = nil; return }
        let wasTracked = active?.target.key == target.key
        if wasTracked { active = nil }
        let pct = Self.percent(position, duration)

        if finished {
            // Advancing to the next episode and closing the player can both report the same finish.
            if let last = lastFinished, last.key == target.key, Date().timeIntervalSince(last.at) < 120 { return }
            lastFinished = (target.key, Date())
            finish(target)
        } else if wasTracked, scrobbles, pct >= 1 {
            send(.pause, target, pct)
        }
    }

    private func armWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: Self.pauseAfter)
            guard !Task.isCancelled, let self, var current = self.active, current.playing else { return }
            current.playing = false
            self.active = current
            self.send(.pause, current.target, current.percent)
        }
    }

    private enum Action { case start, pause }

    private func send(_ action: Action, _ target: TrackerTarget, _ percent: Double) {
        if trakt.isConnected, trakt.scrobbleEnabled, trakt.canTrack(target) {
            Task { _ = await trakt.scrobble(action == .start ? .start : .pause, target: target, progress: percent) }
        }
        if simkl.isConnected, simkl.scrobbleEnabled, simkl.canTrack(target) {
            Task { await simkl.scrobble(action == .start ? .start : .pause, target: target, progress: percent) }
        }
    }

    /// A finished title: stop the scrobble (which writes history) and fall back to a direct history
    /// write if the stop didn't land, then move anime list progress forward.
    private func finish(_ target: TrackerTarget) {
        if trakt.isConnected, trakt.scrobbleEnabled, trakt.canTrack(target) {
            Task {
                if await trakt.scrobble(.stop, target: target, progress: 100) == .failed {
                    await trakt.setWatched(true, targets: [target])
                }
            }
        }
        if simkl.isConnected, simkl.scrobbleEnabled, simkl.canTrack(target) {
            Task {
                if await !simkl.scrobble(.stop, target: target, progress: 100) {
                    await simkl.setWatched(true, targets: [target])
                }
            }
        }
        advanceAnime([target])
    }

    enum AnimeList { case aniList, myAnimeList }

    /// Sends the furthest episode watched of every anime in the library to one list. Progress there never goes down.
    func sendAnime(to list: AnimeList) async -> (sent: Int, failed: Int) {
        let list = list == .aniList ? (anilist.isConnected && anilist.syncEnabled ? list : nil) : (mal.isConnected && mal.syncEnabled ? list : nil)
        guard let list else { return (0, 0) }
        var sent = 0, failed = 0
        for entry in LibraryStore.shared.entries.values.sorted(by: { ($0.lastWatched ?? .distantPast) > ($1.lastWatched ?? .distantPast) }).prefix(60) {
            let far = entry.watched.compactMap { TrackerTarget(meta: entry.meta, videoId: $0) }.filter { $0.animeId != nil }
                .map { (target: $0, episode: $0.kind == .movie ? 1 : $0.episode ?? 0) }.max { $0.episode < $1.episode }
            guard let far, far.episode > 0 else { continue }
            let done = list == .aniList ? await anilist.markWatched(target: far.target, episode: far.episode)
                : await mal.markWatched(target: far.target, episode: far.episode)
            if done { sent += 1 } else { failed += 1 }
        }
        return (sent, failed)
    }

    private func advanceAnime(_ targets: [TrackerTarget]) {
        // One write per title: the furthest episode among those just watched.
        var furthest: [String: (target: TrackerTarget, episode: Int)] = [:]
        for t in targets where t.animeId != nil {
            let n = t.kind == .movie ? 1 : (t.episode ?? 0)
            if n > (furthest[t.metaId]?.episode ?? 0) { furthest[t.metaId] = (t, n) }
        }
        for (_, item) in furthest {
            if anilist.isConnected, anilist.syncEnabled, anilist.canTrack(item.target) {
                Task { await anilist.markWatched(target: item.target, episode: item.episode) }
            }
            if mal.isConnected, mal.syncEnabled, mal.canTrack(item.target) {
                Task { await mal.markWatched(target: item.target, episode: item.episode) }
            }
        }
    }

    // MARK: Library

    /// Episodes or a film were marked watched (or unwatched) by hand.
    func markedWatched(meta: MetaItem, videoIds: [String], watched: Bool = true) {
        guard hasLinked else { return }
        let targets = videoIds.compactMap { TrackerTarget(meta: meta, videoId: $0) }
        guard !targets.isEmpty else { return }
        if trakt.isConnected, trakt.scrobbleEnabled {
            Task { await trakt.setWatched(watched, targets: targets) }
        }
        if simkl.isConnected, simkl.scrobbleEnabled {
            Task { await simkl.setWatched(watched, targets: targets) }
        }
        // Anime lists hold a single progress counter, so only marking watched moves it.
        if watched { advanceAnime(targets) }
    }

    /// A single finished item, for callers that hold a `MediaRef`.
    func markedWatched(media: MediaRef) {
        guard let target = TrackerTarget(media: media) else { return }
        finish(target)
    }

    func watchlistChanged(meta: MetaItem, inWatchlist: Bool) {
        guard trakt.isConnected, trakt.syncWatchlist else { return }
        Task { await trakt.setWatchlist(inWatchlist, meta: meta) }
    }
}
