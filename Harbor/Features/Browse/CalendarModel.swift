import Foundation
import Observation

/// Upcoming and recently aired episodes for followed series. Shared so the result survives tab switches.
@MainActor
@Observable
final class CalendarModel {
    private(set) static var shared = CalendarModel()
    static func useActiveProfile() { shared = CalendarModel() }

    struct Episode: Identifiable, Hashable {
        let id: String
        /// The followed show, as a navigable `MetaItem`.
        let show: MetaItem
        let tag: String?
        let title: String
        let date: Date
        var videoId = ""
        var media = CalendarMedia.shows
        var feed = CalendarFeed.library
        var hasAired: Bool { date <= Date() }
        /// "S2 · E5: Title"
        var label: String { [tag, title.nilIfEmpty].compactMap { $0 }.joined(separator: ": ") }
    }

    struct Day: Identifiable {
        /// Start of the day in the user's calendar.
        let date: Date
        var episodes: [Episode]
        var id: Date { date }
    }

    enum State: Equatable { case idle, loading, loaded, failed }

    static let maxShows = 40
    static let daysBack = 14
    static let daysAhead = 60
    private static let lifetime: TimeInterval = 30 * 60
    private static let concurrency = 6

    /// Followed shows. Reminders are made from these.
    private(set) var days: [Day] = []
    /// What the other feeds brought: releases, Trakt, Simkl and saved films.
    private(set) var extras: [CalendarFeed: [Episode]] = [:]
    private(set) var loadingFeeds: Set<CalendarFeed> = []
    @ObservationIgnored private var extrasLoadedAt: [CalendarFeed: Date] = [:]
    @ObservationIgnored private let space = ProfileSpace.current
    /// Feeds shown beside the library. None until someone picks them.
    var feeds: Set<CalendarFeed> { didSet { space.defaults.set(feeds.map(\.rawValue).sorted(), forKey: "calendar.feeds") } }
    var weekStartsMonday: Bool { didSet { space.defaults.set(weekStartsMonday, forKey: "calendar.weekStartsMonday") } }
    private(set) var state: State = .idle
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var loadedKey = ""
    @ObservationIgnored private var isLoading = false

    private init() {
        let d = ProfileSpace.current.defaults
        feeds = Set((d.stringArray(forKey: "calendar.feeds") ?? []).compactMap(CalendarFeed.init))
        weekStartsMonday = d.object(forKey: "calendar.weekStartsMonday") as? Bool ?? (Calendar.current.firstWeekday == 2)
    }

    /// The feeds that can be picked right now.
    var availableFeeds: [CalendarFeed] { CalendarFeed.allCases.filter { $0 != .library && $0.isAvailable } }

    /// Everything picked, one entry a title or episode, narrowed to one kind.
    func shown(_ media: CalendarMedia) -> [Day] {
        let calendar = Calendar.current
        var byDay: [Date: [Episode]] = [:], seen = Set<String>()
        func add(_ e: Episode) {
            guard media == .all || e.media == media else { return }
            let key = "\(DiscoverySources.nameKey(e.show.name))|\(e.tag ?? "")"
            guard seen.insert(key).inserted else { return }
            byDay[calendar.startOfDay(for: e.date), default: []].append(e)
        }
        days.flatMap(\.episodes).forEach(add)
        for feed in CalendarFeed.allCases where feed == .library || feeds.contains(feed) { extras[feed]?.forEach(add) }
        return byDay.keys.sorted().map { day in
            Day(date: day, episodes: byDay[day, default: []].sorted { ($0.date, $0.show.name, $0.label) < ($1.date, $1.show.name, $1.label) })
        }
    }

    /// Saved films and every picked feed, each at most twice an hour.
    func loadFeeds(force: Bool = false) async {
        let wanted = [CalendarFeed.library] + availableFeeds.filter(feeds.contains)
        await withTaskGroup(of: (CalendarFeed, [Episode]).self) { group in
            for feed in wanted where !loadingFeeds.contains(feed) {
                if !force, let at = extrasLoadedAt[feed], Date().timeIntervalSince(at) < Self.lifetime { continue }
                loadingFeeds.insert(feed)
                group.addTask { (feed, await CalendarFeeds.load(feed)) }
            }
            for await (feed, episodes) in group {
                loadingFeeds.remove(feed)
                if !episodes.isEmpty || extras[feed] == nil { extras[feed] = episodes }
                if !episodes.isEmpty { extrasLoadedAt[feed] = Date() }
            }
        }
    }

    /// Identifies the set of shows the calendar is built from.
    static func followKey(_ shows: [LibraryEntry]) -> String {
        shows.prefix(maxShows).map(\.id).sorted().joined(separator: ",")
    }

    /// The day the list should open on: today if it has episodes, else the next day that does, else the last one.
    var focusDay: Date? {
        let today = Calendar.current.startOfDay(for: Date())
        return days.first { $0.date >= today }?.date ?? days.last?.date
    }

    func load(force: Bool = false) async {
        let shows = Array(LibraryStore.shared.followedSeries.prefix(Self.maxShows))
        let key = Self.followKey(shows)
        let fresh = loadedAt.map { Date().timeIntervalSince($0) < Self.lifetime } ?? false
        if !force, fresh, key == loadedKey, state == .loaded { return }
        guard !isLoading else { return }
        guard !shows.isEmpty else {
            days = []; state = .loaded; loadedKey = key; loadedAt = Date()
            NotificationsStore.shared.reschedule()
            return
        }
        isLoading = true
        defer { isLoading = false }
        if days.isEmpty { state = .loading }

        // Metas cached by the addon store have no expiry, so bypass them once our own copy has gone stale.
        let refresh = force || loadedAt != nil
        var metas: [(LibraryEntry, MetaItem)] = []
        await withTaskGroup(of: (LibraryEntry, MetaItem?).self) { group in
            var iterator = shows.makeIterator()
            var started = 0
            while started < Self.concurrency, let entry = iterator.next() {
                started += 1
                group.addTask { (entry, await AddonStore.shared.meta(type: entry.type, id: entry.id, forceRefresh: refresh)) }
            }
            for await (entry, meta) in group {
                if let meta { metas.append((entry, meta)) }
                if !Task.isCancelled, let next = iterator.next() {
                    group.addTask { (next, await AddonStore.shared.meta(type: next.type, id: next.id, forceRefresh: refresh)) }
                }
            }
        }
        guard !Task.isCancelled else {
            if state == .loading { state = .idle }
            return
        }
        if metas.isEmpty {
            // Every lookup failed (most likely offline). Keep whatever we had.
            if days.isEmpty { state = .failed }
            return
        }
        days = Self.build(metas)
        state = .loaded
        loadedKey = key
        loadedAt = Date()
        // New-episode reminders follow the calendar's data.
        NotificationsStore.shared.reschedule()
    }

    private static func build(_ metas: [(LibraryEntry, MetaItem)]) -> [Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let from = calendar.date(byAdding: .day, value: -daysBack, to: today),
              let until = calendar.date(byAdding: .day, value: daysAhead + 1, to: today) else { return [] }

        var byDay: [Date: [Episode]] = [:]
        for (entry, meta) in metas {
            var show = entry.meta
            if show.poster == nil { show.poster = meta.poster }
            if show.name.isEmpty { show.name = meta.name }
            var seen = Set<String>()
            for video in meta.videos ?? [] {
                guard let date = video.releaseDate, date >= from, date < until, seen.insert(video.id).inserted else { continue }
                let episode = Episode(id: entry.id + "|" + video.id, show: show, tag: video.episodeTag,
                                      title: video.displayTitle, date: date, videoId: video.id,
                                      media: entry.isAnime || entry.type == "anime" || CalendarMedia.isAnime(meta) ? .anime : .shows)
                byDay[calendar.startOfDay(for: date), default: []].append(episode)
            }
        }
        return byDay.keys.sorted().map { day in
            Day(date: day, episodes: byDay[day, default: []].sorted {
                ($0.date, $0.show.name, $0.label) < ($1.date, $1.show.name, $1.label)
            })
        }
    }
}
