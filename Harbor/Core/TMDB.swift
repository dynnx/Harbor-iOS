import Foundation

/// Optional TMDB enrichment (hero rows, cast photos, recommendations, trailers). Needs the user's own free key.
struct CastMember: Hashable, Identifiable {
    var id: String
    var name: String
    var role: String?
    var photo: URL?
}

struct TMDBDetails {
    var tmdbId: Int
    var tagline: String?
    var cast: [CastMember] = []
    var recommendations: [MetaItem] = []
    var trailers: [MetaTrailer] = []
    var logo: URL?
    var status: String?
    var networks: [String] = []
    /// Directors, creators and writers, with the job as their role.
    var crew: [CastMember] = []
    var reviews: [TitleReview] = []
    var backdrops: [URL] = []
    var posters: [URL] = []
    var seasons: [TitleSeason] = []
    var companies: [BrandRef] = []
    var networkRefs: [BrandRef] = []
    /// Out of 10.
    var rating: String?
    var tvdbId: Int?

    struct BrandRef: Hashable, Identifiable { var id: Int; var name: String }
    /// The film series this movie belongs to ("Part of the X Collection").
    var collection: TMDBCollectionRef?
    /// Where the title streams in the user's region (see `MetadataStore.region`).
    var watchProviders: [WatchProvider] = []
    /// The description in the language picked in Settings. Nil in English.
    var translatedOverview: String?
}

enum TMDB {
    private static let base = "https://api.themoviedb.org/3"
    static func image(_ path: String?, _ size: String) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return "https://image.tmdb.org/t/p/\(size)\(path)"
    }

    @MainActor static var key: String { AppSettings.shared.tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    @MainActor static var isEnabled: Bool { !key.isEmpty }

    static func get(_ path: String, _ query: [String: String] = [:], key: String) async throws -> [String: Any] {
        var comps = URLComponents(string: base + path)!
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var headers: [String: String] = ["Accept": "application/json"]
        if key.count > 40 { headers["Authorization"] = "Bearer \(key)" } else { items.append(URLQueryItem(name: "api_key", value: key)) }
        comps.queryItems = items
        guard let url = comps.url else { throw HTTPError.badURL }
        let data = try await HTTP.data(url, headers: headers, timeout: 15)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Checks a key by making one cheap request.
    static func validate(_ candidate: String) async -> Bool {
        let k = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return false }
        return (try? await get("/configuration", key: k))?["images"] != nil
    }

    static func item(from r: [String: Any], fallbackType: String? = nil) -> MetaItem? {
        guard let id = r["id"] as? Int else { return nil }
        let media = (r["media_type"] as? String) ?? fallbackType ?? "movie"
        guard media == "movie" || media == "tv" else { return nil }
        let name = (r["title"] as? String) ?? (r["name"] as? String) ?? ""
        guard !name.isEmpty, r["poster_path"] is String else { return nil }
        var m = MetaItem(id: "tmdb:\(id)", type: media == "tv" ? "series" : "movie", name: name,
                         poster: image(r["poster_path"] as? String, "w500"),
                         background: image(r["backdrop_path"] as? String, "w1280"),
                         description: r["overview"] as? String)
        let date = (r["release_date"] as? String) ?? (r["first_air_date"] as? String)
        m.releaseInfo = date.map { String($0.prefix(4)) }?.nilIfEmpty
        m.released = date
        if let v = r["vote_average"] as? Double, v > 0 { m.imdbRating = String(format: "%.1f", v) }
        return m
    }

    /// A TMDB list as catalog rows. `path` like "/trending/all/day" or "/movie/now_playing".
    @MainActor
    static func list(_ path: String, type: String? = nil, page: Int = 1) async -> [MetaItem] {
        let k = key
        guard !k.isEmpty, let json = try? await get(path, ["page": String(page)].merging(MetadataStore.shared.listLanguage.map { ["language": $0] } ?? [:]) { $1 }, key: k),
              let results = json["results"] as? [[String: Any]] else { return [] }
        let adultOff = AppSettings.shared.hideAdult
        return results.filter { !adultOff || ($0["adult"] as? Bool) != true }.compactMap { item(from: $0, fallbackType: type) }
    }

    static func tmdbId(imdb: String, series: Bool, key: String) async -> Int? {
        let found = try? await get("/find/\(imdb)", ["external_source": "imdb_id"], key: key)
        return (found?[series ? "tv_results" : "movie_results"] as? [[String: Any]])?.first?["id"] as? Int
    }

    /// The title with its IMDb id filled in when it is only known by a TMDB one.
    @MainActor
    static func withIMDb(_ meta: MetaItem) async -> MetaItem {
        guard meta.imdb == nil, let imdb = await imdbId(for: meta) else { return meta }
        var meta = meta
        meta.imdbId = imdb
        return meta
    }

    /// Resolves a "tmdb:123" or "tmdb:movie:123" meta to its IMDb id so Cinemeta and stream addons can be used.
    @MainActor
    static func imdbId(for meta: MetaItem) async -> String? {
        let k = key
        guard !k.isEmpty, meta.id.hasPrefix("tmdb:"), let id = meta.id.split(separator: ":").last.flatMap({ Int($0) }) else { return nil }
        let kind = meta.type == "movie" ? "movie" : "tv"
        guard let json = try? await get("/\(kind)/\(id)/external_ids", key: k) else { return nil }
        return (json["imdb_id"] as? String)?.nilIfEmpty
    }

    /// Cast, recommendations and trailers for an IMDb or tmdb: id.
    @MainActor
    static func details(for meta: MetaItem) async -> TMDBDetails? {
        let k = key
        guard !k.isEmpty else { return nil }
        let kind = meta.isMovie ? "movie" : "tv"
        let language = MetadataStore.shared.language
        var tmdbId: Int?
        if meta.id.hasPrefix("tmdb:") { tmdbId = Int(meta.id.dropFirst(5).split(separator: ":").first ?? "") }
        if tmdbId == nil, let imdb = meta.imdb,
           let found = try? await get("/find/\(imdb)", ["external_source": "imdb_id"], key: k) {
            let list = (found[kind == "movie" ? "movie_results" : "tv_results"] as? [[String: Any]]) ?? []
            tmdbId = list.first?["id"] as? Int
                ?? ((found["movie_results"] as? [[String: Any]])?.first?["id"] as? Int)
                ?? ((found["tv_results"] as? [[String: Any]])?.first?["id"] as? Int)
        }
        guard let tmdbId,
              let json = try? await get("/\(kind)/\(tmdbId)",
                                        ["append_to_response": "credits,recommendations,videos,images,watch/providers,reviews,external_ids",
                                         "include_image_language": "en,null", "include_video_language": "en,null"]
                                            .merging(language.isEmpty ? [:] : ["language": language, "include_video_language": "\(language.prefix(2)),en,null"]) { $1 },
                                        key: k) else { return nil }
        var d = TMDBDetails(tmdbId: tmdbId)
        d.tagline = (json["tagline"] as? String)?.nilIfEmpty
        d.status = json["status"] as? String
        if !language.isEmpty { d.translatedOverview = (json["overview"] as? String)?.nilIfEmpty }
        d.networks = ((json["networks"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
        let cast = ((json["credits"] as? [String: Any])?["cast"] as? [[String: Any]]) ?? []
        d.cast = cast.prefix(24).compactMap { c in
            guard let name = c["name"] as? String, let id = c["id"] as? Int else { return nil }
            return CastMember(id: String(id), name: name, role: (c["character"] as? String)?.nilIfEmpty,
                              photo: image(c["profile_path"] as? String, "w185").flatMap(URL.init(string:)))
        }
        let crew = ((json["credits"] as? [String: Any])?["crew"] as? [[String: Any]]) ?? []
        func people(_ rows: [[String: Any]], _ role: String) -> [CastMember] {
            rows.compactMap { c in
                guard let name = c["name"] as? String, let id = c["id"] as? Int else { return nil }
                return CastMember(id: String(id), name: name, role: role, photo: image(c["profile_path"] as? String, "w185").flatMap(URL.init(string:)))
            }
        }
        var known = Set<String>()
        d.crew = (people(crew.filter { $0["job"] as? String == "Director" }, "Director") + people(json["created_by"] as? [[String: Any]] ?? [], "Creator")
            + people(crew.filter { ["Writer", "Screenplay", "Story", "Novel"].contains($0["job"] as? String ?? "") }, "Writer")
            + people(crew.filter { $0["job"] as? String == "Original Music Composer" }, "Music")).filter { known.insert($0.id).inserted }.prefix(14).map { $0 }
        d.reviews = ((json["reviews"] as? [String: Any])?["results"] as? [[String: Any]] ?? []).compactMap(TitleReview.init(tmdb:))
        func art(_ name: String, _ size: String, textless: Bool) -> [URL] {
            ((json["images"] as? [String: Any])?[name] as? [[String: Any]] ?? []).filter { !textless || !($0["iso_639_1"] is String) }
                .prefix(24).compactMap { image($0["file_path"] as? String, size).flatMap(URL.init(string:)) }
        }
        d.backdrops = art("backdrops", "w1280", textless: true)
        d.posters = art("posters", "w780", textless: false)
        d.seasons = (json["seasons"] as? [[String: Any]] ?? []).compactMap(TitleSeason.init)
        func brands(_ name: String) -> [TMDBDetails.BrandRef] {
            (json[name] as? [[String: Any]] ?? []).compactMap { c in (c["id"] as? Int).flatMap { id in (c["name"] as? String).map { .init(id: id, name: $0) } } }
        }
        d.companies = brands("production_companies")
        d.networkRefs = brands("networks")
        if let v = json["vote_average"] as? Double, v > 0, json["vote_count"] as? Int ?? 0 >= 10 { d.rating = String(format: "%.1f", v) }
        d.tvdbId = (json["external_ids"] as? [String: Any])?["tvdb_id"] as? Int
        let recs = ((json["recommendations"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        d.recommendations = recs.compactMap { item(from: $0, fallbackType: kind) }
        let videos = ((json["videos"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        d.trailers = videos.filter { ($0["site"] as? String) == "YouTube" && ["Trailer", "Teaser", "Clip", "Featurette", "Behind the Scenes"].contains($0["type"] as? String ?? "") }
            .enumerated().sorted { a, b in
                func rank(_ v: [String: Any]) -> Int { ["Trailer", "Teaser"].firstIndex(of: v["type"] as? String ?? "") ?? 2 }
                return (rank(a.element), a.offset) < (rank(b.element), b.offset)
            }
            .map(\.element)
            .compactMap { v in (v["key"] as? String).map { MetaTrailer(ytId: $0, title: v["name"] as? String) } }
        let logos = ((json["images"] as? [String: Any])?["logos"] as? [[String: Any]]) ?? []
        d.logo = image(logos.first?["file_path"] as? String, "w500").flatMap(URL.init(string:))
        if let c = json["belongs_to_collection"] as? [String: Any], let cid = c["id"] as? Int, let name = c["name"] as? String {
            d.collection = TMDBCollectionRef(id: cid, name: name,
                                             poster: image(c["poster_path"] as? String, "w342").flatMap(URL.init(string:)),
                                             backdrop: image(c["backdrop_path"] as? String, "w780").flatMap(URL.init(string:)))
        }
        d.watchProviders = watchProviders(from: json["watch/providers"] as? [String: Any], region: MetadataStore.shared.region)
        return d
    }
}
