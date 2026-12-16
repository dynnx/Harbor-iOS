import Foundation

enum CalendarMedia: String, CaseIterable, Identifiable, Hashable {
    case all, movies, shows, anime
    var id: String { rawValue }
    var title: String {
        switch self { case .all: "All"; case .movies: "Films"; case .shows: "Shows"; case .anime: "Anime" }
    }

    static func isAnime(_ meta: MetaItem) -> Bool {
        if ["kitsu:", "mal:", "anilist:", "anidb:"].contains(where: meta.id.hasPrefix) { return true }
        let genres = (meta.genres ?? []).map { $0.lowercased() }
        return genres.contains("anime") || (genres.contains("animation") && (meta.country ?? "").localizedCaseInsensitiveContains("japan"))
    }
}

/// Where calendar entries come from besides the shows someone follows.
enum CalendarFeed: String, CaseIterable, Identifiable, Hashable {
    /// Saved films with a release day. Always on, like followed shows.
    case library
    case releases, trakt, anticipated, simkl

    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: "My library"
        case .releases: "New releases"
        case .trakt: "My Trakt calendar"
        case .anticipated: "Most anticipated"
        case .simkl: "My Simkl lists"
        }
    }
    @MainActor var isAvailable: Bool {
        switch self {
        case .library, .anticipated: true
        case .releases: AppSettings.shared.hasTMDB
        case .trakt: TraktStore.shared.isConnected
        case .simkl: SimklStore.shared.isConnected
        }
    }
}

@MainActor
enum CalendarFeeds {
    typealias Episode = CalendarModel.Episode

    private static var window: (from: Date, until: Date) {
        let today = Calendar.current.startOfDay(for: Date())
        return (Calendar.current.date(byAdding: .day, value: -CalendarModel.daysBack, to: today) ?? today,
                Calendar.current.date(byAdding: .day, value: CalendarModel.daysAhead + 1, to: today) ?? today)
    }

    /// Midnight here on a "2026-12-16" day. Read as a moment in time it would land on the day before in America.
    private static func day(_ text: String?) -> Date? {
        let parts = (text ?? "").prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func load(_ feed: CalendarFeed) async -> [Episode] {
        let (from, until) = window
        let found: [Episode]
        switch feed {
        case .library:
            found = await films(LibraryStore.shared.watchlist.filter { $0.type == "movie" }.prefix(60).map(\.meta), feed)
        case .releases:
            found = await releases(from, until)
        case .trakt:
            found = dated(await TraktStore.shared.upcoming(from: from, days: CalendarModel.daysBack + CalendarModel.daysAhead), feed)
        case .anticipated:
            found = dated(await TraktStore.anticipated(), feed)
        case .simkl:
            async let watching = try? SimklStore.shared.list("watching")
            async let planned = try? SimklStore.shared.list("plantowatch")
            let metas = (await watching ?? []) + (await planned ?? [])
            async let shows = episodes(Array(metas.filter { $0.type != "movie" }.prefix(40)), feed)
            async let movies = films(Array(metas.filter { $0.type == "movie" }.prefix(40)), feed)
            found = await shows + movies
        }
        return found.filter { $0.date >= from && $0.date < until }
    }

    private static func dated(_ items: [TraktDated], _ feed: CalendarFeed) -> [Episode] {
        items.map { item in
            let tag = item.season.flatMap { s in item.episode.map { "S\(s) · E\($0)" } }
            let media: CalendarMedia = CalendarMedia.isAnime(item.meta) ? .anime : item.meta.type == "movie" ? .movies : .shows
            // Release days come without a time; keep them on their own day here.
            let date = item.season == nil ? day(BrowseDates.iso(item.date)) ?? item.date : item.date
            return Episode(id: "\(feed.rawValue)|\(item.meta.id)|\(tag ?? "")", show: item.meta, tag: tag,
                           title: item.title ?? (item.isPremiere ? "Premiere" : item.meta.type == "movie" ? "In theaters" : ""), date: date, media: media, feed: feed)
        }
    }

    private static func releases(_ from: Date, _ until: Date) async -> [Episode] {
        let key = HomeTMDB.key, start = BrowseDates.iso(from), end = BrowseDates.iso(until)
        guard !key.isEmpty else { return [] }
        func rows(_ kind: String, _ page: Int) async -> [[String: Any]] {
            let date = kind == "movie" ? "primary_release_date" : "first_air_date"
            var query = ["\(date).gte": start, "\(date).lte": end, "sort_by": "popularity.desc", "include_adult": "false", "page": String(page)]
            if kind == "movie" { query["with_runtime.gte"] = "30" }
            return ((try? await TMDB.get("/discover/\(kind)", query, key: key))?["results"] as? [[String: Any]]) ?? []
        }
        var out: [Episode] = []
        for kind in ["movie", "tv"] {
            for page in 1...3 {
                for row in await rows(kind, page) {
                    guard let date = day((row["release_date"] ?? row["first_air_date"]) as? String), let meta = TMDB.item(from: row, fallbackType: kind) else { continue }
                    let japanese = row["original_language"] as? String == "ja" && (row["genre_ids"] as? [Int] ?? []).contains(16)
                    out.append(Episode(id: "releases|\(meta.id)|\(kind)", show: meta, tag: nil, title: kind == "tv" ? "Premiere" : "In theaters", date: date,
                                       media: japanese ? .anime : kind == "tv" ? .shows : .movies, feed: .releases))
                }
            }
        }
        return out
    }

    /// Full records for some titles, a few at a time.
    private static func records(_ metas: [MetaItem]) async -> [(MetaItem, MetaItem)] {
        var out: [(MetaItem, MetaItem)] = []
        for start in stride(from: 0, to: metas.count, by: 6) {
            await withTaskGroup(of: (MetaItem, MetaItem?).self) { group in
                for meta in metas[start..<min(start + 6, metas.count)] {
                    group.addTask { (meta, await AddonStore.shared.meta(type: meta.type, id: meta.imdb ?? meta.id)) }
                }
                for await (meta, full) in group { if let full { out.append((meta, full)) } }
            }
        }
        return out
    }

    private static func films(_ metas: [MetaItem], _ feed: CalendarFeed) async -> [Episode] {
        // A film from an earlier year has nothing to say here and costs a lookup.
        let year = Calendar.current.component(.year, from: Date())
        return await records(metas.filter { ($0.yearInt ?? year) >= year - 1 }).compactMap { meta, full in
            day(full.released).map {
                Episode(id: "\(feed.rawValue)|\(meta.id)", show: meta, tag: nil, title: "Release", date: $0,
                        media: CalendarMedia.isAnime(full) ? .anime : .movies, feed: feed)
            }
        }
    }

    private static func episodes(_ metas: [MetaItem], _ feed: CalendarFeed) async -> [Episode] {
        await records(metas).flatMap { meta, full in
            (full.videos ?? []).compactMap { video in
                video.releaseDate.map {
                    Episode(id: "\(feed.rawValue)|\(video.id)", show: meta, tag: video.episodeTag, title: video.displayTitle, date: $0, videoId: video.id,
                            media: CalendarMedia.isAnime(full) ? .anime : .shows, feed: feed)
                }
            }
        }
    }
}
