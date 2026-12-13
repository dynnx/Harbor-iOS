import Foundation

// TMDB additions: watch providers, streaming-service discovery, people and movie collections.
// Ports of desktop `src/lib/providers/streaming.ts` and `tmdb/tmdb-{watch,people,collection}.ts`.

/// A service a title streams on in one region.
struct WatchProvider: Hashable, Identifiable {
    var id: Int
    var name: String
    var logo: URL?
    /// TMDB's "where to watch" page for the title in that region (data by JustWatch).
    var link: URL?
}

struct TMDBCollectionRef: Hashable, Identifiable {
    var id: Int
    var name: String
    var poster: URL?
    var backdrop: URL?
}

struct TMDBCollection {
    var id: Int
    var name: String
    var overview: String
    var poster: URL?
    var backdrop: URL?
    /// Films in release order, unreleased last.
    var parts: [MetaItem]
}

struct TMDBPerson {
    var id: Int
    var name: String
    var biography: String
    var birthday: String?
    var deathday: String?
    var placeOfBirth: String?
    var department: String
    var photo: URL?
    var imdbId: String?
    /// Best-known titles first.
    var knownFor: [MetaItem]
}

extension TMDB {
    /// One of the big streaming services, with the TMDB watch-provider ids that mean "on this service".
    struct StreamingProvider: Hashable, Identifiable {
        var id: String
        var name: String
        /// Primary TMDB provider id.
        var providerId: Int
        /// Every id TMDB uses for the service (e.g. Prime Video is 9 and 119).
        var providerIds: [Int]
        /// Brand colour as 0xRRGGBB.
        var tint: UInt32
    }

    /// The eight services desktop Harbor offers rails for, with desktop's provider ids.
    static let streamingProviders: [StreamingProvider] = [
        .init(id: "netflix", name: "Netflix", providerId: 8, providerIds: [8], tint: 0xE50914),
        .init(id: "disney", name: "Disney+", providerId: 337, providerIds: [337], tint: 0x0E47A1),
        .init(id: "hulu", name: "Hulu", providerId: 15, providerIds: [15], tint: 0x1CE783),
        .init(id: "prime", name: "Prime Video", providerId: 9, providerIds: [9, 119], tint: 0x00A8E1),
        .init(id: "apple", name: "Apple TV+", providerId: 350, providerIds: [350], tint: 0xFFFFFF),
        .init(id: "max", name: "Max", providerId: 1899, providerIds: [1899, 384], tint: 0x9B6CFF),
        .init(id: "paramount", name: "Paramount+", providerId: 531, providerIds: [531, 582, 1715, 1854], tint: 0x0064FF),
        .init(id: "peacock", name: "Peacock", providerId: 386, providerIds: [386, 387], tint: 0xFF7112),
    ]

    // MARK: Discover by streaming service

    /// Popular titles on a streaming service. `type` is "movie" or "series" (or "tv");
    /// `region` defaults to the user's watch region.
    @MainActor
    static func discover(providerId: Int, type: String, region: String? = nil, page: Int = 1) async -> [MetaItem] {
        let ids = streamingProviders.first { $0.providerId == providerId }?.providerIds ?? [providerId]
        return await discover(providerIds: ids, type: type, region: region, page: page)
    }

    @MainActor
    static func discover(providerIds: [Int], type: String, region: String? = nil, page: Int = 1) async -> [MetaItem] {
        let k = key
        guard !k.isEmpty, !providerIds.isEmpty else { return [] }
        let kind = type == "movie" ? "movie" : "tv"
        let region = (region ?? MetadataStore.shared.region).uppercased()
        let hideAdult = AppSettings.shared.hideAdult
        let query = ["with_watch_providers": providerIds.map(String.init).joined(separator: "|"),
                     "watch_region": region.isEmpty ? "US" : region,
                     "with_watch_monetization_types": "flatrate",
                     "vote_count.gte": "300",
                     "sort_by": "popularity.desc",
                     "include_adult": "false",
                     "page": String(page)]
        guard let json = try? await get("/discover/\(kind)", query, key: k),
              let results = json["results"] as? [[String: Any]] else { return [] }
        return results.filter { !hideAdult || ($0["adult"] as? Bool) != true }.compactMap { item(from: $0, fallbackType: kind) }
    }

    // MARK: Watch providers

    /// Picks the region's subscription, free and ad-supported services out of a `watch/providers` payload.
    static func watchProviders(from payload: [String: Any]?, region: String) -> [WatchProvider] {
        guard let results = payload?["results"] as? [String: Any] else { return [] }
        let code = region.isEmpty ? "US" : region.uppercased()
        guard let r = (results[code] ?? results["US"]) as? [String: Any] else { return [] }
        let link = (r["link"] as? String).flatMap(URL.init(string:))
        let raw = ["flatrate", "free", "ads"].flatMap { (r[$0] as? [[String: Any]]) ?? [] }
            .sorted { (($0["display_priority"] as? Int) ?? 99) < (($1["display_priority"] as? Int) ?? 99) }
        var seen = Set<Int>(), out: [WatchProvider] = []
        for p in raw {
            guard let id = p["provider_id"] as? Int, let name = p["provider_name"] as? String,
                  let logo = p["logo_path"] as? String, seen.insert(id).inserted else { continue }
            out.append(WatchProvider(id: id, name: name, logo: image(logo, "w92").flatMap(URL.init(string:)), link: link))
            if out.count >= 8 { break }
        }
        return out
    }

    /// Where a title streams. `kind` is "movie" or "tv". (Detail pages get this inside `details(for:)` already.)
    @MainActor
    static func watchProviders(kind: String, tmdbId: Int, region: String? = nil) async -> [WatchProvider] {
        let k = key
        guard !k.isEmpty, let json = try? await get("/\(kind)/\(tmdbId)/watch/providers", key: k) else { return [] }
        return watchProviders(from: json, region: region ?? MetadataStore.shared.region)
    }

    // MARK: People

    @MainActor private static var personCache: [Int: TMDBPerson] = [:]
    @MainActor private static var collectionCache: [Int: TMDBCollection] = [:]

    /// Bio and filmography for a TMDB person id.
    @MainActor
    static func person(id: Int) async -> TMDBPerson? {
        if let hit = personCache[id] { return hit }
        let k = key
        guard !k.isEmpty,
              let raw = try? await get("/person/\(id)", ["append_to_response": "combined_credits,external_ids", "language": "en-US"], key: k),
              let name = raw["name"] as? String else { return nil }
        let hideAdult = AppSettings.shared.hideAdult
        let credits = raw["combined_credits"] as? [String: Any]
        let cast = (credits?["cast"] as? [[String: Any]]) ?? []
        let crew = (credits?["crew"] as? [[String: Any]]) ?? []
        let department = (raw["known_for_department"] as? String) ?? ""

        // Actors are known for their roles; everyone else for the work in their own department.
        var pool: [[String: Any]]
        if department.isEmpty || department == "Acting" {
            pool = cast.filter { c in
                let genres = (c["genre_ids"] as? [Int]) ?? []
                let character = ((c["character"] as? String) ?? "").lowercased()
                let isTV = (c["media_type"] as? String) == "tv"
                // Talk shows, news and "as themselves" appearances aren't what a person is known for.
                return !(isTV && (genres.contains(10767) || genres.contains(10763) || character.contains("self")))
            }
            if pool.isEmpty { pool = cast + crew }
        } else {
            pool = crew.filter { ($0["department"] as? String) == department }
            if pool.isEmpty { pool = crew + cast }
        }
        func votes(_ c: [String: Any]) -> Double { (c["vote_count"] as? NSNumber)?.doubleValue ?? 0 }
        var seen = Set<String>(), known: [MetaItem] = []
        for c in pool.sorted(by: { votes($0) > votes($1) }) {
            if hideAdult, (c["adult"] as? Bool) == true { continue }
            guard let m = item(from: c), seen.insert("\(m.type):\(m.id)").inserted else { continue }
            known.append(m)
            if known.count >= 60 { break }
        }

        let person = TMDBPerson(
            id: id, name: name,
            biography: (raw["biography"] as? String) ?? "",
            birthday: (raw["birthday"] as? String)?.nilIfEmpty,
            deathday: (raw["deathday"] as? String)?.nilIfEmpty,
            placeOfBirth: (raw["place_of_birth"] as? String)?.nilIfEmpty,
            department: department,
            photo: image(raw["profile_path"] as? String, "h632").flatMap(URL.init(string:)),
            imdbId: ((raw["external_ids"] as? [String: Any])?["imdb_id"] as? String)?.nilIfEmpty,
            knownFor: known)
        if personCache.count > 20 { personCache.removeAll() }
        personCache[id] = person
        return person
    }

    // MARK: Collections

    /// A film series ("The Dark Knight Collection") with its parts in release order.
    @MainActor
    static func collection(id: Int) async -> TMDBCollection? {
        if let hit = collectionCache[id] { return hit }
        let k = key
        guard !k.isEmpty, let raw = try? await get("/collection/\(id)", ["language": "en-US"], key: k),
              let name = raw["name"] as? String else { return nil }
        let hideAdult = AppSettings.shared.hideAdult
        let parts = ((raw["parts"] as? [[String: Any]]) ?? [])
            .filter { !hideAdult || ($0["adult"] as? Bool) != true }
            .compactMap { item(from: $0, fallbackType: "movie") }
            .sorted { ($0.released?.nilIfEmpty ?? "zzz") < ($1.released?.nilIfEmpty ?? "zzz") }
        let c = TMDBCollection(id: id, name: name, overview: (raw["overview"] as? String) ?? "",
                               poster: image(raw["poster_path"] as? String, "w500").flatMap(URL.init(string:)),
                               backdrop: image(raw["backdrop_path"] as? String, "w1280").flatMap(URL.init(string:)),
                               parts: parts)
        if collectionCache.count > 20 { collectionCache.removeAll() }
        collectionCache[id] = c
        return c
    }
}
