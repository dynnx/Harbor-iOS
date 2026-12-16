import SwiftUI

struct KidsRail: Identifiable, Hashable {
    let id: String
    let title: String
    let source: TMDBSource
}

/// A tile of the "Pick a world" row.
struct KidsFranchise: Identifiable, Hashable {
    enum Source: Hashable {
        /// TMDB collections found by name.
        case collections([String])
        /// A TMDB keyword, across films and shows.
        case keyword(String)
        /// Titles looked up one by one.
        case titles([Lookup])
    }
    struct Lookup: Hashable { let isMovie: Bool; let query: String; let year: Int }

    let id: String
    let name: String
    /// Gradient stops, "#rrggbb".
    let colors: [String]
    let symbol: String
    let source: Source
}

struct KidsWorldRoute: Hashable { let franchise: KidsFranchise }
struct KidsRoute: Hashable {}

/// The kids page's rows, as on the Apple TV and the Mac.
@MainActor
enum KidsCatalog {
    static func rails(age: Int) -> [KidsRail] {
        [.init(id: "trending-kids", title: "Trending for kids", source: KidsGate.source("movie", age: age, genres: [10751, 16], votes: 200)),
         .init(id: "animated-movies", title: "Animated films", source: KidsGate.source("movie", age: age, genres: [16], votes: 150)),
         .init(id: "g-pg-picks", title: age < 7 ? "Rated G" : "G and PG picks", source: KidsGate.source("movie", age: age, genres: [10751], without: [16], votes: 100)),
         .init(id: "kids-tv", title: "Kids TV", source: KidsGate.source("tv", age: age, genres: [10762])),
         .init(id: "family-tv", title: "Family TV nights", source: KidsGate.source("tv", age: age, genres: [10751])),
         .init(id: "adventures-kids", title: "Adventures", source: KidsGate.source("movie", age: age, genres: [12, 10751], votes: 120)),
         .init(id: "sing-along-kids", title: "Sing along", source: KidsGate.source("movie", age: age, genres: [10402, 10751], votes: 50))]
    }

    /// Well-rated family films and popular animation with wide art, different every day, watched ones last.
    static func hero(age: Int) async -> [MetaItem] {
        let pool = await HomeTMDB.merged([
            KidsGate.source("movie", age: age, genres: [10751], votes: 800, extra: ["vote_average.gte": "7", "sort_by": "vote_average.desc"]),
            KidsGate.source("movie", age: age, genres: [16], votes: 500),
            KidsGate.source("movie", age: age, genres: [10751], votes: 400),
        ]).filter { $0.background != nil }
        let unseen = pool.filter { LibraryStore.shared.entry($0.id)?.lastWatched == nil }
        let base = unseen.count >= 5 ? unseen : pool
        guard !base.isEmpty else { return [] }
        let day = Int(Date().timeIntervalSince1970 / 86_400)
        var used = Set<Int>(), out: [MetaItem] = []
        while out.count < 5, used.count < base.count {
            var i = (day * 13 + out.count * 17) % base.count
            while used.contains(i) { i = (i + 1) % base.count }
            used.insert(i)
            out.append(base[i])
        }
        return out
    }

    /// Without a TMDB key: Cinemeta's lists, held to family titles because it has no certificates.
    static func cinemeta(_ genre: String) async -> [MetaItem] {
        let year = Calendar.current.component(.year, from: Date())
        let ref = CatalogRef(addon: AddonStore.shared.cinemeta, catalog: AddonStore.shared.cinemeta.manifest.catalogs.first { $0.type == "movie" && $0.id == "top" }!)
        return ((try? await AddonStore.shared.catalog(ref, genre: genre)) ?? []).filter { KidsGate.hasKidGenres($0) && ($0.yearInt ?? 0) <= year }
    }

    // MARK: Worlds

    static let franchises: [KidsFranchise] = [
        KidsFranchise(id: "toy-story", name: "Toy Story", colors: ["#38bdf8", "#7dd3fc", "#fcd34d"], symbol: "star.fill",
                      source: .collections(["Toy Story Collection"])),
        KidsFranchise(id: "frozen", name: "Frozen", colors: ["#67e8f9", "#7dd3fc", "#818cf8"], symbol: "snowflake",
                      source: .collections(["Frozen Collection"])),
        KidsFranchise(id: "minions", name: "Minions", colors: ["#fde047", "#fcd34d", "#3b82f6"], symbol: "eyeglasses",
                      source: .collections(["Despicable Me Collection", "Minions Collection"])),
        KidsFranchise(id: "shrek", name: "Shrek", colors: ["#84cc16", "#16a34a", "#047857"], symbol: "leaf.fill",
                      source: .collections(["Shrek Collection", "Puss in Boots Collection"])),
        KidsFranchise(id: "cars", name: "Cars", colors: ["#ef4444", "#f97316", "#fbbf24"], symbol: "car.fill",
                      source: .collections(["Cars Collection"])),
        KidsFranchise(id: "httyd", name: "How to Train Your Dragon", colors: ["#14b8a6", "#0891b2", "#7c3aed"], symbol: "flame.fill",
                      source: .collections(["How to Train Your Dragon Collection"])),
        KidsFranchise(id: "kung-fu-panda", name: "Kung Fu Panda", colors: ["#10b981", "#16a34a", "#fbbf24"], symbol: "figure.martial.arts",
                      source: .collections(["Kung Fu Panda Collection"])),
        KidsFranchise(id: "incredibles", name: "The Incredibles", colors: ["#dc2626", "#f43f5e", "#f97316"], symbol: "bolt.fill",
                      source: .collections(["The Incredibles Collection"])),
        KidsFranchise(id: "madagascar", name: "Madagascar", colors: ["#22c55e", "#84cc16", "#fcd34d"], symbol: "pawprint.fill",
                      source: .collections(["Madagascar Collection", "Penguins of Madagascar Collection"])),
        KidsFranchise(id: "ice-age", name: "Ice Age", colors: ["#7dd3fc", "#67e8f9", "#60a5fa"], symbol: "mountain.2.fill",
                      source: .collections(["Ice Age Collection"])),
        KidsFranchise(id: "sonic", name: "Sonic", colors: ["#2563eb", "#3b82f6", "#38bdf8"], symbol: "hare.fill",
                      source: .collections(["Sonic the Hedgehog Collection"])),
        KidsFranchise(id: "hotel-t", name: "Hotel Transylvania", colors: ["#7e22ce", "#7c3aed", "#d946ef"], symbol: "building.2.fill",
                      source: .collections(["Hotel Transylvania Collection"])),
        KidsFranchise(id: "pokemon", name: "Pokemon", colors: ["#ef4444", "#f43f5e", "#facc15"], symbol: "circle.circle.fill",
                      source: .titles(pokemonTitles)),
        KidsFranchise(id: "lego", name: "LEGO", colors: ["#ef4444", "#fbbf24", "#facc15"], symbol: "square.grid.2x2.fill",
                      source: .keyword("lego")),
    ]

    private static let pokemonTitles: [KidsFranchise.Lookup] = [
        .init(isMovie: false, query: "Pokémon", year: 1997),
        .init(isMovie: false, query: "Pokémon Horizons: The Series", year: 2023),
        .init(isMovie: false, query: "Pokémon Concierge", year: 2023),
        .init(isMovie: true, query: "Pokémon Detective Pikachu", year: 2019),
        .init(isMovie: true, query: "Pokémon: The First Movie", year: 1998),
        .init(isMovie: true, query: "Pokémon: The Movie 2000", year: 1999),
        .init(isMovie: true, query: "Pokémon 3: The Movie", year: 2000),
        .init(isMovie: true, query: "Pokémon 4Ever", year: 2001),
        .init(isMovie: true, query: "Pokémon Heroes", year: 2002),
        .init(isMovie: true, query: "Pokémon: Jirachi Wish Maker", year: 2003),
        .init(isMovie: true, query: "Pokémon: Destiny Deoxys", year: 2004),
        .init(isMovie: true, query: "Pokémon: Lucario and the Mystery of Mew", year: 2005),
        .init(isMovie: true, query: "Pokémon: The Rise of Darkrai", year: 2007),
        .init(isMovie: true, query: "Pokémon: Giratina and the Sky Warrior", year: 2008),
        .init(isMovie: true, query: "Pokémon: Arceus and the Jewel of Life", year: 2009),
        .init(isMovie: true, query: "Pokémon the Movie: White - Victini and Zekrom", year: 2011),
        .init(isMovie: true, query: "Pokémon the Movie: Kyurem vs. the Sword of Justice", year: 2012),
        .init(isMovie: true, query: "Pokémon the Movie: Genesect and the Legend Awakened", year: 2013),
        .init(isMovie: true, query: "Pokémon the Movie: Diancie and the Cocoon of Destruction", year: 2014),
        .init(isMovie: true, query: "Pokémon the Movie: Hoopa and the Clash of Ages", year: 2015),
        .init(isMovie: true, query: "Pokémon the Movie: I Choose You!", year: 2017),
        .init(isMovie: true, query: "Pokémon the Movie: The Power of Us", year: 2018),
        .init(isMovie: true, query: "Pokémon: Mewtwo Strikes Back - Evolution", year: 2019),
        .init(isMovie: true, query: "Pokémon: Secrets of the Jungle", year: 2020),
    ]

    static func items(of franchise: KidsFranchise) async -> [MetaItem] {
        let key = TMDB.key, age = KidsGate.age
        guard !key.isEmpty else { return [] }
        var found: [MetaItem] = []
        switch franchise.source {
        case .collections(let names):
            for name in names {
                guard let json = try? await TMDB.get("/search/collection", ["query": name], key: key),
                      let id = (json["results"] as? [[String: Any]])?.first?["id"] as? Int,
                      let collection = await TMDB.collection(id: id) else { continue }
                found += collection.parts
            }
        case .titles(let lookups):
            found = await withTaskGroup(of: MetaItem?.self) { group in
                for l in lookups {
                    group.addTask { @MainActor in
                        let path = l.isMovie ? "/search/movie" : "/search/tv"
                        let json = try? await TMDB.get(path, ["query": l.query, l.isMovie ? "year" : "first_air_date_year": String(l.year)], key: key)
                        return (json?["results"] as? [[String: Any]])?.first.flatMap { TMDB.item(from: $0, fallbackType: l.isMovie ? "movie" : "tv") }
                    }
                }
                return await group.reduce(into: []) { if let m = $1 { $0.append(m) } }
            }
        case .keyword(let word):
            guard let json = try? await TMDB.get("/search/keyword", ["query": word], key: key), let rows = json["results"] as? [[String: Any]],
                  let id = (rows.first { ($0["name"] as? String)?.lowercased() == word } ?? rows.first)?["id"] as? Int else { return [] }
            found = await HomeTMDB.merged([KidsGate.source("movie", age: age, votes: 1, extra: ["with_keywords": String(id)]),
                                           KidsGate.source("tv", age: age, votes: 1, extra: ["with_keywords": String(id)])])
        }
        let now = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        var seen = Set<String>()
        return found.filter { seen.insert($0.type + $0.id).inserted && $0.poster != nil && ($0.released.map { !$0.isEmpty && $0 <= now } ?? false) }
            .sorted { ($0.released ?? "") < ($1.released ?? "") }
    }
}
