import Foundation

/// What children may see, decided by the age on their profile: under seven, films rated G and shows made for
/// children; from seven, films up to PG. Horror, thrillers and adult titles never.
@MainActor
enum KidsGate {
    nonisolated static let ages = [3, 5, 7, 9, 12]
    private static let ageKey = "kids.age"
    nonisolated private static let excluded = "27,53"

    /// A kid is watching.
    static var isActive: Bool { ProfileStore.shared.active.isKid }

    /// The age the kids page is for: the kid's own, or the last one a grown-up picked to look at.
    static var age: Int {
        ProfileStore.shared.kid?.age ?? ProfileSpace.current.defaults.object(forKey: ageKey) as? Int ?? 7
    }
    /// A kid can't move their own age up once a grown-up has a PIN.
    static var canChangeAge: Bool { !isActive || !ProfileStore.shared.hasGrownUpPin }

    static func setAge(_ age: Int) {
        guard canChangeAge else { return }
        var profile = ProfileStore.shared.active
        if profile.kid != nil {
            profile.kid?.age = age
            ProfileStore.shared.update(profile)
        } else {
            ProfileSpace.current.defaults.set(age, forKey: ageKey)
        }
    }

    nonisolated static func movieCap(_ age: Int) -> String { age < 7 ? "G" : "PG" }
    nonisolated static func explains(age: Int) -> String {
        age < 7 ? "Films rated G and shows made for children" : "Films rated G and PG, and family shows"
    }
    nonisolated static func minutes(_ n: Int) -> String {
        n < 60 ? "\(n) minutes" : n % 60 == 0 ? "\(n / 60) \(n == 60 ? "hour" : "hours")" : "\(n / 60) h \(n % 60) min"
    }

    /// A TMDB list held to the limits for `age`.
    nonisolated static func source(_ kind: String, age: Int, genres: [Int] = [], without: [Int] = [], votes: Int? = nil,
                                   extra: [String: String] = [:]) -> TMDBSource {
        var q = ["sort_by": "popularity.desc", "include_adult": "false",
                 "without_genres": ([excluded] + without.map(String.init)).joined(separator: ",")]
        var genres = genres
        if kind == "movie" {
            q["certification_country"] = "US"
            q["certification.lte"] = movieCap(age)
            q["primary_release_date.lte"] = today
        } else {
            if age < 7, !genres.contains(10762) { genres.append(10762) }
            q["first_air_date.lte"] = today
        }
        if !genres.isEmpty { q["with_genres"] = genres.map(String.init).joined(separator: ",") }
        if let votes { q["vote_count.gte"] = String(votes) }
        return TMDBSource(path: "/discover/\(kind)", query: q.merging(extra) { _, new in new }, type: kind)
    }

    nonisolated private static var today: String { String(ISO8601DateFormatter().string(from: Date()).prefix(10)) }

    // MARK: Titles that come without a certificate

    private static let unsafe: Set<String> = ["action", "biography", "crime", "history", "horror", "romance", "thriller", "war"]

    /// The rule for sources that can't be asked for a certificate: family or children's titles, or animated comedies.
    static func hasKidGenres(_ meta: MetaItem) -> Bool {
        let genres = Set((meta.genres ?? []).map { $0.lowercased() })
        guard genres.isDisjoint(with: unsafe) else { return false }
        return genres.contains("family") || genres.contains("kids") || (genres.contains("animation") && genres.contains("comedy"))
    }

    private static let filmOrder = ["G", "PG", "PG-13", "R", "NC-17"]
    private static let showOrder = ["TV-Y", "TV-G", "TV-Y7", "TV-PG", "TV-14", "TV-MA"]

    static func allows(certificate raw: String?, isMovie: Bool, age: Int) -> Bool {
        guard let raw, !raw.isEmpty else { return true }
        if isMovie { return (filmOrder.firstIndex(of: raw) ?? 0) <= (age < 7 ? 0 : 1) }
        return (showOrder.firstIndex(of: raw) ?? 0) <= (age < 7 ? 1 : 3)
    }

    /// Search for children: family and children's titles only, each checked against its US certificate.
    static func search(_ text: String) async -> [MetaItem] {
        let key = TMDB.key, age = age
        guard !key.isEmpty, let json = try? await TMDB.get("/search/multi", ["query": text, "include_adult": "false"], key: key),
              let results = json["results"] as? [[String: Any]] else { return [] }
        let hits = results.filter { r in
            let g = Set((r["genre_ids"] as? [Int]) ?? [])
            guard (r["adult"] as? Bool) != true, g.isDisjoint(with: [27, 53, 80, 10752, 10749]) else { return false }
            return g.contains(10751) || g.contains(10762) || (g.contains(16) && g.contains(35))
        }.compactMap { TMDB.item(from: $0, fallbackType: "movie") }.filter { $0.poster != nil }.prefix(16)
        return await withTaskGroup(of: (Int, MetaItem?).self) { group in
            for (i, m) in hits.enumerated() {
                group.addTask { @MainActor in (i, allows(certificate: await certificate(m, key: key), isMovie: m.isMovie, age: age) ? m : nil) }
            }
            var out: [Int: MetaItem] = [:]
            for await (i, m) in group { out[i] = m }
            return hits.indices.compactMap { out[$0] }
        }
    }

    private static func certificate(_ m: MetaItem, key: String) async -> String? {
        let id = m.id.dropFirst(5)
        let path = m.isMovie ? "/movie/\(id)/release_dates" : "/tv/\(id)/content_ratings"
        guard let rows = (try? await TMDB.get(path, key: key))?["results"] as? [[String: Any]],
              let us = rows.first(where: { $0["iso_3166_1"] as? String == "US" }) else { return nil }
        if !m.isMovie { return us["rating"] as? String }
        return (us["release_dates"] as? [[String: Any]])?.compactMap { ($0["certification"] as? String)?.nilIfEmpty }.first
    }
}

/// How long a kid has watched today, against the limit on their profile.
@MainActor
@Observable
final class KidsClock {
    static let shared = KidsClock()
    private(set) var isUp = false

    private var d: UserDefaults { ProfileSpace.current.defaults }
    private var today: String { Date().formatted(.iso8601.year().month().day()) }

    private var seconds: Int {
        get { d.string(forKey: "kids.clock.day") == today ? d.integer(forKey: "kids.clock.seconds") : 0 }
        set { d.set(today, forKey: "kids.clock.day"); d.set(newValue, forKey: "kids.clock.seconds") }
    }
    /// Extra time a grown-up gave today.
    private var extra: Int {
        get { d.string(forKey: "kids.clock.extraDay") == today ? d.integer(forKey: "kids.clock.extra") : 0 }
        set { d.set(today, forKey: "kids.clock.extraDay"); d.set(newValue, forKey: "kids.clock.extra") }
    }

    func tick(_ passed: Int) {
        guard let limit = ProfileStore.shared.kid?.dailyMinutes else { isUp = false; return }
        if passed > 0, !isUp { seconds += passed }
        isUp = seconds >= limit * 60 + extra
    }

    func addTime(minutes: Int) {
        guard let limit = ProfileStore.shared.kid?.dailyMinutes else { return }
        extra = max(seconds - limit * 60, 0) + minutes * 60
        tick(0)
    }
}
