import Foundation
import Observation

// MARK: - Models

struct LiveVodMovie: Codable, Hashable, Identifiable, Sendable {
    /// "vod:<channel id>" (the id upstream gives playlist movies).
    var id: String
    var playlistID: String
    var title: String
    var year: Int?
    var poster: String?
    var category: String?
    /// Address of an entry from an M3U playlist. Empty for Xtream titles: built when played, so the password never reaches disk.
    var url: String
    var container: String?
    /// 0…10
    var rating: Double?
    var added: Date?
    /// Xtream stream id, for `get_vod_info`.
    var xtreamID: String?

    var posterURL: URL? { poster.flatMap { URL(string: $0) } }
}

struct LiveVodEpisode: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var season: Int
    var episode: Int
    var title: String
    var url: String
    /// Xtream only.
    var xtreamID: String?
    var container: String?
    var image: String?
    var durationSeconds: Int?
    var plot: String?

    var imageURL: URL? { image.flatMap { URL(string: $0) } }
}

struct LiveVodSeries: Codable, Hashable, Identifiable, Sendable {
    /// "vod:series:<playlistID>:<xtream series id | title slug>".
    var id: String
    var playlistID: String
    var title: String
    var poster: String?
    var backdrop: String?
    var category: String?
    var plot: String?
    /// 0…10
    var rating: Double?
    var year: Int?
    var genre: String?
    var cast: String?
    /// Xtream series id; its episodes are fetched on demand with `LiveVodStore.episodes(for:)`.
    var xtreamID: String?
    /// Episodes found in an M3U playlist. Empty for Xtream series until loaded.
    var episodes: [LiveVodEpisode] = []
    var seasons: [Int] = []

    var posterURL: URL? { poster.flatMap { URL(string: $0) } }
}

/// Detail of one Xtream movie (`get_vod_info`).
struct LiveVodMovieDetail: Hashable, Sendable {
    var plot: String?
    var genre: String?
    var cast: String?
    var director: String?
    var rating: Double?
    var releaseDate: String?
    var durationSeconds: Int?
    var backdrop: String?
    var youtubeTrailer: String?
    var tmdbID: Int?
}

struct LiveVodLibrary: Codable, Sendable {
    var movies: [LiveVodMovie] = []
    var series: [LiveVodSeries] = []
    var fetchedAt: Date?
    var signature = ""

    var isEmpty: Bool { movies.isEmpty && series.isEmpty }
    var movieCategories: [String] { Self.categories(movies.map(\.category)) }
    var seriesCategories: [String] { Self.categories(series.map(\.category)) }

    func movies(inCategory category: String?) -> [LiveVodMovie] {
        guard let category else { return movies }
        return movies.filter { $0.category == category }
    }

    func series(inCategory category: String?) -> [LiveVodSeries] {
        guard let category else { return series }
        return series.filter { $0.category == category }
    }

    private static func categories(_ values: [String?]) -> [String] {
        Set(values.compactMap { $0?.nilIfEmpty }).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

// MARK: - Building

enum LiveVodBuilder {
    /// Movies and series found among an M3U playlist's non-live entries: movies deduplicated by title and year,
    /// episodes grouped into shows by the title in front of "S01E02".
    static func library(fromEntries entries: [LiveChannel], playlistID: String) -> LiveVodLibrary {
        var movies: [LiveVodMovie] = []
        var movieKeys = Set<String>()
        var series: [String: LiveVodSeries] = [:]
        var seriesOrder: [String] = []
        for entry in entries {
            switch LiveClassifier.classify(entry) {
            case .live: continue
            case .movie:
                let title = LiveVodTitle.clean(entry.name), year = LiveVodTitle.year(in: entry.name)
                guard movieKeys.insert("\(LiveVodTitle.slug(title))|\(year.map(String.init) ?? "")").inserted else { continue }
                movies.append(LiveVodMovie(id: "vod:\(entry.id)", playlistID: playlistID, title: title, year: year, poster: entry.logo,
                                           category: entry.group, url: entry.url, rating: nil, added: nil, xtreamID: nil))
            case .series:
                let show = LiveVodTitle.showTitle(fromEpisode: entry.name)
                let key = LiveVodTitle.slug(show)
                if series[key] == nil {
                    series[key] = LiveVodSeries(id: "vod:series:\(playlistID):\(key)", playlistID: playlistID, title: show,
                                                poster: entry.logo, category: entry.group)
                    seriesOrder.append(key)
                }
                if series[key]?.poster == nil { series[key]?.poster = entry.logo }
                let numbers = LiveVodTitle.seasonEpisode(entry.name)
                series[key]?.episodes.append(LiveVodEpisode(
                    id: "vod:\(entry.id)", season: numbers?.season ?? 1, episode: numbers?.episode ?? 0, title: LiveVodTitle.clean(entry.name),
                    url: entry.url, image: entry.logo, durationSeconds: entry.duration, plot: nil))
            }
        }
        var shows = seriesOrder.compactMap { series[$0] }
        for index in shows.indices {
            shows[index].episodes = ordered(shows[index].episodes)
            shows[index].seasons = Array(Set(shows[index].episodes.map(\.season))).sorted()
        }
        return LiveVodLibrary(movies: sortedByTitle(movies, \.title), series: sortedByTitle(shows, \.title), fetchedAt: Date())
    }

    /// Episodes without a number get one from their address order; then season, episode.
    static func ordered(_ episodes: [LiveVodEpisode]) -> [LiveVodEpisode] {
        var episodes = episodes
        let unnumbered = episodes.indices.filter { episodes[$0].episode == 0 }.sorted { episodes[$0].url < episodes[$1].url }
        for (offset, index) in unnumbered.enumerated() { episodes[index].episode = offset + 1 }
        return episodes.sorted { $0.season != $1.season ? $0.season < $1.season : $0.episode < $1.episode }
    }

    static func sortedByTitle<T>(_ items: [T], _ title: KeyPath<T, String>) -> [T] {
        items.sorted { $0[keyPath: title].localizedCompare($1[keyPath: title]) == .orderedAscending }
    }

    // MARK: Xtream rows

    /// Category id to name.
    static func names(_ rows: [[String: Any]]) -> [String: String] {
        var out: [String: String] = [:]
        for row in rows {
            if let id = XtreamClient.string(row["category_id"]), let name = XtreamClient.string(row["category_name"])?.nilIfEmpty { out[id] = name }
        }
        return out
    }

    private static func rating(_ row: [String: Any]) -> Double? {
        if let value = XtreamClient.double(row["rating"]), value > 0 { return min(10, value) }
        if let five = XtreamClient.double(row["rating_5based"]), five > 0 { return min(10, five * 2) }
        return nil
    }

    static func movies(_ rows: [[String: Any]], categories: [String: String], playlistID: String) -> [LiveVodMovie] {
        var seen = Set<String>()
        var out: [LiveVodMovie] = []
        out.reserveCapacity(rows.count)
        for row in rows {
            guard let streamID = XtreamClient.string(row["stream_id"]) else { continue }
            let raw = XtreamClient.decodeBase64(XtreamClient.string(row["name"]) ?? "")
            let name = raw.isEmpty ? "Movie \(streamID)" : raw
            let title = LiveVodTitle.clean(name), year = LiveVodTitle.year(in: name) ?? XtreamClient.int(row["year"])
            guard seen.insert("\(LiveVodTitle.slug(title))|\(year.map(String.init) ?? "")").inserted else { continue }
            out.append(LiveVodMovie(
                id: "vod:\(playlistID)::xtvod::\(streamID)", playlistID: playlistID, title: title, year: year,
                poster: XtreamClient.firstString(row["stream_icon"]), category: XtreamClient.string(row["category_id"]).flatMap { categories[$0] },
                url: "", container: XtreamClient.string(row["container_extension"]),
                rating: rating(row), added: XtreamClient.double(row["added"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil },
                xtreamID: streamID))
        }
        return sortedByTitle(out, \.title)
    }

    static func series(_ rows: [[String: Any]], categories: [String: String], playlistID: String) -> [LiveVodSeries] {
        var seen = Set<String>()
        var out: [LiveVodSeries] = []
        out.reserveCapacity(rows.count)
        for row in rows {
            guard let seriesID = XtreamClient.string(row["series_id"]), seen.insert(seriesID).inserted else { continue }
            let raw = XtreamClient.decodeBase64(XtreamClient.string(row["name"]) ?? "")
            let name = raw.isEmpty ? "Series \(seriesID)" : raw
            let release = XtreamClient.string(row["releaseDate"]) ?? XtreamClient.string(row["release_date"]) ?? XtreamClient.string(row["year"])
            out.append(LiveVodSeries(
                id: "vod:series:\(playlistID):\(seriesID)", playlistID: playlistID, title: LiveVodTitle.showTitle(fromEpisode: name),
                poster: XtreamClient.firstString(row["cover"]), backdrop: XtreamClient.firstString(row["backdrop_path"]),
                category: XtreamClient.string(row["category_id"]).flatMap { categories[$0] },
                plot: XtreamClient.string(row["plot"])?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, rating: rating(row),
                year: release.flatMap { LiveVodTitle.year(in: $0) } ?? LiveVodTitle.year(in: name),
                genre: XtreamClient.string(row["genre"])?.nilIfEmpty, cast: XtreamClient.string(row["cast"])?.nilIfEmpty, xtreamID: seriesID))
        }
        return sortedByTitle(out, \.title)
    }

    /// Episodes from a `get_series_info` answer. `episodes` is keyed by season on most panels and a nested array on some.
    static func episodes(_ info: [String: Any], series: LiveVodSeries) -> [LiveVodEpisode] {
        var seasons: [(String, [Any])] = []
        if let keyed = info["episodes"] as? [String: Any] {
            seasons = keyed.compactMap { key, value in (value as? [Any]).map { (key, $0) } }
        } else if let nested = info["episodes"] as? [Any] {
            seasons = nested.enumerated().compactMap { index, value in (value as? [Any]).map { (String(index + 1), $0) } }
        }
        var out: [LiveVodEpisode] = []
        for (seasonKey, list) in seasons {
            for case let row as [String: Any] in list {
                guard let episodeID = XtreamClient.string(row["id"]) else { continue }
                let detail = row["info"] as? [String: Any]
                let season = XtreamClient.int(row["season"]).flatMap { $0 > 0 ? $0 : nil } ?? Int(seasonKey).flatMap { $0 > 0 ? $0 : nil } ?? 1
                let number = XtreamClient.int(row["episode_num"]) ?? 0
                out.append(LiveVodEpisode(
                    id: "\(series.playlistID)::xtep::\(episodeID)", season: season, episode: number,
                    title: XtreamClient.string(row["title"])?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? "\(series.title) S\(season)E\(number)",
                    url: "", xtreamID: episodeID, container: XtreamClient.string(row["container_extension"]),
                    image: XtreamClient.firstString(detail?["movie_image"]) ?? series.poster,
                    durationSeconds: XtreamClient.int(detail?["duration_secs"]).flatMap { $0 > 0 ? $0 : nil },
                    plot: XtreamClient.string(detail?["plot"])?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty))
            }
        }
        return ordered(out)
    }

    static func movieDetail(_ raw: [String: Any]) -> LiveVodMovieDetail {
        let info = raw["info"] as? [String: Any] ?? [:]
        func text(_ key: String) -> String? { XtreamClient.string(info[key])?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        return LiveVodMovieDetail(
            plot: text("plot") ?? text("description"), genre: text("genre"), cast: text("cast") ?? text("actors"), director: text("director"),
            rating: XtreamClient.double(info["rating"]).flatMap { $0 > 0 ? min(10, $0) : nil }, releaseDate: text("releasedate") ?? text("release_date"),
            durationSeconds: XtreamClient.int(info["duration_secs"]).flatMap { $0 > 0 ? $0 : nil },
            backdrop: XtreamClient.firstString(info["backdrop_path"]), youtubeTrailer: text("youtube_trailer"), tmdbID: XtreamClient.int(info["tmdb_id"]))
    }
}

// MARK: - Store

/// Movies and series a playlist offers: fetched through the Xtream API for Xtream accounts, or picked out of the
/// playlist's own entries for M3U playlists that mix VOD in. Cached on disk for six hours like channels.
@MainActor
@Observable
final class LiveVodStore {
    static let shared = LiveVodStore()

    enum State: Equatable { case idle, loading, ready, failed(String) }

    private static let maxAge: TimeInterval = 6 * 3600
    private nonisolated static func file(_ id: String) -> String { "livetv-vod-\(id).json" }

    private(set) var libraries: [String: LiveVodLibrary] = [:]
    private(set) var states: [String: State] = [:]

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var episodeCache: [String: [LiveVodEpisode]] = [:]
    @ObservationIgnored private var detailCache: [String: LiveVodMovieDetail] = [:]

    private init() {}

    func library(for playlistID: String) -> LiveVodLibrary? { libraries[playlistID] }
    func state(of playlistID: String) -> State { states[playlistID] ?? .idle }

    /// Load the library of a playlist. A cached copy shows at once; it is refetched when older than six hours or when `force`.
    func load(_ playlist: LivePlaylist, force: Bool = false) async {
        let id = playlist.id
        if let running = tasks[id] {
            if !force { await running.value; return }
            running.cancel()
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.run(playlist, force: force)
        }
        tasks[id] = task
        await task.value
        if tasks[id] == task { tasks[id] = nil }
    }

    private func run(_ playlist: LivePlaylist, force: Bool) async {
        let id = playlist.id
        guard playlist.hasChannels else { return }
        guard let credentials = LiveTVStore.shared.credentials(for: id) else {
            // M3U: classify the playlist's own non-live entries.
            let entries = (LiveTVStore.shared.loadedChannels(id) ?? []).filter { !LiveClassifier.isLive($0) }
            let library = await Task.detached(priority: .userInitiated) { LiveVodBuilder.library(fromEntries: entries, playlistID: id) }.value
            guard !Task.isCancelled else { return }
            libraries[id] = library
            states[id] = .ready
            return
        }

        let signature = "\(credentials.base)|\(credentials.username)"
        if let current = libraries[id], current.signature != signature { libraries[id] = nil }
        if libraries[id] == nil, !force {
            let restored = await Task.detached(priority: .userInitiated) { () -> LiveVodLibrary? in
                guard let library = Storage.load(LiveVodLibrary.self, from: Self.file(id)), library.signature == signature else { return nil }
                return library
            }.value
            guard !Task.isCancelled else { return }
            if let restored { libraries[id] = restored; states[id] = .ready }
        }
        if !force, let fetched = libraries[id]?.fetchedAt, Date().timeIntervalSince(fetched) < Self.maxAge { return }

        let hadLibrary = libraries[id] != nil
        if !hadLibrary { states[id] = .loading }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<LiveVodLibrary, Error> in
            // Movies and series load side by side; one failing does not lose the other.
            async let movieTask: Result<[LiveVodMovie], Error> = {
                do {
                    async let categories = XtreamClient.rows(credentials, "get_vod_categories")
                    async let rows = XtreamClient.rows(credentials, "get_vod_streams")
                    let names = LiveVodBuilder.names(try await categories)
                    return .success(LiveVodBuilder.movies(try await rows, categories: names, playlistID: id))
                } catch { return .failure(error) }
            }()
            async let seriesTask: Result<[LiveVodSeries], Error> = {
                do {
                    async let categories = XtreamClient.rows(credentials, "get_series_categories")
                    async let rows = XtreamClient.rows(credentials, "get_series")
                    let names = LiveVodBuilder.names(try await categories)
                    return .success(LiveVodBuilder.series(try await rows, categories: names, playlistID: id))
                } catch { return .failure(error) }
            }()
            let (movies, series) = await (movieTask, seriesTask)
            if case .failure(let movieError) = movies, case .failure = series { return .failure(movieError) }
            var library = LiveVodLibrary(signature: signature)
            library.movies = (try? movies.get()) ?? []
            library.series = (try? series.get()) ?? []
            // Only a complete fetch is stamped (and so trusted for six hours); a partial one is retried next time.
            if case .success = movies, case .success = series {
                library.fetchedAt = Date()
                Storage.save(library, to: Self.file(id))
            }
            return .success(library)
        }.value

        guard !Task.isCancelled else { return }
        switch result {
        case .success(var library):
            // Keep the cached half when only one half failed this time.
            if let previous = libraries[id] {
                if library.movies.isEmpty { library.movies = previous.movies }
                if library.series.isEmpty { library.series = previous.series }
            }
            libraries[id] = library
            states[id] = .ready
        case .failure(let error):
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            states[id] = hadLibrary ? .ready : .failed(LiveTVError.wrap(error).errorDescription ?? "The library could not be loaded.")
        }
    }

    /// Episodes of a series, in play order. Xtream series fetch `get_series_info` once per session.
    func episodes(for series: LiveVodSeries) async throws -> [LiveVodEpisode] {
        if !series.episodes.isEmpty { return series.episodes }
        if let cached = episodeCache[series.id] { return cached }
        guard let seriesID = series.xtreamID, let credentials = LiveTVStore.shared.credentials(for: series.playlistID) else { return [] }
        let episodes = try await Task.detached(priority: .userInitiated) {
            LiveVodBuilder.episodes(try await XtreamClient.record(credentials, "get_series_info", "series_id", seriesID), series: series)
        }.value
        episodeCache[series.id] = episodes
        return episodes
    }

    /// Plot, cast, runtime and backdrop of an Xtream movie. Nil for movies that came from an M3U playlist.
    func detail(for movie: LiveVodMovie) async throws -> LiveVodMovieDetail? {
        if let cached = detailCache[movie.id] { return cached }
        guard let streamID = movie.xtreamID, let credentials = LiveTVStore.shared.credentials(for: movie.playlistID) else { return nil }
        let detail = try await Task.detached(priority: .userInitiated) {
            LiveVodBuilder.movieDetail(try await XtreamClient.record(credentials, "get_vod_info", "vod_id", streamID))
        }.value
        detailCache[movie.id] = detail
        return detail
    }

    // MARK: Playback

    /// Where titles were left, in seconds. They stay out of the library, which only knows titles from addons.
    private(set) var positions: [String: Double] = Storage.load([String: Double].self, from: "livetv-vod-positions.json") ?? [:]

    static func owns(_ media: MediaRef) -> Bool { media.metaId.hasPrefix("vod:") }

    func note(_ media: MediaRef, position: Double, duration: Double, stopped: Bool) {
        guard duration > 0 else { return }
        let old = positions[media.videoId]
        let new = position < 30 || position / duration > 0.93 ? nil : position
        guard stopped || abs((new ?? 0) - (old ?? 0)) > 20 else { return }
        positions[media.videoId] = new
        Storage.save(positions, to: "livetv-vod-positions.json")
    }

    private func position(_ id: String) -> Double? { positions[id] }

    private func address(_ url: String, id: String?, container: String?, episode: Bool, playlistID: String) -> URL? {
        if !url.isEmpty { return URL(string: url) ?? url.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:)) }
        guard let id, let credentials = LiveTVStore.shared.credentials(for: playlistID) else { return nil }
        return XtreamClient.titleURL(credentials, episode: episode, id: id, container: container)
    }

    private func headers(_ playlistID: String) -> [String: String] {
        guard let playlist = LiveTVStore.shared.playlist(playlistID) else { return [:] }
        var out: [String: String] = [:]
        out["User-Agent"] = playlist.userAgent
        out["Referer"] = playlist.referrer
        return out
    }

    func request(for movie: LiveVodMovie) -> PlaybackRequest? {
        guard let url = address(movie.url, id: movie.xtreamID, container: movie.container, episode: false, playlistID: movie.playlistID) else { return nil }
        return PlaybackRequest(url: url, headers: headers(movie.playlistID), title: movie.title, artwork: movie.posterURL, resumeAt: position(movie.id),
                               media: MediaRef(metaId: movie.id, type: "movie", videoId: movie.id, name: movie.title, poster: movie.poster))
    }

    /// An episode, with the ones after it lined up for autoplay.
    func request(for episode: LiveVodEpisode, in series: LiveVodSeries, episodes: [LiveVodEpisode]) -> PlaybackRequest? {
        guard let url = address(episode.url, id: episode.xtreamID, container: episode.container, episode: true, playlistID: series.playlistID) else { return nil }
        var request = PlaybackRequest(url: url, headers: headers(series.playlistID), title: series.title,
                                      subtitle: "S\(episode.season) \u{00B7} E\(episode.episode) \u{2014} \(episode.title)",
                                      artwork: series.backdrop.flatMap(URL.init(string:)) ?? episode.imageURL, resumeAt: position(episode.id),
                                      media: MediaRef(metaId: series.id, type: "series", videoId: episode.id, name: series.title, poster: series.poster,
                                                    background: series.backdrop, season: episode.season, episode: episode.episode, episodeTitle: episode.title))
        if let index = episodes.firstIndex(of: episode), index + 1 < episodes.count {
            let next = episodes[index + 1]
            request.nextEpisode = { await LiveVodStore.shared.request(for: next, in: series, episodes: episodes) }
        }
        return request
    }

    func clear(_ playlistID: String) {
        tasks[playlistID]?.cancel()
        tasks[playlistID] = nil
        libraries[playlistID] = nil
        states[playlistID] = nil
        let prefix = "vod:series:\(playlistID):"
        episodeCache = episodeCache.filter { !$0.key.hasPrefix(prefix) }
        detailCache = detailCache.filter { !$0.key.hasPrefix("vod:\(playlistID)::") }
        Storage.remove(Self.file(playlistID))
    }
}
