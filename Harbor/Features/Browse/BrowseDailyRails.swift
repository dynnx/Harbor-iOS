import Foundation

/// Discover's daily rails: a catalog of rail templates is expanded against the person's taste and the date,
/// three anchors are pinned, the rest is shuffled with a seed that changes once a day, and rails shown in the
/// last ten days are pushed behind fresh ones. The desktop app and the Apple TV do the same.
enum BrowseDailyRails {
    enum Endpoint { case discover, trending, awards }

    struct Row {
        var key: String
        var title: String
        var kind = "movie"
        var endpoint: Endpoint = .discover
        var floor: [String: String]
        var relaxed: [String: String]
        var pageBase = 1

        init(_ key: String, _ title: String, kind: String = "movie", endpoint: Endpoint = .discover, floor: [String: String]) {
            self.key = key; self.title = title; self.kind = kind; self.endpoint = endpoint
            self.floor = floor
            self.relaxed = endpoint == .trending ? floor : BrowseDailyRails.relax(floor)
        }
    }

    static let railCount = 14
    static let minimumRow = 8
    private static let lambda = 0.85
    private static let recencyWindow = 10
    private static let anchorSalt = 90001, orderSalt = 90007
    private static let standardAnchors: Set<String> = ["trending", "critically_loved", "award_winning"]
    private static let rotatingAnchors = ["documentaries", "hidden_gems_anchor", "cult"]

    // MARK: Selection helpers

    static func relax(_ floor: [String: String]) -> [String: String] {
        var out = floor
        if let votes = floor["vote_count.gte"].flatMap(Double.init) { out["vote_count.gte"] = String(max(20, Int((votes * 0.6).rounded()))) }
        if let rating = floor["vote_average.gte"].flatMap(Double.init) { out["vote_average.gte"] = String(format: "%.1f", rating - 0.4) }
        return out
    }

    static func weightedPick<T>(_ values: [T], weight: (T) -> Double, random: () -> Double, count: Int) -> [T] {
        var pool = values.map { (value: $0, weight: max(0, weight($0))) }
        var out: [T] = []
        while out.count < count, !pool.isEmpty {
            let total = pool.reduce(0) { $0 + $1.weight }
            var index = 0
            if total <= 0 {
                index = min(pool.count - 1, Int(random() * Double(pool.count)))
            } else {
                var r = random() * total
                for (i, entry) in pool.enumerated() {
                    r -= entry.weight
                    if r <= 0 { index = i; break }
                }
            }
            out.append(pool.remove(at: index).value)
        }
        return out
    }

    private static func genreNames(_ affinity: BrowseAffinity, _ base: Int, _ count: Int) -> [String] {
        weightedPick(BrowseGenres.movie.map(\.name), weight: { 1 + lambda * BrowseAffinity.normalized(affinity.genres, $0) },
                     random: BrowseSeed.random(base, "genre"), count: count)
    }

    private static func decadePicks(_ affinity: BrowseAffinity, _ base: Int, _ count: Int) -> [(label: String, from: String, to: String)] {
        weightedPick(BrowseGenres.decades, weight: { 1 + lambda * BrowseAffinity.normalized(affinity.decades, "\($0.from.prefix(4))s") },
                     random: BrowseSeed.random(base, "decade"), count: count)
    }

    private static func languagePicks(_ base: Int, _ count: Int) -> [(code: String, label: String)] {
        weightedPick(BrowseGenres.languages, weight: { _ in 1 }, random: BrowseSeed.random(base, "lang"), count: count)
    }

    private static func mixed(_ base: Int, _ salt: Int) -> Int { Int(BrowseSeed.mix(base, salt)) }

    private static func movieGenre(_ id: Int, _ floor: [String: String]) -> [String: String] {
        floor.merging(["with_genres": String(id), "with_runtime.gte": "70"]) { current, _ in current }
    }

    // MARK: Catalog

    @MainActor static func candidates(affinity: BrowseAffinity, base: Int) -> [Row] {
        var rows: [Row] = []
        let since = BrowseDates.iso(daysAgo: 540)

        for name in genreNames(affinity, base, 3) {
            guard let id = BrowseGenres.movieID(name) else { continue }
            rows.append(Row("top_genre:\(name)", "Top Rated \(name)",
                            floor: movieGenre(id, ["vote_average.gte": "6.8", "vote_count.gte": "300", "sort_by": "vote_average.desc"])))
        }
        for name in genreNames(affinity, mixed(base, 2), 2) {
            guard let id = BrowseGenres.movieID(name) else { continue }
            rows.append(Row("fresh_genre:\(name)", "New in \(name)",
                            floor: movieGenre(id, ["primary_release_date.gte": since, "vote_count.gte": "80", "vote_average.gte": "6.3", "sort_by": "popularity.desc"])))
        }
        if !affinity.isEmpty {
            let names = genreNames(affinity, mixed(base, 4), 4)
            var blends = 0
            for i in stride(from: 0, to: names.count - 1, by: 2) where blends < 2 {
                guard let a = BrowseGenres.movieID(names[i]), let b = BrowseGenres.movieID(names[i + 1]) else { continue }
                rows.append(Row("genre_blend:\(names[i])_\(names[i + 1])", "\(names[i]) and \(names[i + 1])", floor: [
                    "with_genres": "\(a),\(b)", "with_runtime.gte": "70", "vote_average.gte": "6.6", "vote_count.gte": "200", "sort_by": "vote_average.desc",
                ]))
                blends += 1
            }
        }
        for decade in decadePicks(affinity, base, 2) {
            rows.append(Row("hidden_gem_decade:\(decade.label)", "Hidden Gems from the \(decade.label)", floor: [
                "primary_release_date.gte": decade.from, "primary_release_date.lte": decade.to, "vote_average.gte": "7.2",
                "vote_count.gte": "200", "vote_count.lte": "3000", "with_runtime.gte": "70", "sort_by": "vote_average.desc",
            ]))
        }
        for decade in decadePicks(affinity, mixed(base, 7), 1) {
            rows.append(Row("best_decade:\(decade.label)", "Best of the \(decade.label)", floor: [
                "primary_release_date.gte": decade.from, "primary_release_date.lte": decade.to, "vote_average.gte": "7.5",
                "vote_count.gte": "800", "sort_by": "vote_average.desc",
            ]))
        }
        for language in languagePicks(base, 1) {
            rows.append(Row("language:\(language.code)", language.label, floor: [
                "with_original_language": language.code, "vote_average.gte": "7.0", "vote_count.gte": "150", "sort_by": "vote_average.desc",
            ]))
        }
        let countries: [Row] = languagePicks(mixed(base, 11), 2).compactMap { language in
            guard let iso = BrowseGenres.languageCountry[language.code], let adjective = BrowseGenres.countryAdjective[language.code] else { return nil }
            return Row("country:\(iso)", "\(adjective) Films", floor: [
                "with_origin_country": iso, "vote_average.gte": "7.0", "vote_count.gte": "120", "sort_by": "vote_average.desc",
            ])
        }
        rows += countries.prefix(1)
        for name in genreNames(affinity, mixed(base, 3), 1) {
            var floor = ["with_runtime.lte": "90", "with_runtime.gte": "70", "vote_average.gte": "7.0", "vote_count.gte": "250", "sort_by": "vote_average.desc"]
            if let id = BrowseGenres.movieID(name) { floor["with_genres"] = String(id) }
            rows.append(Row("runtime_short:\(name)", "A Short Tonight: \(name) Under 90", floor: floor))
        }
        var usedTV = Set<Int>()
        var tvRows = 0
        for name in genreNames(affinity, mixed(base, 5), 6) where tvRows < 3 {
            let tvID = BrowseGenres.movieID(name).flatMap { BrowseGenres.movieToTV[$0] } ?? BrowseGenres.tv.first { $0.name == name }?.id
            guard let tvID, usedTV.insert(tvID).inserted else { continue }
            let fresh = tvRows == 1
            let floor: [String: String] = fresh
                ? ["with_genres": String(tvID), "first_air_date.gte": since, "vote_count.gte": "60", "vote_average.gte": "6.8", "sort_by": "popularity.desc"]
                : ["with_genres": String(tvID), "vote_average.gte": "7.5", "vote_count.gte": "200", "sort_by": "vote_average.desc"]
            rows.append(Row("tv_genre:\(fresh ? "new" : "top"):\(name)", fresh ? "New \(name) Series" : "Top Rated \(name) Series",
                            kind: "tv", floor: floor))
            tvRows += 1
        }
        let services = HomeRailsStore.shared.activeServices
        if let service = weightedPick(services, weight: { _ in 1 }, random: BrowseSeed.random(base, "provider"), count: 1).first {
            var floor = ["with_watch_providers": service.providerIds.map(String.init).joined(separator: "|"),
                         "watch_region": HomeRailsStore.shared.region, "vote_count.gte": "80", "sort_by": "popularity.desc"]
            if let id = genreNames(affinity, mixed(base, 13), 1).first.flatMap(BrowseGenres.movieID) { floor["with_genres"] = String(id) }
            rows.append(Row("provider:\(service.id)", "On \(service.name) for you", floor: floor))
        }
        rows += anchors()

        var seen = Set<String>()
        return rows.filter { seen.insert($0.key).inserted }.map { row in
            var row = row
            let anchor = String(row.key.split(separator: ":").first ?? "")
            row.pageBase = standardAnchors.contains(anchor) ? 1 : 1 + Int(BrowseSeed.mulberry32(BrowseSeed.mix(base, Int(BrowseSeed.hash(row.key))))() * 3)
            return row
        }
    }

    private static func anchors() -> [Row] {
        [
            Row("trending:_", "Trending This Week", endpoint: .trending, floor: ["sort_by": "popularity.desc"]),
            Row("award_winning:_", "Award Winning", endpoint: .awards, floor: [:]),
            Row("critically_loved:_", "Top Rated", floor: [
                "vote_average.gte": "8.0", "vote_count.gte": "1000", "with_runtime.gte": "70", "sort_by": "vote_average.desc",
            ]),
            Row("hidden_gems_anchor:_", "Highly Rated, Quietly Loved", floor: [
                "vote_average.gte": "7.2", "vote_count.gte": "300", "vote_count.lte": "3500", "with_runtime.gte": "70", "sort_by": "vote_average.desc",
            ]),
            Row("cult:_", "Cult Classics", floor: [
                "primary_release_date.lte": "1999-12-31", "vote_average.gte": "7.4", "vote_count.gte": "300", "vote_count.lte": "5000", "sort_by": "vote_average.desc",
            ]),
            Row("animated:_", "Animated, for Grown Ups", floor: [
                "with_genres": "16", "vote_average.gte": "7.4", "vote_count.gte": "500", "sort_by": "vote_average.desc",
            ]),
            Row("documentaries:_", "Documentaries Worth Your Night", floor: [
                "with_genres": "99", "vote_average.gte": "7.5", "vote_count.gte": "200", "sort_by": "vote_average.desc",
            ]),
            Row("recently_released:_", "Recently Released", floor: [
                "primary_release_date.gte": BrowseDates.iso(daysAgo: 90), "primary_release_date.lte": BrowseDates.iso(daysAgo: 0),
                "vote_count.gte": "50", "with_runtime.gte": "70", "sort_by": "popularity.desc",
            ]),
        ]
    }

    // MARK: Ordering

    static func ordered(_ rows: [Row], base: Int, count: Int, recent: Set<String>) -> [Row] {
        func find(_ id: String) -> Row? { rows.first { $0.key.hasPrefix("\(id):") } }
        let trending = find("trending"), topRated = find("critically_loved"), award = find("award_winning")
        let rotating = rotatingAnchors[min(rotatingAnchors.count - 1, Int(BrowseSeed.mulberry32(BrowseSeed.mix(base, anchorSalt))() * Double(rotatingAnchors.count)))]
        let closing = find(rotating)
        let pinned = [trending, topRated, award, closing].compactMap { $0 }
        let pinnedKeys = Set(pinned.map(\.key))
        let middle = rows.filter { !pinnedKeys.contains($0.key) }
        let random = BrowseSeed.mulberry32(BrowseSeed.mix(base, orderSalt))
        let fresh = BrowseSeed.shuffled(middle.filter { !recent.contains($0.key) }, using: random)
        let stale = BrowseSeed.shuffled(middle.filter { recent.contains($0.key) }, using: random)
        let body = (fresh + stale).prefix(max(0, count - pinned.count) + 2)
        return [trending, topRated, award].compactMap { $0 } + body + [closing].compactMap { $0 }
    }

    // MARK: Recency ring

    private struct RingEntry: Codable { var day: Int; var keys: [String] }
    private static let ringFile = "browse-rails.json"

    @MainActor private static func recentKeys(excluding day: Int) -> Set<String> {
        Set((Storage.load([RingEntry].self, from: ProfileSpace.current.file(ringFile)) ?? []).filter { $0.day != day }.flatMap(\.keys))
    }

    /// Remembers what was shown on each of the last ten days, so tomorrow leads with something else.
    @MainActor static func record(_ key: String, now: Date = Date()) {
        let day = BrowseSeed.dayIndex(now), file = ProfileSpace.current.file(ringFile)
        var ring = Storage.load([RingEntry].self, from: file) ?? []
        if let i = ring.firstIndex(where: { $0.day == day }) {
            guard !ring[i].keys.contains(key) else { return }
            ring[i].keys.append(key)
        } else {
            ring.append(RingEntry(day: day, keys: [key]))
        }
        Storage.save(Array(ring.suffix(recencyWindow)), to: file)
    }

    // MARK: Today's rails

    /// Without a TMDB key: the top films and shows and five genres picked for the day.
    @MainActor static func rails(affinity: BrowseAffinity, now: Date = Date()) -> [BrowseRail] {
        guard AppSettings.shared.hasTMDB else { return keylessRails(now: now) }
        let base = BrowseSeed.dayIndex(now)
        return ordered(candidates(affinity: affinity, base: base), base: base, count: railCount, recent: recentKeys(excluding: base)).map { row in
            switch row.endpoint {
            case .awards: BrowseRail(id: row.key, title: row.title, origin: .awards)
            case .trending: .list(row.key, row.title, "/trending/\(row.kind)/week", kind: row.kind)
            case .discover: .discover(row.key, row.title, kind: row.kind, row.floor, relaxed: row.relaxed, page: row.pageBase)
            }
        }
    }

    static func keylessRails(now: Date = Date()) -> [BrowseRail] {
        let genres = ["Drama", "Comedy", "Action", "Crime", "Sci-Fi", "Thriller", "Horror", "Romance"]
        return [BrowseRail(id: "cinemeta_movies", title: "Top Films", origin: .cinemeta(type: "movie", id: "top", genre: nil)),
                BrowseRail(id: "cinemeta_series", title: "Top Shows", origin: .cinemeta(type: "series", id: "top", genre: nil))]
            + BrowseSeed.pick(genres, 5, seed: BrowseSeed.daily(now)).map {
                BrowseRail(id: "cinemeta_\($0)", title: "Top \($0)", origin: .cinemeta(type: "movie", id: "top", genre: $0))
            }
    }
}
