import Foundation
import Observation

/// One row of content from an addon catalog.
struct CatalogRef: Hashable, Identifiable {
    var addon: Addon
    var catalog: CatalogDef
    var id: String { addon.id + "|" + catalog.key }
    var title: String {
        let n = catalog.displayName
        let typeName = MediaTypes.plural(catalog.type)
        // "Popular" → "Popular Movies"; leave names that already mention the type alone.
        if n.localizedCaseInsensitiveContains(typeName) || n.localizedCaseInsensitiveContains(MediaTypes.singular(catalog.type)) {
            return n
        }
        return "\(n) \(typeName)"
    }
}

enum MediaTypes {
    static func plural(_ type: String) -> String {
        switch type {
        case "movie": "Movies"
        case "series": "Series"
        case "anime": "Anime"
        case "tv": "TV"
        case "channel": "Channels"
        default: type.capitalized
        }
    }
    static func singular(_ type: String) -> String {
        switch type {
        case "movie": "Movie"
        case "series": "Series"
        case "anime": "Anime"
        case "tv": "TV"
        case "channel": "Channel"
        default: type.capitalized
        }
    }
    static func symbol(_ type: String) -> String {
        switch type {
        case "movie": "film"
        case "series": "tv"
        case "anime": "sparkles.tv"
        case "tv", "channel": "antenna.radiowaves.left.and.right"
        default: "square.stack"
        }
    }
}

/// Result of asking one addon for streams.
struct AddonStreamBatch {
    var addon: Addon
    var streams: [AddonStream]
    var error: String?
}

/// Installed addons + every protocol-level query the UI needs.
@MainActor
@Observable
final class AddonStore {
    private(set) static var shared = AddonStore()
    static func useActiveProfile() { shared = AddonStore() }
    @ObservationIgnored private let space = ProfileSpace.current

    static let cinemetaURL = "https://v3-cinemeta.strem.io/manifest.json"
    static let openSubtitlesURL = "https://opensubtitles-v3.strem.io/manifest.json"
    static let kitsuURL = "https://anime-kitsu.strem.fun/manifest.json"

    private(set) var addons: [Addon] = []
    private(set) var isRefreshing = false
    @ObservationIgnored private var metaCache: [String: MetaItem] = [:]
    @ObservationIgnored private var catalogCache: [String: (at: Date, items: [MetaItem])] = [:]

    private init() {
        if let saved = Storage.load([Addon].self, from: ProfileSpace.current.file("addons.json")), !saved.isEmpty {
            addons = saved
        } else {
            addons = [Self.bundledCinemeta, Self.bundledOpenSubtitles]
            persist()
        }
    }

    // MARK: Bundled defaults (so the app works before the first network round-trip)

    nonisolated private static let cinemetaGenres = ["Action", "Adventure", "Animation", "Biography", "Comedy", "Crime",
        "Documentary", "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance", "Sci-Fi",
        "Sport", "Thriller", "War", "Western"]

    static let bundledCinemeta: Addon = {
        func cat(_ type: String, _ id: String, _ name: String, search: Bool) -> CatalogDef {
            var extra = [CatalogExtraDef(name: "genre", options: cinemetaGenres), CatalogExtraDef(name: "skip")]
            if search { extra.insert(CatalogExtraDef(name: "search"), at: 1) }
            return CatalogDef(type: type, id: id, name: name, extra: extra)
        }
        let m = AddonManifest(
            id: "com.linvo.cinemeta", version: "3.0.14", name: "Cinemeta",
            description: "The official addon for movie and series catalogs",
            logo: "https://v3-cinemeta.strem.io/static/imgs/logo.png",
            types: ["movie", "series"],
            resources: [AddonResource(name: "catalog"), AddonResource(name: "meta")],
            catalogs: [cat("movie", "top", "Popular", search: true), cat("series", "top", "Popular", search: true),
                       cat("movie", "imdbRating", "Featured", search: false), cat("series", "imdbRating", "Featured", search: false)],
            idPrefixes: ["tt"])
        return Addon(transportUrl: cinemetaURL, manifest: m, isOfficial: true, isProtected: true)
    }()

    static let bundledOpenSubtitles: Addon = {
        let m = AddonManifest(
            id: "org.stremio.opensubtitlesv3", version: "1.0.0", name: "OpenSubtitles v3",
            description: "OpenSubtitles v3 Addon for Stremio",
            logo: "https://opensubtitles-v3.strem.io/logo.png",
            types: ["movie", "series"], resources: [AddonResource(name: "subtitles")], idPrefixes: ["tt"])
        return Addon(transportUrl: openSubtitlesURL, manifest: m, isOfficial: true)
    }()

    var cinemeta: Addon { addons.first { $0.manifest.id == "com.linvo.cinemeta" } ?? Self.bundledCinemeta }

    // MARK: Management

    private func persist() { Storage.save(addons, to: space.file("addons.json")) }

    func isInstalled(_ transportUrl: String) -> Bool {
        let key = Self.identity(transportUrl)
        return addons.contains { Self.identity($0.transportUrl) == key }
    }
    func isInstalled(manifestId: String) -> Bool { addons.contains { $0.manifest.id == manifestId } }

    private static func identity(_ url: String) -> String {
        (AddonClient.normalizeManifestURL(url) ?? url).lowercased()
    }

    /// Fetches the manifest and adds (or updates) the addon. Returns the installed addon.
    @discardableResult
    func install(from raw: String) async throws -> Addon {
        let addon = try await AddonClient.install(from: raw)
        add(addon)
        return addon
    }

    func add(_ addon: Addon) {
        let key = Self.identity(addon.transportUrl)
        if let i = addons.firstIndex(where: { Self.identity($0.transportUrl) == key }) {
            var updated = addon
            updated.isOfficial = addons[i].isOfficial; updated.isProtected = addons[i].isProtected
            addons[i] = updated
        } else if let i = addons.firstIndex(where: { $0.manifest.id == addon.manifest.id && $0.host == addon.host }) {
            // Same addon re-configured (new config segment in the URL): replace in place.
            addons[i] = addon
        } else {
            addons.append(addon)
        }
        catalogCache.removeAll()
        persist()
    }

    func remove(_ addon: Addon) {
        guard !addon.isProtected else { return }
        addons.removeAll { $0.id == addon.id }
        catalogCache.removeAll()
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        addons.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    /// Re-fetches every manifest (addon updates change catalogs and resources).
    func refreshManifests() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let current = addons
        let refreshed = await withTaskGroup(of: (String, AddonManifest?).self) { group -> [String: AddonManifest] in
            for a in current {
                group.addTask {
                    guard let url = URL(string: a.transportUrl) else { return (a.id, nil) }
                    return (a.id, try? await HTTP.json(AddonManifest.self, url, timeout: 12))
                }
            }
            var out: [String: AddonManifest] = [:]
            for await (id, m) in group { if let m, !m.id.isEmpty { out[id] = m } }
            return out
        }
        var changed = false
        for i in addons.indices {
            if let m = refreshed[addons[i].id], m != addons[i].manifest { addons[i].manifest = m; changed = true }
        }
        if changed { catalogCache.removeAll(); persist() }
    }

    /// Merges addons from a Stremio account, keeping local order for ones already installed.
    func merge(accountAddons: [Addon]) {
        var changed = false
        for a in accountAddons where !a.transportUrl.isEmpty {
            if !isInstalled(a.transportUrl) && !(a.manifest.id == "com.linvo.cinemeta" && isInstalled(manifestId: a.manifest.id)) {
                addons.append(a); changed = true
            }
        }
        if changed { catalogCache.removeAll(); persist() }
    }

    // MARK: Catalogs

    /// Catalogs that can be shown as home/discover rows, in addon order.
    func browsableCatalogs(type: String? = nil) -> [CatalogRef] {
        addons.flatMap { addon in
            addon.manifest.catalogs
                .filter { $0.isBrowsable && (type == nil || $0.type == type) }
                .map { CatalogRef(addon: addon, catalog: $0) }
        }
    }

    /// Every catalog including genre-required ones (for Discover's picker).
    func discoverCatalogs(type: String) -> [CatalogRef] {
        addons.flatMap { addon in
            addon.manifest.catalogs
                .filter { $0.type == type && !$0.isSearchOnly && !$0.extra.contains { $0.isRequired && !["genre", "skip"].contains($0.name) } }
                .map { CatalogRef(addon: addon, catalog: $0) }
        }
    }

    var catalogTypes: [String] {
        var seen = Set<String>(), out: [String] = []
        for a in addons { for c in a.manifest.catalogs where !c.isSearchOnly { if seen.insert(c.type).inserted { out.append(c.type) } } }
        let order = ["movie", "series", "anime", "tv", "channel"]
        return out.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
    }

    func searchCatalogs() -> [CatalogRef] {
        addons.flatMap { addon in
            addon.manifest.catalogs.filter { $0.supports("search") }.map { CatalogRef(addon: addon, catalog: $0) }
        }
    }

    /// One page of a catalog. Cached in memory for a few minutes.
    func catalog(_ ref: CatalogRef, genre: String? = nil, skip: Int = 0, search: String? = nil) async throws -> [MetaItem] {
        var extra: [(String, String)] = []
        if let search, !search.isEmpty { extra.append(("search", search)) }
        if let genre, !genre.isEmpty { extra.append(("genre", genre)) }
        if skip > 0 { extra.append(("skip", String(skip))) }
        let key = ref.id + "?" + extra.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        if let hit = catalogCache[key], Date().timeIntervalSince(hit.at) < 600 { return hit.items }
        var items = try await AddonClient.catalog(ref.addon, type: ref.catalog.type, id: ref.catalog.id, extra: extra)
        // Catalog previews sometimes omit the type; inherit it from the catalog.
        for i in items.indices where items[i].type.isEmpty { items[i].type = ref.catalog.type }
        if search == nil { catalogCache[key] = (Date(), items) }
        return items
    }

    func cinemetaCatalog(type: String, id: String = "top", genre: String? = nil, skip: Int = 0) async throws -> [MetaItem] {
        let c = cinemeta
        let def = c.manifest.catalogs.first { $0.type == type && $0.id == id } ?? CatalogDef(type: type, id: id)
        return try await catalog(CatalogRef(addon: c, catalog: def), genre: genre, skip: skip)
    }

    // MARK: Meta

    func cachedMeta(type: String, id: String) -> MetaItem? { metaCache[type + "/" + id] ?? metaCache["*/" + id] }

    /// Full metadata for a title: asks every addon that claims the id, Cinemeta as the fallback for IMDb ids.
    func meta(type: String, id: String, forceRefresh: Bool = false) async -> MetaItem? {
        if !forceRefresh, let hit = metaCache[type + "/" + id], hit.videos != nil || hit.description != nil { return hit }
        var candidates = addons.filter { $0.accepts(resource: "meta", type: type, id: id) }
        if id.hasPrefix("tt"), !candidates.contains(where: { $0.manifest.id == "com.linvo.cinemeta" }) {
            candidates.append(cinemeta)
        }
        for addon in candidates {
            if var m = try? await AddonClient.meta(addon, type: type, id: id), !m.id.isEmpty, !m.name.isEmpty {
                if Self.isAnimeId(m.id), m.isMovie, m.videos?.count == 1, m.videos?.first?.streams == nil { m.videos = nil }
                metaCache[type + "/" + id] = m
                metaCache["*/" + id] = m
                rememberIMDbIds(m)
                return m
            }
        }
        // Anime ids open without the Kitsu addon installed: its public endpoint answers kitsu:, mal:, anilist: and anidb:.
        if Self.isAnimeId(id), let addon = Self.kitsuLookup, !candidates.contains(where: { $0.manifest.id == addon.manifest.id }) {
            for kind in type == "movie" ? ["movie", "series"] : ["series", "movie"] {
                guard var m = try? await AddonClient.meta(addon, type: kind, id: id), !m.id.isEmpty, !m.name.isEmpty else { continue }
                // Kitsu lists a film as a one-episode season.
                if m.isMovie, m.videos?.count == 1 { m.videos = nil }
                metaCache[type + "/" + id] = m
                metaCache["*/" + id] = m
                rememberIMDbIds(m)
                return m
            }
        }
        return nil
    }

    static func isAnimeId(_ id: String) -> Bool { ["kitsu:", "mal:", "anilist:", "anidb:"].contains { id.hasPrefix($0) } }

    /// Only used to look titles up; never listed among the user's addons.
    private static let kitsuLookup: Addon? = Addon(
        transportUrl: kitsuURL,
        manifest: AddonManifest(id: "community.anime.kitsu", version: "0.0.10", name: "Anime Kitsu",
                                types: ["anime", "movie", "series"], resources: [AddonResource(name: "meta")]))

    /// Anime stream id -> the same episode's IMDb form.
    @ObservationIgnored private var imdbAlternates: [String: String] = [:]

    private func rememberIMDbIds(_ m: MetaItem) {
        guard Self.isAnimeId(m.id) else { return }
        if m.isMovie {
            if let imdb = m.imdb { imdbAlternates[m.id] = imdb }
        } else {
            for v in m.videos ?? [] { if let alt = v.imdbStreamId { imdbAlternates[v.id] = alt } }
        }
    }

    // MARK: Streams

    func streamAddons(type: String, id: String) -> [Addon] {
        addons.filter { streamId(for: $0, type: type, id: id) != nil }
    }

    /// The id to ask an addon with: the title's own, or its IMDb form when an anime id is all the addon doesn't know.
    private func streamId(for addon: Addon, type: String, id: String) -> String? {
        if addon.accepts(resource: "stream", type: type, id: id) { return id }
        if let alt = imdbAlternates[id], addon.accepts(resource: "stream", type: type, id: alt) { return alt }
        return nil
    }
    var hasAnyStreamAddon: Bool { addons.contains { $0.provides("stream") } }

    /// Asks every matching addon in parallel and yields each addon's answer as it arrives.
    func streams(type: String, id: String) -> AsyncStream<AddonStreamBatch> {
        let targets = streamAddons(type: type, id: id)
        let order = Dictionary(uniqueKeysWithValues: targets.enumerated().map { ($1.id, $0) })
        let timeout = TimeInterval(AppSettings.shared.addonTimeout)
        let ids = Dictionary(targets.map { ($0.id, streamId(for: $0, type: type, id: id) ?? id) }) { a, _ in a }
        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: AddonStreamBatch.self) { group in
                    for addon in targets {
                        group.addTask {
                            do {
                                var list = try await AddonClient.streams(addon, type: type, id: ids[addon.id] ?? id, timeout: timeout)
                                for i in list.indices {
                                    list[i].addonId = addon.manifest.id
                                    list[i].addonName = addon.manifest.name
                                    list[i].addonPriority = order[addon.id] ?? 0
                                    list[i].addonReturnIdx = i
                                }
                                return AddonStreamBatch(addon: addon, streams: list, error: nil)
                            } catch is CancellationError {
                                return AddonStreamBatch(addon: addon, streams: [], error: nil)
                            } catch {
                                return AddonStreamBatch(addon: addon, streams: [], error: error.localizedDescription)
                            }
                        }
                    }
                    for await batch in group { continuation.yield(batch) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Subtitles

    func subtitles(type: String, id: String, filename: String? = nil, videoHash: String? = nil, videoSize: Int64? = nil) async -> [SubtitleTrack] {
        let targets = addons.filter { $0.accepts(resource: "subtitles", type: type, id: id) }
        var extra: [(String, String)] = []
        if let videoHash { extra.append(("videoHash", videoHash)) }
        if let videoSize { extra.append(("videoSize", String(videoSize))) }
        if let filename { extra.append(("filename", filename)) }
        return await withTaskGroup(of: [SubtitleTrack].self) { group in
            for addon in targets {
                group.addTask {
                    let list = (try? await AddonClient.subtitles(addon, type: type, id: id, extra: extra)) ?? []
                    return list.map { s in
                        var t = s
                        t.id = addon.manifest.id + ":" + s.id
                        if t.label == nil { t.label = "\(LanguageNames.name(for: s.lang)) · \(addon.manifest.name)" }
                        return t
                    }
                }
            }
            var out: [SubtitleTrack] = []
            for await list in group { out += list }
            return out
        }
    }

    // MARK: Community directory

    struct DirectoryEntry: Decodable, Identifiable, Hashable {
        var transportUrl: String
        var manifest: AddonManifest
        var id: String { transportUrl }
    }
    private struct DirectoryWrapper: Decodable {
        let addons: [DirectoryEntry]
        enum CodingKeys: String, CodingKey { case addons }
        init(from decoder: Decoder) throws {
            if let c = try? decoder.container(keyedBy: CodingKeys.self), let list = c.lossyArray(DirectoryEntry.self, .addons) {
                addons = list
            } else {
                addons = (try? decoder.singleValueContainer().decode([FailableBox<DirectoryEntry>].self))?.compactMap(\.value) ?? []
            }
        }
    }

    /// The Stremio community + official addon directories, merged and de-duplicated (what Harbor's store shows).
    func fetchDirectory() async -> [DirectoryEntry] {
        let urls = ["https://v3-cinemeta.strem.io/addon_catalog/all/official.json",
                    "https://v3-cinemeta.strem.io/addon_catalog/all/community.json",
                    "https://api.strem.io/addonscollection.json"]
        let lists = await withTaskGroup(of: (Int, [DirectoryEntry]).self) { group -> [[DirectoryEntry]] in
            for (i, u) in urls.enumerated() {
                group.addTask {
                    guard let url = URL(string: u), let w = try? await HTTP.json(DirectoryWrapper.self, url, timeout: 20) else { return (i, []) }
                    return (i, w.addons)
                }
            }
            var out = Array(repeating: [DirectoryEntry](), count: urls.count)
            for await (i, l) in group { out[i] = l }
            return out
        }
        var seen = Set<String>(), out: [DirectoryEntry] = []
        for list in lists { for e in list where !e.manifest.id.isEmpty && seen.insert(e.manifest.id).inserted { out.append(e) } }
        return out
    }
}
