import Foundation
import Observation

/// What the person leans towards, by genre and decade. Worked out on the phone from the library:
/// finished titles, titles in progress and the watchlist.
struct BrowseAffinity: Codable, Equatable {
    var genres: [String: Double] = [:]
    var decades: [String: Double] = [:]
    var totalEvents = 0
    /// Identifies the library state this was built from.
    var signature = ""

    var isEmpty: Bool { totalEvents == 0 }

    static func decade(of year: Int?) -> String? { year.map { "\($0 / 10 * 10)s" } }

    /// TMDB's television genres are pairs ("Sci-Fi & Fantasy"); score them under the single names the taste uses.
    static func genreKeys(_ genres: [String]) -> [String] {
        genres.flatMap { $0.components(separatedBy: " & ") }.map { $0 == "Science Fiction" ? "Sci-Fi" : $0 }
    }

    private static func maxAbs(_ map: [String: Double]) -> Double { map.values.map(abs).max() ?? 0 }

    /// 0…1 share of the strongest weight; negative weights read as zero.
    static func normalized(_ map: [String: Double], _ key: String) -> Double {
        let top = maxAbs(map)
        return top == 0 ? 0 : max(0, (map[key] ?? 0) / top)
    }

    func score(_ item: MetaItem) -> Double {
        guard !isEmpty else { return 0 }
        var score = 0.0
        let genreMax = Self.maxAbs(genres)
        if genreMax > 0 {
            for genre in Self.genreKeys(item.genres ?? []) { score += (genres[genre] ?? 0) / genreMax * 4 }
        }
        let decadeMax = Self.maxAbs(decades)
        if decadeMax > 0, let decade = Self.decade(of: item.yearInt) { score += (decades[decade] ?? 0) / decadeMax * 1.5 }
        return score
    }

    /// Stable sort by taste; without any history the order is left alone.
    func ranked(_ items: [MetaItem]) -> [MetaItem] {
        guard !isEmpty else { return items }
        return items.enumerated()
            .map { (index: $0.offset, item: $0.element, score: score($0.element)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map(\.item)
    }

    /// The person's strongest genres as TMDB movie genre ids.
    func topGenreIDs(_ count: Int = 3) -> [Int] {
        var out: [Int] = []
        for (name, weight) in genres.sorted(by: { $0.value > $1.value }).prefix(6) where weight > 0 {
            guard let id = BrowseGenres.movieID(name), !out.contains(id) else { continue }
            out.append(id)
            if out.count >= count { break }
        }
        return out
    }
}

@MainActor
@Observable
final class BrowseTasteStore {
    private(set) static var shared = BrowseTasteStore()
    static func useActiveProfile() { shared = BrowseTasteStore() }
    @ObservationIgnored private let space = ProfileSpace.current

    private(set) var affinity = BrowseAffinity()
    @ObservationIgnored private var building: Task<BrowseAffinity, Never>?

    private static let halfLife: TimeInterval = 90 * 24 * 60 * 60
    private static let watchedWeight = 6.0, playWeight = 3.0, watchlistWeight = 4.0
    /// Library records carry no genres, so each one costs a lookup the first time; the newest ones say enough.
    private static let maximumEvents = 48

    private struct Event {
        var meta: MetaItem
        var weight: Double
    }
    private struct Fact: Codable { var genres: [String]; var year: Int? }

    private init() {}

    private func events(now: Date = Date()) -> [Event] {
        var out: [Event] = [], seen = Set<String>()
        let library = LibraryStore.shared
        for entry in library.history where seen.insert(entry.id).inserted {
            let recency = exp(-M_LN2 * max(0, now.timeIntervalSince(entry.lastWatched ?? now)) / Self.halfLife)
            out.append(Event(meta: entry.meta, weight: (entry.watched.isEmpty ? Self.playWeight : Self.watchedWeight) * recency))
            if out.count >= Self.maximumEvents { return out }
        }
        for entry in library.watchlist where seen.insert(entry.id).inserted {
            out.append(Event(meta: entry.meta, weight: Self.watchlistWeight))
            if out.count >= Self.maximumEvents { break }
        }
        return out
    }

    /// The current taste, worked out again only when the library changed.
    func current() async -> BrowseAffinity {
        let events = events()
        let signature = events.map { "\($0.meta.id):\(Int($0.weight * 10))" }.joined(separator: "|")
        if affinity.signature == signature { return affinity }
        if let building { return await building.value }
        let file = space.file("browse-taste.json")
        let task = Task { await Self.build(events, signature: signature, file: file) }
        building = task
        let built = await task.value
        building = nil
        affinity = built
        return built
    }

    private static func build(_ events: [Event], signature: String, file: String) async -> BrowseAffinity {
        var facts = Storage.load([String: Fact].self, from: file) ?? [:]
        let missing = events.filter { facts[$0.meta.id] == nil && ($0.meta.id.hasPrefix("tt") || $0.meta.imdb != nil) }
        var learned = false
        for start in stride(from: 0, to: missing.count, by: 6) {
            await withTaskGroup(of: (String, MetaItem?).self) { group in
                for event in missing[start..<min(start + 6, missing.count)] {
                    group.addTask { (event.meta.id, await AddonStore.shared.meta(type: event.meta.type, id: event.meta.imdb ?? event.meta.id)) }
                }
                for await (id, meta) in group {
                    guard let meta else { continue }
                    facts[id] = Fact(genres: meta.genres ?? [], year: meta.yearInt)
                    learned = true
                }
            }
        }
        if learned {
            let known = Set(events.map(\.meta.id))
            facts = facts.filter { known.contains($0.key) }
            Storage.save(facts, to: file)
        }
        var affinity = BrowseAffinity(signature: signature)
        for event in events {
            guard let fact = facts[event.meta.id] else { continue }
            let genres = BrowseAffinity.genreKeys(fact.genres)
            guard !genres.isEmpty || fact.year != nil else { continue }
            for genre in genres { affinity.genres[genre, default: 0] += event.weight }
            if let decade = BrowseAffinity.decade(of: fact.year) { affinity.decades[decade, default: 0] += event.weight }
            affinity.totalEvents += 1
        }
        return affinity
    }
}
