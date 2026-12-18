import Foundation

/// Finds which anime entry a title is: the ids, names and numbers anime extensions search by. Read from api.ani.zip and Kitsu.
actor AnimeEntryLookup {
    static let shared = AnimeEntryLookup()

    /// One api.ani.zip record: an entry's ids, and what each of its episodes is called elsewhere.
    struct Record: Codable, Sendable {
        struct Episode: Codable, Sendable {
            var season: Int?, episode: Int?, absolute: Int?, anidb: Int?
            enum CodingKeys: String, CodingKey { case season = "seasonNumber", episode = "episodeNumber", absolute = "absoluteEpisodeNumber", anidb = "anidbEid" }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                season = c.number(.season); episode = c.number(.episode); absolute = c.number(.absolute); anidb = c.number(.anidb)
            }
        }
        struct IDs: Codable, Sendable {
            var anilist: Int?, kitsu: Int?, mal: Int?, anidb: Int?, tmdb: Int?, imdb: String?
            enum CodingKeys: String, CodingKey { case anilist = "anilist_id", kitsu = "kitsu_id", mal = "mal_id", anidb = "anidb_id", tmdb = "themoviedb_id", imdb = "imdb_id" }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                func id(_ key: CodingKeys) -> Int? { c.number(key).flatMap { $0 > 0 ? $0 : nil } }
                anilist = id(.anilist); kitsu = id(.kitsu); mal = id(.mal); anidb = id(.anidb); tmdb = id(.tmdb)
                imdb = (try? c.decode(String.self, forKey: .imdb))?.nilIfEmpty
            }
        }
        var titles: [String: String]
        /// By the entry's own count: "1", "2", and "S1" for a special.
        var episodes: [String: Episode]
        var mappings: IDs?
        enum CodingKeys: String, CodingKey { case titles, episodes, mappings }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            titles = ((try? c.decode([String: String?].self, forKey: .titles)) ?? [:]).compactMapValues { $0 }
            episodes = (try? c.decode([String: Episode].self, forKey: .episodes)) ?? [:]
            mappings = try? c.decode(IDs.self, forKey: .mappings)
        }
    }

    /// A Kitsu entry.
    struct About: Codable, Sendable {
        var canonicalTitle: String?, titles: [String: String?]?, abbreviatedTitles: [String?]?
        var subtype: String?, status: String?, startDate: String?, ageRating: String?, episodeCount: Int?
        func title(_ keys: String...) -> String? { keys.lazy.compactMap { self.titles?[$0] ?? nil }.first { !$0.isEmpty } }
    }
    private struct Answer: Decodable { struct Item: Decodable { var attributes: About }; var data: Item }

    private func read<T: Codable>(_ type: T.Type, _ name: String, _ address: String, _ parse: @Sendable (Data) throws -> T) async -> T? {
        if let held = AnimeDiskCache.load(T.self, name, maxAge: 86_400) { return held }
        guard let url = URL(string: address), let data = try? await HTTP.data(url, timeout: 6), let value = try? parse(data) else {
            // Old names and numbers are better than none.
            return AnimeDiskCache.load(T.self, name, maxAge: .infinity)
        }
        AnimeDiskCache.save(value, name)
        return value
    }
    private func record(_ kind: String, _ id: String) async -> Record? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return await read(Record.self, "entry-\(kind)-\(id)", "https://api.ani.zip/mappings?\(kind)_id=\(id)") { try JSONDecoder().decode(Record.self, from: $0) }
    }
    private func about(_ kitsu: Int) async -> About? {
        await read(About.self, "kitsu-\(kitsu)", "https://kitsu.io/api/edge/anime/\(kitsu)") { try JSONDecoder().decode(Answer.self, from: $0).data.attributes }
    }

    /// "kitsu:7442:3" → ("kitsu", 7442, 3)
    static func split(_ id: String) -> (source: String, entry: Int, episode: Int?)? {
        let p = id.split(separator: ":")
        guard AddonStore.isAnimeId(id), p.count > 1, let entry = Int(p[1]) else { return nil }
        return (String(p[0]), entry, p.count > 2 ? Int(p[p.count - 1]) : nil)
    }

    /// `known` with the anime entry in it, or as it was when the entry isn't certain: a wrong one would play another season.
    func fill(_ known: ForeignRequest, _ title: ForeignStreams.Title) async -> ForeignRequest {
        var r = known
        var entry: Int?, number = title.video?.episode ?? 1, record: Record?, episode: Record.Episode?
        let named = (title.ids + [title.meta.id]).lazy.compactMap(Self.split).first
        if let named {
            if let n = named.episode { number = n }
            switch named.source {
            case "kitsu": entry = named.entry
            case "mal": entry = await AnimeKitsuMap.shared.kitsuIDs("myanimelist", [named.entry])[named.entry]
            case "anilist": entry = await AnimeKitsuMap.shared.kitsuIDs("anilist", [named.entry])[named.entry]
            default:
                record = await self.record("anidb", String(named.entry))
                entry = record?.mappings?.kitsu
            }
            guard let entry else { return known }
            if record == nil { record = await self.record("kitsu", String(entry)) }
            episode = record?.episodes[String(number)]
        } else {
            if let imdb = r.imdbId { record = await self.record("imdb", imdb) } else if r.isSeries, let tmdb = r.tmdbId { record = await self.record("themoviedb", String(tmdb)) }
            entry = record?.mappings?.kitsu
            if r.isSeries {
                // The record is one season's entry; only an episode it names itself is certain.
                guard let s = r.season, let e = r.episode,
                      let hit = record?.episodes.first(where: { Int($0.key) != nil && $0.value.season == s && $0.value.episode == e }) else { return known }
                number = Int(hit.key) ?? e
                episode = hit.value
            }
        }
        guard let entry else { return known }
        let about = await about(entry), ids = record?.mappings, titles = record?.titles ?? [:]
        if !r.isSeries, named == nil, about?.subtype?.lowercased() != "movie" { return known }
        var a = ForeignRequest.Anime()
        a.kitsuId = entry
        a.anilistId = ids?.anilist ?? 0
        a.malId = ids?.mal ?? 0
        if a.anilistId == 0 || a.malId == 0, let other = await AnimeIDMap.shared.fromKitsu(entry) {
            if a.anilistId == 0 { a.anilistId = other.anilist ?? 0 }
            if a.malId == 0 { a.malId = other.mal ?? 0 }
        }
        a.anidbId = ids?.anidb ?? 0
        a.english = titles["en"] ?? about?.title("en", "en_us") ?? about?.canonicalTitle ?? ""
        a.romaji = titles["x-jat"] ?? about?.title("en_jp") ?? about?.canonicalTitle ?? ""
        a.native = titles["ja"] ?? about?.title("ja_jp") ?? ""
        guard !a.english.isEmpty || !a.romaji.isEmpty else { return known }
        var seen: Set<String> = [a.english, a.romaji, a.native, ""]
        let others = [about?.canonicalTitle] + (about?.abbreviatedTitles ?? []) + [title.meta.name] + (title.meta.aliases ?? []).map(Optional.some)
        a.synonyms = others.compactMap { $0 }.filter { seen.insert($0).inserted }
        if let about {
            a.format = ["tv": "TV", "movie": "MOVIE", "ova": "OVA", "ona": "ONA", "special": "SPECIAL", "music": "MUSIC"][about.subtype?.lowercased() ?? ""] ?? ""
            a.status = about.status == "current" ? "RELEASING" : about.status == "finished" ? "FINISHED" : "NOT_YET_RELEASED"
            a.episodeCount = about.episodeCount ?? 0
            a.startDate = about.startDate
            a.isAdult = about.ageRating == "R18"
        }
        a.episode = number
        a.absoluteOffset = episode?.absolute.map { max(0, $0 - number) } ?? 0
        a.anidbEpisodeId = episode?.anidb ?? 0
        r.anime = a
        r.absoluteEpisode = episode?.absolute ?? (named != nil ? number : nil)
        // Scrapers look a show up by its whole, not by one season's entry.
        r.imdbId = r.imdbId ?? ids?.imdb
        r.tmdbId = r.tmdbId ?? ids?.tmdb
        if named != nil, r.isSeries, let season = episode?.season, let inSeason = episode?.episode { r.season = season; r.episode = inSeason }
        return r
    }
}

private extension KeyedDecodingContainer {
    /// Some ids arrive as a number, some as text.
    func number(_ key: Key) -> Int? {
        if let n = try? decode(Int.self, forKey: key) { return n }
        if let d = try? decode(Double.self, forKey: key) { return Int(exactly: d) }
        return (try? decode(String.self, forKey: key)).flatMap { Int($0) }
    }
}
