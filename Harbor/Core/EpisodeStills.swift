import Foundation

/// Another picture for an episode whose own is missing: api.ani.zip for anime, TVmaze for the rest. Asked only then, once per title.
actor EpisodeStills {
    static let shared = EpisodeStills()

    struct Still: Codable, Sendable {
        /// The anime entry's own count: "1", "2", and "S1" for a special.
        var key: String?
        var season: Int?, episode: Int?, aired: Date?, image: String?
    }
    private var lists: [String: Task<[Still]?, Never>] = [:]

    func url(metaId: String, video: Video) async -> URL? {
        if let named = AnimeEntryLookup.split(video.id) ?? AnimeEntryLookup.split(metaId), ["kitsu", "mal", "anilist", "anidb"].contains(named.source),
           let number = named.episode ?? video.episode,
           let image = await list("\(named.source)_id=\(named.entry)", Self.aniZip).first(where: { $0.key == String(number) })?.image {
            return URL(string: image)
        }
        // "tt123:1:5"
        let parts = (video.imdbStreamId ?? video.id).split(separator: ":")
        let imdb = parts.first.map(String.init) ?? metaId
        guard imdb.hasPrefix("tt"), imdb.dropFirst(2).allSatisfy(\.isNumber) else { return nil }
        let inId = parts.count == 3
        guard let season = inId ? Int(parts[1]) : video.season, let episode = inId ? Int(parts[2]) : video.episode else { return nil }
        for (source, read) in [("tvmaze=\(imdb)", Self.tvMaze), ("imdb_id=\(imdb)", Self.aniZip)] {
            if let image = Self.pick(await list(source, read), season: season, episode: episode, aired: video.releaseDate) { return URL(string: image) }
        }
        return nil
    }

    /// By number when the dates agree, else the only episode that came out then: sources cut long shows into different seasons.
    static func pick(_ stills: [Still], season: Int, episode: Int, aired: Date?) -> String? {
        func apart(_ still: Still) -> TimeInterval? { still.aired.flatMap { day in aired.map { abs(day.timeIntervalSince($0)) } } }
        let numbered = stills.first { still in
            guard still.season == season, still.episode == episode else { return false }
            // Specials are numbered differently everywhere, so theirs must match closely.
            return season == 0 ? (apart(still).map { $0 < 2 * 86_400 } ?? false) : (apart(still).map { $0 < 21 * 86_400 } ?? true)
        }
        if let numbered { return numbered.image }
        guard season > 0 else { return nil }
        let sameDay = stills.filter { ($0.season ?? 0) > 0 && (apart($0).map { $0 <= 86_400 } ?? false) }
        return sameDay.count == 1 ? sameDay[0].image : nil
    }

    private func list(_ source: String, _ read: @escaping @Sendable (String) async throws -> [Still]) async -> [Still] {
        if let task = lists[source] { return await task.value ?? [] }
        let task = Task<[Still]?, Never> {
            let file = "stills-" + source.replacingOccurrences(of: "=", with: "-")
            if let held = AnimeDiskCache.load([Still].self, file, maxAge: 86_400) { return held }
            do {
                let found = try await read(source)
                AnimeDiskCache.save(found, file)
                return found
            } catch HTTPError.status(404) {
                AnimeDiskCache.save([Still](), file)
                return []
            } catch {
                return AnimeDiskCache.load([Still].self, file, maxAge: .infinity)
            }
        }
        lists[source] = task
        let found = await task.value
        // Not reached: the next row asks again.
        if found == nil { lists[source] = nil }
        return found ?? []
    }

    // MARK: Sources

    private static let aniZip: @Sendable (String) async throws -> [Still] = { query in
        struct Answer: Decodable {
            struct Episode: Decodable { var seasonNumber: Int?, episodeNumber: Int?, airDateUtc: String?, airDate: String?, image: String? }
            struct Loose: Decodable {
                var value: Episode?
                init(from decoder: Decoder) throws { value = try? Episode(from: decoder) }
            }
            var episodes: [String: Loose]?
        }
        let answer = try await HTTP.json(Answer.self, "https://api.ani.zip/mappings?\(query)", timeout: 10)
        return (answer.episodes ?? [:]).compactMap { key, loose in
            loose.value.map { Still(key: key, season: $0.seasonNumber, episode: $0.episodeNumber, aired: ($0.airDateUtc ?? $0.airDate).flatMap(DateParsing.parse), image: $0.image) }
        }
    }

    private static let tvMaze: @Sendable (String) async throws -> [Still] = { query in
        struct Show: Decodable { var id: Int }
        struct Episode: Decodable {
            struct Image: Decodable { var original: String?, medium: String? }
            var season: Int?, number: Int?, airstamp: String?, image: Image?
        }
        let imdb = query.replacingOccurrences(of: "tvmaze=", with: "")
        let show = try await HTTP.json(Show.self, "https://api.tvmaze.com/lookup/shows?imdb=\(imdb)", timeout: 10)
        return try await HTTP.json([Episode].self, "https://api.tvmaze.com/shows/\(show.id)/episodes", timeout: 10).map {
            Still(season: $0.season, episode: $0.number, aired: $0.airstamp.flatMap(DateParsing.parse), image: $0.image?.original ?? $0.image?.medium)
        }
    }
}
