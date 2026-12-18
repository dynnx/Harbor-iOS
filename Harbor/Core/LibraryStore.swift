import Foundation
import Observation

/// Playback position for one title (for series: the episode being watched or up next).
struct WatchProgress: Codable, Hashable {
    var videoId: String
    var position: Double
    var duration: Double
    var season: Int?
    var episode: Int?
    var episodeTitle: String?
    var updatedAt: Date
    /// True when this is the next unwatched episode queued after finishing the previous one.
    var upNext: Bool = false

    var fraction: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
    var remaining: Double { max(duration - position, 0) }
    var episodeTag: String? {
        guard let season, let episode else { return nil }
        return "S\(season) · E\(episode)"
    }
}

/// Everything Harbor remembers about one title.
struct LibraryEntry: Codable, Hashable, Identifiable {
    var id: String              // meta id
    var type: String
    var name: String
    var poster: String?
    var background: String?
    var inWatchlist: Bool = false
    var addedAt: Date = Date()
    var progress: WatchProgress?
    var watched: Set<String> = []          // finished video ids
    var positions: [String: WatchProgress] = [:]   // per-episode resume points
    var lastWatched: Date?
    var hiddenFromContinue: Bool = false
    var preferredBingeGroup: String?
    var preferredAddonId: String?
    var isAnime: Bool = false

    var meta: MetaItem { MetaItem(id: id, type: type, name: name, poster: poster, background: background) }
}

/// Watchlist, history and Continue Watching. Local-first; mirrors to a Stremio account when signed in.
@MainActor
@Observable
final class LibraryStore: PlaybackReporting {
    private(set) static var shared = LibraryStore()
    static func useActiveProfile() { shared = LibraryStore() }
    @ObservationIgnored private let space = ProfileSpace.current
    /// How far through a title has to be before it counts as watched.
    static var finishedRatio: Double { Double(AppSettings.shared.finishedPercent) / 100 }

    private(set) var entries: [String: LibraryEntry] = [:]
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private init() {
        entries = Storage.load([String: LibraryEntry].self, from: ProfileSpace.current.file("library.json")) ?? [:]
        // Linked trackers (Trakt etc.) refresh once the store exists.
        Task { @MainActor in TrackerHub.shared.appLaunched() }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            Storage.save(self.entries, to: space.file("library.json"))
        }
    }
    func flush() { saveTask?.cancel(); Storage.save(entries, to: space.file("library.json")) }

    // MARK: Queries

    func entry(_ id: String) -> LibraryEntry? { entries[id] }
    func isInWatchlist(_ id: String) -> Bool { entries[id]?.inWatchlist ?? false }
    func isWatched(metaId: String, videoId: String) -> Bool { entries[metaId]?.watched.contains(videoId) ?? false }
    func resumePoint(metaId: String, videoId: String) -> WatchProgress? {
        guard let e = entries[metaId] else { return nil }
        if let p = e.positions[videoId], p.fraction < Self.finishedRatio, p.position > 15 { return p }
        return nil
    }
    func fraction(metaId: String, videoId: String) -> Double {
        guard let e = entries[metaId] else { return 0 }
        if e.watched.contains(videoId) { return 1 }
        return e.positions[videoId]?.fraction ?? 0
    }

    var watchlist: [LibraryEntry] {
        entries.values.filter(\.inWatchlist).sorted { $0.addedAt > $1.addedAt }
    }
    var history: [LibraryEntry] {
        entries.values.filter { $0.lastWatched != nil }.sorted { ($0.lastWatched ?? .distantPast) > ($1.lastWatched ?? .distantPast) }
    }
    /// In-progress titles and queued next episodes, most recent first.
    var continueWatching: [LibraryEntry] {
        entries.values.filter { e in
            guard !e.hiddenFromContinue, let p = e.progress else { return false }
            if p.upNext { return true }
            return p.position > 30 && p.fraction < Self.finishedRatio
        }
        .sorted { ($0.progress?.updatedAt ?? .distantPast) > ($1.progress?.updatedAt ?? .distantPast) }
    }
    /// Series the user follows (watchlist or started), for the calendar.
    var followedSeries: [LibraryEntry] {
        entries.values.filter { ($0.type == "series" || $0.type == "anime") && ($0.inWatchlist || $0.lastWatched != nil) }
            .sorted { ($0.lastWatched ?? $0.addedAt) > ($1.lastWatched ?? $1.addedAt) }
    }

    // MARK: Mutations

    private func upsert(_ meta: MetaItem, _ change: (inout LibraryEntry) -> Void) {
        var e = entries[meta.id] ?? LibraryEntry(id: meta.id, type: meta.type, name: meta.name)
        if !meta.name.isEmpty { e.name = meta.name }
        if let p = meta.poster { e.poster = p }
        if let b = meta.background { e.background = b }
        change(&e)
        entries[meta.id] = e
        scheduleSave()
    }

    @discardableResult
    func toggleWatchlist(_ meta: MetaItem) -> Bool {
        var nowIn = false
        upsert(meta) { e in
            e.inWatchlist.toggle()
            if e.inWatchlist { e.addedAt = Date() }
            nowIn = e.inWatchlist
        }
        StremioAccount.shared.pushLibraryItem(metaId: meta.id)
        TrackerHub.shared.watchlistChanged(meta: meta, inWatchlist: nowIn)
        return nowIn
    }

    // MARK: From a linked device

    func adoptWatchlist(_ meta: MetaItem, _ on: Bool) {
        guard isInWatchlist(meta.id) != on else { return }
        upsert(meta) { $0.inWatchlist = on; if on { $0.addedAt = Date() } }
        StremioAccount.shared.pushLibraryItem(metaId: meta.id)
    }

    /// Where a title was left on another device.
    func adoptProgress(_ meta: MetaItem, _ progress: WatchProgress) {
        upsert(meta) { e in
            e.progress = progress
            e.positions[progress.videoId] = progress.upNext ? nil : progress
            e.lastWatched = max(e.lastWatched ?? .distantPast, progress.updatedAt)
            e.hiddenFromContinue = false
        }
        StremioAccount.shared.pushLibraryItem(metaId: meta.id)
    }

    /// Finished or taken off Continue Watching on another device.
    func dropProgress(_ id: String, videoId: String) {
        guard var e = entries[id], e.progress?.videoId == videoId else { return }
        e.progress = nil
        e.positions[videoId] = nil
        entries[id] = e
        scheduleSave()
        StremioAccount.shared.pushLibraryItem(metaId: id, clears: true)
    }

    func setWatched(_ watched: Bool, meta: MetaItem, videoIds: [String]) {
        upsert(meta) { e in
            for v in videoIds {
                if watched { e.watched.insert(v) } else { e.watched.remove(v) }
                e.positions[v] = nil
            }
            if let p = e.progress, videoIds.contains(p.videoId) { e.progress = nil }
            if watched { e.lastWatched = e.lastWatched ?? Date() }
        }
        if watched, let last = videoIds.last { queueNext(metaId: meta.id, after: last) }
        StremioAccount.shared.pushLibraryItem(metaId: meta.id, clears: entries[meta.id]?.progress == nil && meta.type != "movie")
        TrackerHub.shared.markedWatched(meta: meta, videoIds: videoIds, watched: watched)
    }

    func hideFromContinue(_ id: String) {
        guard var e = entries[id] else { return }
        e.hiddenFromContinue = true
        entries[id] = e
        scheduleSave()
        StremioAccount.shared.pushLibraryItem(metaId: id, clears: true)
    }

    func removeFromHistory(_ id: String) {
        guard var e = entries[id] else { return }
        StremioAccount.shared.pushLibraryItem(metaId: id, clears: true)
        e.progress = nil; e.positions = [:]; e.watched = []; e.lastWatched = nil
        if e.inWatchlist { entries[id] = e } else { entries[id] = nil }
        scheduleSave()
    }

    func rememberSource(metaId: String, bingeGroup: String?, addonId: String?) {
        guard var e = entries[metaId] else { return }
        e.preferredBingeGroup = bingeGroup; e.preferredAddonId = addonId
        entries[metaId] = e
        scheduleSave()
    }

    func clearAll() {
        entries = [:]
        flush()
    }

    /// Imports items pulled from a Stremio account without overwriting newer local state.
    func merge(remote: [LibraryEntry], takenOff: [String] = []) {
        for id in takenOff { entries[id]?.inWatchlist = false }
        for r in remote {
            if var local = entries[r.id] {
                if !local.inWatchlist && r.inWatchlist { local.inWatchlist = true }
                if let rp = r.progress, (local.progress?.updatedAt ?? .distantPast) < rp.updatedAt {
                    local.progress = rp
                    local.positions[rp.videoId] = rp
                    local.lastWatched = max(local.lastWatched ?? .distantPast, rp.updatedAt)
                }
                local.watched.formUnion(r.watched)
                if local.lastWatched == nil { local.lastWatched = r.lastWatched }
                if local.poster == nil { local.poster = r.poster }
                entries[r.id] = local
            } else {
                entries[r.id] = r
            }
        }
        scheduleSave()
    }

    /// Next episodes a linked account knows about. Anything watched here since, hidden, or already seen stays as it is.
    func queueUpNext(_ items: [(meta: MetaItem, next: WatchProgress)]) {
        var changed = false
        for (meta, next) in items {
            var e = entries[meta.id] ?? LibraryEntry(id: meta.id, type: meta.type, name: meta.name, poster: meta.poster, background: meta.background,
                                                     addedAt: next.updatedAt)
            guard Self.takes(next, over: e) else { continue }
            e.progress = next
            e.lastWatched = max(e.lastWatched ?? .distantPast, next.updatedAt)
            entries[meta.id] = e
            changed = true
        }
        if changed { scheduleSave() }
    }

    static func takes(_ next: WatchProgress, over e: LibraryEntry) -> Bool {
        guard !e.hiddenFromContinue, !e.watched.contains(next.videoId), e.progress?.videoId != next.videoId else { return false }
        // Started or finished here after the account last heard of it.
        guard let now = e.progress else { return (e.lastWatched ?? .distantPast) <= next.updatedAt.addingTimeInterval(60) }
        return now.updatedAt < next.updatedAt
    }

    // MARK: PlaybackReporting

    func playbackProgress(media: MediaRef, position: Double, duration: Double) {
        if LiveVodStore.owns(media) { return LiveVodStore.shared.note(media, position: position, duration: duration, stopped: false) }
        record(media: media, position: position, duration: duration, finished: false)
        TrackerHub.shared.playbackProgress(media: media, position: position, duration: duration)
    }

    func playbackEnded(media: MediaRef, position: Double, duration: Double, finished: Bool) {
        if LiveVodStore.owns(media) { return LiveVodStore.shared.note(media, position: finished ? duration : position, duration: duration, stopped: true) }
        let done = finished || (duration > 0 && position / duration >= Self.finishedRatio)
        record(media: media, position: position, duration: duration, finished: done)
        flush()
        StremioAccount.shared.pushLibraryItem(metaId: media.metaId)
        TrackerHub.shared.playbackStopped(media: media, position: position, duration: duration, finished: done)
    }

    private func record(media: MediaRef, position: Double, duration: Double, finished: Bool) {
        guard duration > 0 || finished else { return }
        var e = entries[media.metaId] ?? LibraryEntry(id: media.metaId, type: media.type, name: media.name)
        e.name = media.name
        if let p = media.poster { e.poster = p }
        if let b = media.background { e.background = b }
        e.isAnime = media.isAnime
        e.lastWatched = Date()
        e.hiddenFromContinue = false
        let p = WatchProgress(videoId: media.videoId, position: position, duration: duration, season: media.season,
                              episode: media.episode, episodeTitle: media.episodeTitle, updatedAt: Date())
        if finished {
            e.watched.insert(media.videoId)
            e.positions[media.videoId] = nil
            e.progress = nil
            entries[media.metaId] = e
            queueNext(metaId: media.metaId, after: media.videoId)
        } else {
            e.positions[media.videoId] = p
            e.progress = p
            entries[media.metaId] = e
        }
        scheduleSave()
    }

    /// After finishing an episode, queue the next aired one as "Up next" in Continue Watching.
    private func queueNext(metaId: String, after videoId: String) {
        guard let e = entries[metaId], e.type != "movie" else { return }
        Task {
            guard let meta = await AddonStore.shared.meta(type: e.type, id: metaId),
                  let next = meta.video(after: videoId),
                  var cur = self.entries[metaId], !cur.watched.contains(next.id) else { return }
            // Don't clobber something the user started in the meantime.
            if let p = cur.progress, !p.upNext, p.videoId != videoId { return }
            cur.progress = WatchProgress(videoId: next.id, position: 0, duration: 0, season: next.season,
                                         episode: next.episode, episodeTitle: next.title, updatedAt: Date(), upNext: true)
            self.entries[metaId] = cur
            self.scheduleSave()
        }
    }
}
