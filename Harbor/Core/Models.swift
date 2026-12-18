import Foundation

// MARK: - Lenient decoding helpers (Stremio addons are loose with types)

extension KeyedDecodingContainer {
    /// Decodes a value that may arrive as a string, number or bool and returns it as a String.
    func lossyString(_ key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s.isEmpty ? nil : s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) {
            return d == d.rounded() ? String(Int(d)) : String(d)
        }
        if let b = try? decode(Bool.self, forKey: key) { return b ? "true" : "false" }
        return nil
    }

    func lossyInt(_ key: Key) -> Int? {
        if let i = try? decode(Int.self, forKey: key) { return i }
        if let d = try? decode(Double.self, forKey: key) { return Int(d) }
        if let s = try? decode(String.self, forKey: key) { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    func lossyDouble(_ key: Key) -> Double? {
        if let d = try? decode(Double.self, forKey: key) { return d }
        if let s = try? decode(String.self, forKey: key) { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    func lossyBool(_ key: Key) -> Bool? {
        if let b = try? decode(Bool.self, forKey: key) { return b }
        if let i = try? decode(Int.self, forKey: key) { return i != 0 }
        if let s = try? decode(String.self, forKey: key) { return s == "true" || s == "1" }
        return nil
    }

    /// Decodes an array, dropping elements that fail to decode instead of failing the whole array.
    func lossyArray<T: Decodable>(_ type: T.Type, _ key: Key) -> [T]? {
        guard let wrapped = try? decode([FailableBox<T>].self, forKey: key) else {
            if let single = try? decode(T.self, forKey: key) { return [single] }
            return nil
        }
        return wrapped.compactMap(\.value)
    }

    func lossyStrings(_ key: Key) -> [String]? {
        if let arr = try? decode([FailableBox<LossyStringBox>].self, forKey: key) {
            return arr.compactMap { $0.value?.value }
        }
        if let s = try? decode(String.self, forKey: key), !s.isEmpty { return [s] }
        return nil
    }
}

struct FailableBox<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct LossyStringBox: Decodable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let d = try? c.decode(Double.self) { value = String(d) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not stringish") }
    }
}

// MARK: - Addon manifest

struct CatalogExtraDef: Codable, Hashable {
    var name: String
    var isRequired: Bool
    var options: [String]?
    var optionsLimit: Int?

    enum CodingKeys: String, CodingKey { case name, isRequired, options, optionsLimit }
    init(name: String, isRequired: Bool = false, options: [String]? = nil) {
        self.name = name; self.isRequired = isRequired; self.options = options
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lossyString(.name) ?? ""
        isRequired = c.lossyBool(.isRequired) ?? false
        options = c.lossyStrings(.options)
        optionsLimit = c.lossyInt(.optionsLimit)
    }
}

struct CatalogDef: Codable, Hashable, Identifiable {
    var type: String
    var id: String
    var name: String?
    var extra: [CatalogExtraDef]
    var genres: [String]?

    var key: String { "\(type)/\(id)" }
    var displayName: String { name ?? id.capitalized }

    enum CodingKeys: String, CodingKey { case type, id, name, extra, extraSupported, extraRequired, genres }

    init(type: String, id: String, name: String? = nil, extra: [CatalogExtraDef] = [], genres: [String]? = nil) {
        self.type = type; self.id = id; self.name = name; self.extra = extra; self.genres = genres
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.lossyString(.type) ?? "movie"
        id = c.lossyString(.id) ?? ""
        name = c.lossyString(.name)
        genres = c.lossyStrings(.genres)
        var ex = c.lossyArray(CatalogExtraDef.self, .extra) ?? []
        // Legacy short form: extraSupported / extraRequired arrays of names.
        let supported = c.lossyStrings(.extraSupported) ?? []
        let required = c.lossyStrings(.extraRequired) ?? []
        for n in supported where !ex.contains(where: { $0.name == n }) {
            ex.append(CatalogExtraDef(name: n, isRequired: required.contains(n),
                                      options: n == "genre" ? genres : nil))
        }
        for n in required where !ex.contains(where: { $0.name == n }) {
            ex.append(CatalogExtraDef(name: n, isRequired: true))
        }
        extra = ex
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(extra, forKey: .extra)
        try c.encodeIfPresent(genres, forKey: .genres)
    }

    func supports(_ extraName: String) -> Bool { extra.contains { $0.name == extraName } }
    /// True when the catalog can be shown on a home/board without the user supplying anything.
    var isBrowsable: Bool { !extra.contains { $0.isRequired && $0.name != "genre" } && !requiresGenre }
    var requiresGenre: Bool { extra.contains { $0.isRequired && $0.name == "genre" } }
    var isSearchOnly: Bool { extra.contains { $0.isRequired && $0.name == "search" } }
    var genreOptions: [String] { extra.first { $0.name == "genre" }?.options ?? genres ?? [] }
}

struct AddonResource: Codable, Hashable {
    var name: String
    var types: [String]?
    var idPrefixes: [String]?

    enum CodingKeys: String, CodingKey { case name, types, idPrefixes }
    init(name: String, types: [String]? = nil, idPrefixes: [String]? = nil) {
        self.name = name; self.types = types; self.idPrefixes = idPrefixes
    }
    init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) {
            name = s; types = nil; idPrefixes = nil; return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lossyString(.name) ?? ""
        types = c.lossyStrings(.types)
        idPrefixes = c.lossyStrings(.idPrefixes)
    }
}

struct ManifestBehaviorHints: Codable, Hashable {
    var adult: Bool?
    var p2p: Bool?
    var configurable: Bool?
    var configurationRequired: Bool?

    enum CodingKeys: String, CodingKey { case adult, p2p, configurable, configurationRequired }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        adult = c.lossyBool(.adult); p2p = c.lossyBool(.p2p)
        configurable = c.lossyBool(.configurable)
        configurationRequired = c.lossyBool(.configurationRequired)
    }
}

struct AddonManifest: Codable, Hashable {
    var id: String
    var version: String
    var name: String
    var description: String?
    var logo: String?
    var background: String?
    var types: [String]
    var resources: [AddonResource]
    var catalogs: [CatalogDef]
    var idPrefixes: [String]?
    var behaviorHints: ManifestBehaviorHints?

    enum CodingKeys: String, CodingKey {
        case id, version, name, description, logo, background, types, resources, catalogs, idPrefixes, behaviorHints
    }

    init(id: String, version: String = "1.0.0", name: String, description: String? = nil, logo: String? = nil,
         types: [String] = [], resources: [AddonResource] = [], catalogs: [CatalogDef] = [], idPrefixes: [String]? = nil) {
        self.id = id; self.version = version; self.name = name; self.description = description; self.logo = logo
        self.types = types; self.resources = resources; self.catalogs = catalogs; self.idPrefixes = idPrefixes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyString(.id) ?? ""
        version = c.lossyString(.version) ?? "0.0.0"
        name = c.lossyString(.name) ?? "Addon"
        description = c.lossyString(.description)
        logo = c.lossyString(.logo)
        background = c.lossyString(.background)
        types = c.lossyStrings(.types) ?? []
        resources = c.lossyArray(AddonResource.self, .resources) ?? []
        catalogs = c.lossyArray(CatalogDef.self, .catalogs) ?? []
        idPrefixes = c.lossyStrings(.idPrefixes)
        behaviorHints = try? c.decode(ManifestBehaviorHints.self, forKey: .behaviorHints)
    }
}

/// An installed addon: a manifest plus the URL it was installed from.
struct Addon: Codable, Hashable, Identifiable {
    var transportUrl: String
    var manifest: AddonManifest
    var isOfficial: Bool = false
    var isProtected: Bool = false

    var id: String { transportUrl }

    enum CodingKeys: String, CodingKey { case transportUrl, manifest, isOfficial, isProtected, flags }
    enum FlagKeys: String, CodingKey { case official, protected }

    init(transportUrl: String, manifest: AddonManifest, isOfficial: Bool = false, isProtected: Bool = false) {
        self.transportUrl = transportUrl; self.manifest = manifest
        self.isOfficial = isOfficial; self.isProtected = isProtected
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transportUrl = c.lossyString(.transportUrl) ?? ""
        manifest = try c.decode(AddonManifest.self, forKey: .manifest)
        isOfficial = c.lossyBool(.isOfficial) ?? false
        isProtected = c.lossyBool(.isProtected) ?? false
        if let f = try? c.nestedContainer(keyedBy: FlagKeys.self, forKey: .flags) {
            isOfficial = f.lossyBool(.official) ?? isOfficial
            isProtected = f.lossyBool(.protected) ?? isProtected
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(transportUrl, forKey: .transportUrl)
        try c.encode(manifest, forKey: .manifest)
        var f = c.nestedContainer(keyedBy: FlagKeys.self, forKey: .flags)
        try f.encode(isOfficial, forKey: .official)
        try f.encode(isProtected, forKey: .protected)
    }

    /// Base URL without the trailing `/manifest.json`.
    var baseURL: String {
        var s = transportUrl
        if let r = s.range(of: "/manifest.json") { s = String(s[..<r.lowerBound]) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    var host: String { URL(string: transportUrl)?.host ?? "" }

    /// Stremio protocol resource matching.
    func accepts(resource: String, type: String, id: String) -> Bool {
        for r in manifest.resources where r.name == resource {
            let types = r.types ?? manifest.types
            let prefixes = r.idPrefixes ?? manifest.idPrefixes
            guard types.isEmpty || types.contains(type) else { continue }
            if let prefixes, !prefixes.isEmpty {
                if prefixes.contains(where: { id.hasPrefix($0) }) { return true }
                continue
            }
            return true
        }
        return false
    }

    func provides(_ resource: String) -> Bool { manifest.resources.contains { $0.name == resource } }
}

// MARK: - Meta

struct MetaLink: Codable, Hashable {
    var name: String
    var category: String
    var url: String?

    enum CodingKeys: String, CodingKey { case name, category, url }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lossyString(.name) ?? ""
        category = c.lossyString(.category) ?? ""
        url = c.lossyString(.url)
    }
}

struct MetaTrailer: Codable, Hashable {
    var ytId: String
    var title: String?

    enum CodingKeys: String, CodingKey { case ytId, title, source, type }
    init(ytId: String, title: String? = nil) { self.ytId = ytId; self.title = title }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ytId = c.lossyString(.ytId) ?? c.lossyString(.source) ?? ""
        title = c.lossyString(.title) ?? c.lossyString(.type)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ytId, forKey: .ytId)
        try c.encodeIfPresent(title, forKey: .title)
    }
}

struct Video: Codable, Hashable, Identifiable {
    var id: String
    var title: String?
    var season: Int?
    var episode: Int?
    var released: String?
    var thumbnail: String?
    var overview: String?
    var streams: [AddonStream]?
    /// "tt123:1:5" (or "tt123" for a film) when an anime catalog maps the episode to IMDb, for addons that only take tt ids.
    var imdbStreamId: String?

    enum CodingKeys: String, CodingKey {
        case id, title, name, season, episode, number, released, firstAired, thumbnail, overview, description, streams
        case imdbId = "imdb_id", imdbSeason, imdbEpisode
    }

    init(id: String, title: String? = nil, season: Int? = nil, episode: Int? = nil, released: String? = nil,
         thumbnail: String? = nil, overview: String? = nil) {
        self.id = id; self.title = title; self.season = season; self.episode = episode
        self.released = released; self.thumbnail = thumbnail; self.overview = overview
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyString(.id) ?? UUID().uuidString
        title = c.lossyString(.title) ?? c.lossyString(.name)
        season = c.lossyInt(.season)
        episode = c.lossyInt(.episode) ?? c.lossyInt(.number)
        released = c.lossyString(.released) ?? c.lossyString(.firstAired)
        thumbnail = c.lossyString(.thumbnail)
        overview = c.lossyString(.overview) ?? c.lossyString(.description)
        streams = c.lossyArray(AddonStream.self, .streams)
        if let imdb = c.lossyString(.imdbId), imdb.hasPrefix("tt"), let s = c.lossyInt(.imdbSeason), let e = c.lossyInt(.imdbEpisode) {
            imdbStreamId = "\(imdb):\(s):\(e)"
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(season, forKey: .season)
        try c.encodeIfPresent(episode, forKey: .episode)
        try c.encodeIfPresent(released, forKey: .released)
        try c.encodeIfPresent(thumbnail, forKey: .thumbnail)
        try c.encodeIfPresent(overview, forKey: .overview)
    }

    var releaseDate: Date? { released.flatMap(DateParsing.parse) }
    var hasAired: Bool { releaseDate.map { $0 <= Date() } ?? true }
    var displayTitle: String {
        if let t = title, !t.isEmpty { return t }
        if let e = episode { return "Episode \(e)" }
        return "Video"
    }
    /// "S1 · E3" style tag, nil for movies/specials without numbering.
    var episodeTag: String? {
        guard let s = season, let e = episode else { return nil }
        return "S\(s) · E\(e)"
    }
}

struct MetaItem: Codable, Hashable, Identifiable {
    var id: String
    var type: String
    var name: String
    var poster: String?
    var background: String?
    var logo: String?
    var description: String?
    var releaseInfo: String?
    var released: String?
    var imdbRating: String?
    var runtime: String?
    var genres: [String]?
    var cast: [String]?
    var director: [String]?
    var writer: [String]?
    var country: String?
    var awards: String?
    var posterShape: String?
    var trailers: [MetaTrailer]?
    var links: [MetaLink]?
    var videos: [Video]?
    var imdbId: String?
    var defaultVideoId: String?
    /// Other names of an anime (romaji, English, short forms), used to recognise its releases.
    var aliases: [String]?

    enum CodingKeys: String, CodingKey {
        case id, type, name, poster, background, logo, description, releaseInfo, released, imdbRating, runtime
        case genres, genre, cast, director, writer, country, awards, posterShape, trailers, trailerStreams, links
        case videos, imdbId = "imdb_id", year, behaviorHints, aliases
    }
    enum HintKeys: String, CodingKey { case defaultVideoId }

    /// A failure an addon dressed up as a title. AIOStreams answers "[❌] Flix-Streams" with "404 - Not Found" under it when an
    /// addon it wraps knows nothing, and that must never stand in for the title that was asked about.
    var isErrorCard: Bool {
        if id.lowercased().hasPrefix("aiostreamserror") { return true }
        let start = name.trimmingCharacters(in: .whitespaces)
        if addonErrorMarks.contains(where: start.hasPrefix) { return true }
        // "404 - Not Found", "HTTP 502: Bad Gateway" and nothing else known about it.
        guard videos?.isEmpty != false, releaseInfo == nil, let text = description, text.count < 200 else { return false }
        return text.range(of: #"^\s*(HTTP |Error:? )?[45]\d\d\s*[-:–]\s*\p{L}"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    init(id: String, type: String, name: String, poster: String? = nil, background: String? = nil,
         logo: String? = nil, description: String? = nil, releaseInfo: String? = nil, imdbRating: String? = nil,
         genres: [String]? = nil) {
        self.id = id; self.type = type; self.name = name; self.poster = poster; self.background = background
        self.logo = logo; self.description = description; self.releaseInfo = releaseInfo
        self.imdbRating = imdbRating; self.genres = genres
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyString(.id) ?? ""
        type = c.lossyString(.type) ?? "movie"
        name = c.lossyString(.name) ?? ""
        poster = c.lossyString(.poster)
        background = c.lossyString(.background)
        logo = c.lossyString(.logo)
        description = c.lossyString(.description)
        releaseInfo = c.lossyString(.releaseInfo) ?? c.lossyString(.year)
        released = c.lossyString(.released)
        imdbRating = c.lossyString(.imdbRating)
        runtime = c.lossyString(.runtime)
        genres = c.lossyStrings(.genres) ?? c.lossyStrings(.genre)
        cast = c.lossyStrings(.cast)
        director = c.lossyStrings(.director)
        writer = c.lossyStrings(.writer)
        country = c.lossyString(.country)
        awards = c.lossyString(.awards)
        posterShape = c.lossyString(.posterShape)
        let t1 = c.lossyArray(MetaTrailer.self, .trailerStreams) ?? []
        let t2 = c.lossyArray(MetaTrailer.self, .trailers) ?? []
        let merged = (t1 + t2).filter { !$0.ytId.isEmpty }
        var seen = Set<String>()
        trailers = merged.filter { seen.insert($0.ytId).inserted }
        links = c.lossyArray(MetaLink.self, .links)
        videos = c.lossyArray(Video.self, .videos)
        imdbId = c.lossyString(.imdbId)
        if let h = try? c.nestedContainer(keyedBy: HintKeys.self, forKey: .behaviorHints) {
            defaultVideoId = h.lossyString(.defaultVideoId)
        }
        aliases = c.lossyStrings(.aliases)
        // Kitsu names many shows in romaji and lists the English title first among the aliases.
        if id.hasPrefix("kitsu:"), let english = aliases?.first, !english.isEmpty, english != name,
           english.unicodeScalars.allSatisfy({ $0.value < 0x2100 }) {
            if !name.isEmpty { aliases?.append(name) }
            name = english
        }
        // Stremio "links" carry cast/director/genres on newer metas.
        if let links {
            if (cast ?? []).isEmpty {
                let v = links.filter { $0.category.lowercased() == "cast" }.map(\.name)
                if !v.isEmpty { cast = v }
            }
            if (director ?? []).isEmpty {
                let v = links.filter { $0.category.lowercased().hasPrefix("direct") }.map(\.name)
                if !v.isEmpty { director = v }
            }
            if (genres ?? []).isEmpty {
                let v = links.filter { $0.category.lowercased() == "genres" }.map(\.name)
                if !v.isEmpty { genres = v }
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(type, forKey: .type)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(poster, forKey: .poster)
        try c.encodeIfPresent(background, forKey: .background)
        try c.encodeIfPresent(logo, forKey: .logo)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(releaseInfo, forKey: .releaseInfo)
        try c.encodeIfPresent(released, forKey: .released)
        try c.encodeIfPresent(imdbRating, forKey: .imdbRating)
        try c.encodeIfPresent(runtime, forKey: .runtime)
        try c.encodeIfPresent(genres, forKey: .genres)
        try c.encodeIfPresent(aliases, forKey: .aliases)
        try c.encodeIfPresent(posterShape, forKey: .posterShape)
        try c.encodeIfPresent(imdbId, forKey: .imdbId)
    }

    // Identity is the id + type only so previews and full metas compare equal in navigation.
    static func == (a: MetaItem, b: MetaItem) -> Bool { a.id == b.id && a.type == b.type }
    func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(type) }

    var isSeries: Bool { type == "series" || type == "anime" || (videos?.contains { $0.season != nil } ?? false) }
    var isMovie: Bool { type == "movie" }
    var isLiveLike: Bool { type == "tv" || type == "channel" || type == "events" }
    var year: String? {
        guard let r = releaseInfo ?? released else { return nil }
        let digits = r.prefix(4)
        return digits.count == 4 && Int(digits) != nil ? String(digits) : r
    }
    var yearInt: Int? { year.flatMap { Int($0.prefix(4)) } }
    var ratingValue: Double? { imdbRating.flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil } }
    var imdb: String? {
        if let imdbId, imdbId.hasPrefix("tt") { return imdbId }
        if id.hasPrefix("tt") { return String(id.split(separator: ":").first ?? Substring(id)) }
        return nil
    }
    var posterURL: URL? { poster.flatMap(URL.init(string:)) }
    var backgroundURL: URL? { (background ?? poster).flatMap(URL.init(string:)) }
    var logoURL: URL? { logo.flatMap(URL.init(string:)) }
    var isLandscapePoster: Bool { posterShape == "landscape" }
    var isSquarePoster: Bool { posterShape == "square" }

    /// Real seasons in ascending order with specials (season 0) last.
    var seasons: [Int] {
        let set = Set((videos ?? []).compactMap(\.season))
        let regular = set.filter { $0 > 0 }.sorted()
        return set.contains(0) ? regular + [0] : regular
    }
    func episodes(in season: Int) -> [Video] {
        (videos ?? []).filter { $0.season == season }.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }
    }
    /// All numbered episodes in watch order (specials excluded).
    var orderedEpisodes: [Video] {
        (videos ?? []).filter { ($0.season ?? 0) > 0 }
            .sorted { (($0.season ?? 0), ($0.episode ?? 0)) < (($1.season ?? 0), ($1.episode ?? 0)) }
    }
    func video(after videoId: String) -> Video? {
        let eps = orderedEpisodes
        guard let i = eps.firstIndex(where: { $0.id == videoId }), i + 1 < eps.count else { return nil }
        let next = eps[i + 1]
        return next.hasAired ? next : nil
    }
}

// MARK: - Streams & subtitles

struct SubtitleTrack: Codable, Hashable, Identifiable {
    var id: String
    var url: String
    var lang: String
    var label: String?

    enum CodingKeys: String, CodingKey { case id, url, lang, label }
    init(id: String, url: String, lang: String, label: String? = nil) {
        self.id = id; self.url = url; self.lang = lang; self.label = label
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.lossyString(.url) ?? ""
        id = c.lossyString(.id) ?? url
        lang = c.lossyString(.lang) ?? "und"
        label = c.lossyString(.label)
    }
    var displayName: String { label ?? LanguageNames.name(for: lang) }
}

struct StreamBehaviorHints: Codable, Hashable {
    var bingeGroup: String?
    var notWebReady: Bool?
    var filename: String?
    var videoSize: Int64?
    var videoHash: String?
    var requestHeaders: [String: String]?

    enum CodingKeys: String, CodingKey { case bingeGroup, notWebReady, filename, videoSize, videoHash, proxyHeaders, headers }
    enum ProxyKeys: String, CodingKey { case request }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bingeGroup = c.lossyString(.bingeGroup)
        notWebReady = c.lossyBool(.notWebReady)
        filename = c.lossyString(.filename)
        videoSize = c.lossyDouble(.videoSize).map { Int64($0) }
        videoHash = c.lossyString(.videoHash)
        if let p = try? c.nestedContainer(keyedBy: ProxyKeys.self, forKey: .proxyHeaders) {
            requestHeaders = try? p.decode([String: String].self, forKey: .request)
        }
        if requestHeaders == nil { requestHeaders = try? c.decode([String: String].self, forKey: .headers) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(bingeGroup, forKey: .bingeGroup)
        try c.encodeIfPresent(notWebReady, forKey: .notWebReady)
        try c.encodeIfPresent(filename, forKey: .filename)
        try c.encodeIfPresent(videoSize, forKey: .videoSize)
        try c.encodeIfPresent(videoHash, forKey: .videoHash)
        try c.encodeIfPresent(requestHeaders, forKey: .headers)
    }
}

/// A stream exactly as an addon returned it, tagged with the addon it came from.
/// How AIOStreams starts the name of a title or stream that is really an error.
private let addonErrorMarks = ["[❌]", "[⚠️]", "[⚠]", "[🚫]"]

struct AddonStream: Codable, Hashable, Identifiable {
    var name: String?
    var title: String?
    var description: String?
    var url: String?
    var infoHash: String?
    var fileIdx: Int?
    var ytId: String?
    var externalUrl: String?
    var subtitles: [SubtitleTrack]?
    var behaviorHints: StreamBehaviorHints?
    var sources: [String]?

    // Filled in by the app after fetching.
    var addonId: String = ""
    var addonName: String = ""
    var addonPriority: Int = 0
    var addonReturnIdx: Int = 0
    /// AIOStreams' note on what a row is: "error", "statistic" or a kind of stream.
    var rowType: String?

    private struct RowData: Decodable { let type: String? }
    private enum RowKeys: String, CodingKey { case streamData }
    private var isPlayableRow: Bool { [url, infoHash, ytId].contains { $0?.isEmpty == false } }
    /// A failure sent as a row ("[❌] Flix-Streams"), with nothing behind it to play.
    var isErrorRow: Bool {
        guard !isPlayableRow else { return false }
        let start = (name ?? "").trimmingCharacters(in: .whitespaces)
        return rowType == "error" || addonErrorMarks.contains(where: start.hasPrefix)
    }
    /// A row worth picking, as opposed to an error or AIOStreams' scrape statistics.
    var isSource: Bool { isPlayableRow || (!isErrorRow && rowType != "statistic") }

    enum CodingKeys: String, CodingKey {
        case name, title, description, url, infoHash, fileIdx, ytId, externalUrl, subtitles, behaviorHints, sources
        case addonId, addonName, addonPriority, addonReturnIdx
    }

    init(name: String? = nil, title: String? = nil, description: String? = nil, url: String? = nil,
         infoHash: String? = nil, fileIdx: Int? = nil) {
        self.name = name; self.title = title; self.description = description
        self.url = url; self.infoHash = infoHash; self.fileIdx = fileIdx
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lossyString(.name)
        title = c.lossyString(.title)
        description = c.lossyString(.description)
        url = c.lossyString(.url)
        infoHash = c.lossyString(.infoHash)
        fileIdx = c.lossyInt(.fileIdx)
        ytId = c.lossyString(.ytId)
        externalUrl = c.lossyString(.externalUrl)
        subtitles = c.lossyArray(SubtitleTrack.self, .subtitles)
        behaviorHints = try? c.decode(StreamBehaviorHints.self, forKey: .behaviorHints)
        sources = c.lossyStrings(.sources)
        addonId = c.lossyString(.addonId) ?? ""
        addonName = c.lossyString(.addonName) ?? ""
        addonPriority = c.lossyInt(.addonPriority) ?? 0
        addonReturnIdx = c.lossyInt(.addonReturnIdx) ?? 0
        rowType = (try? decoder.container(keyedBy: RowKeys.self).decode(RowData.self, forKey: .streamData))?.type
    }

    /// Stable identity across reloads.
    var id: String {
        [addonId, url ?? "", infoHash ?? "", fileIdx.map(String.init) ?? "", ytId ?? "", externalUrl ?? "",
         String(addonReturnIdx)].joined(separator: "|")
    }

    /// Every line of text the addon gave us, used by the parser.
    var fullText: String {
        [name, title, description, behaviorHints?.filename].compactMap { $0 }.joined(separator: "\n")
    }
    var isTorrent: Bool { url == nil && infoHash != nil }
    var isExternalOnly: Bool { url == nil && infoHash == nil && ytId == nil && externalUrl != nil }
    var isDirect: Bool { url != nil }
}

// MARK: - Misc helpers

enum DateParsing {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let isoPlain = ISO8601DateFormatter()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC"); return f
    }()
    static func parse(_ s: String) -> Date? {
        iso.date(from: s) ?? isoPlain.date(from: s) ?? day.date(from: String(s.prefix(10)))
    }
}

enum LanguageNames {
    /// Human name for an ISO 639-1/2 code ("eng" → "English").
    static func name(for code: String) -> String {
        let c = code.lowercased()
        if c == "und" || c.isEmpty { return "Unknown" }
        let two = iso3to2[c] ?? c
        return Locale.current.localizedString(forLanguageCode: two)?.capitalized ?? code.uppercased()
    }
    /// Normalises to a two-letter code where possible.
    static func twoLetter(_ code: String) -> String {
        let c = code.lowercased()
        return iso3to2[c] ?? String(c.prefix(2))
    }
    static let iso3to2: [String: String] = [
        "eng": "en", "spa": "es", "fre": "fr", "fra": "fr", "ger": "de", "deu": "de", "ita": "it", "por": "pt",
        "pob": "pt", "rus": "ru", "jpn": "ja", "kor": "ko", "chi": "zh", "zho": "zh", "ara": "ar", "hin": "hi",
        "tur": "tr", "pol": "pl", "dut": "nl", "nld": "nl", "swe": "sv", "nor": "no", "dan": "da", "fin": "fi",
        "gre": "el", "ell": "el", "heb": "he", "tha": "th", "vie": "vi", "ind": "id", "ukr": "uk", "cze": "cs",
        "ces": "cs", "hun": "hu", "rum": "ro", "ron": "ro", "bul": "bg", "hrv": "hr", "srp": "sr", "slv": "sl",
        "slo": "sk", "slk": "sk", "per": "fa", "fas": "fa", "may": "ms", "msa": "ms", "ben": "bn", "tam": "ta",
        "tel": "te", "cat": "ca", "est": "et", "lav": "lv", "lit": "lt", "ice": "is", "isl": "is",
    ]
}
