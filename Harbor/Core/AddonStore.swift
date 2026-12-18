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

    /// Everything installed, in order. What is asked for something goes through `active`.
    private(set) var addons: [Addon] = []
    /// The installed addons that are on.
    var active: [Addon] { off.isEmpty ? addons : addons.filter { !isOff($0) } }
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
            let old = addons[i].transportUrl
            addons[i] = addon
            if off.contains(old) { saveOff(off.subtracting([old]).union([addon.transportUrl])) }
        } else {
            addons.append(addon)
        }
        catalogCache.removeAll()
        persist()
    }

    func remove(_ addon: Addon) {
        guard !addon.isProtected else { return }
        addons.removeAll { $0.id == addon.id }
        saveOff(off.subtracting([addon.transportUrl]))
        catalogCache.removeAll()
        persist()
    }

    /// An addon that is off stays installed and keeps its place and settings, but is never asked for anything.
    func isOff(_ addon: Addon) -> Bool { !addon.isProtected && off.contains(addon.transportUrl) }
    func setOff(_ isOff: Bool, _ addon: Addon) {
        guard !addon.isProtected else { return }
        saveOff(isOff ? off.union([addon.transportUrl]) : off.subtracting([addon.transportUrl]))
    }
    private func saveOff(_ new: Set<String>) {
        guard new != off else { return }
        off = new
        space.defaults.set(new.sorted(), forKey: Self.offKey)
        metaCache.removeAll()
    }

    func move(from source: IndexSet, to destination: Int) {
        addons.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    // MARK: Sealed sync (`key|addon|<id>`, see CloudAddons)

    /// Addresses of the addons that are off, here or turned off on another device. The key keeps its first name, so what
    /// was turned off elsewhere before this app had a switch counts too.
    private(set) var off: Set<String> = Set(ProfileSpace.current.defaults.stringArray(forKey: AddonStore.offKey) ?? [])
    nonisolated static let offKey = "addons.offElsewhere"
    @ObservationIgnored private var syncInstalling: Set<String> = []
    @ObservationIgnored private var syncWaiting: [String: LinkValue] = [:]
    /// An address that couldn't be installed is tried again after a while, not on every look.
    @ObservationIgnored private var syncFailed: [String: Date] = [:]

    /// Every app has these itself, so they never travel.
    func isSyncBuiltIn(_ url: String) -> Bool {
        CloudAddons.same(url, Self.cinemetaURL) || CloudAddons.same(url, Self.openSubtitlesURL)
            || addons.contains { $0.isProtected && CloudAddons.same($0.transportUrl, url) }
    }
    var syncValues: [String: LinkValue] {
        CloudAddons.values(addons.map { CloudAddons.Entry(url: $0.transportUrl, off: off.contains($0.transportUrl)) }, builtIn: isSyncBuiltIn)
    }

    /// Addons added, removed, moved or turned off on another device. Missing ones are installed from their address first.
    func applySynced(_ changes: [String: LinkValue]) {
        for (key, value) in changes where value.isNull { syncWaiting[key] = nil }
        let entries = addons.map { CloudAddons.Entry(url: $0.transportUrl, off: off.contains($0.transportUrl)) }
        let (list, missing) = CloudAddons.applied(changes, to: entries, builtIn: isSyncBuiltIn)
        var byURL = Dictionary(addons.map { ($0.transportUrl, $0) }) { a, _ in a }
        var next = list.compactMap { byURL.removeValue(forKey: $0.url) }
        // A protected addon is never taken away.
        next += addons.filter { $0.isProtected && byURL[$0.transportUrl] != nil }
        let nowOff = Set(list.filter(\.off).map(\.url))
        if next != addons { addons = next; catalogCache.removeAll(); persist() }
        saveOff(nowOff)
        for entry in missing where !syncInstalling.contains(entry.url) && (syncFailed[entry.url].map { Date().timeIntervalSince($0) > 600 } ?? true) {
            let key = CloudAddons.family + CloudAddons.id(entry.url)
            guard let value = changes[key] else { continue }
            syncInstalling.insert(entry.url)
            syncWaiting[key] = value
            Task { [weak self] in
                let addon = try? await AddonClient.install(from: entry.url)
                // Someone else's profile by now: not theirs to get.
                guard let self, AddonStore.shared === self else { return }
                self.syncInstalling.remove(entry.url)
                if addon == nil { self.syncFailed[entry.url] = Date() }
                guard let addon, let wanted = self.syncWaiting.removeValue(forKey: key) else { return }
                self.add(addon)
                self.applySynced([key: wanted])
            }
        }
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
        active.flatMap { addon in
            addon.manifest.catalogs
                .filter { $0.isBrowsable && (type == nil || $0.type == type) }
                .map { CatalogRef(addon: addon, catalog: $0) }
        }
    }

    /// Every catalog including genre-required ones (for Discover's picker).
    func discoverCatalogs(type: String) -> [CatalogRef] {
        active.flatMap { addon in
            addon.manifest.catalogs
                .filter { $0.type == type && !$0.isSearchOnly && !$0.extra.contains { $0.isRequired && !["genre", "skip"].contains($0.name) } }
                .map { CatalogRef(addon: addon, catalog: $0) }
        }
    }

    var catalogTypes: [String] {
        var seen = Set<String>(), out: [String] = []
        for a in active { for c in a.manifest.catalogs where !c.isSearchOnly { if seen.insert(c.type).inserted { out.append(c.type) } } }
        let order = ["movie", "series", "anime", "tv", "channel"]
        return out.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
    }

    func searchCatalogs() -> [CatalogRef] {
        active.flatMap { addon in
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
        var candidates = active.filter { $0.accepts(resource: "meta", type: type, id: id) }
        if id.hasPrefix("tt"), !candidates.contains(where: { $0.manifest.id == "com.linvo.cinemeta" }) {
            candidates.append(cinemeta)
        }
        for addon in candidates {
            if var m = try? await AddonClient.meta(addon, type: type, id: id), !m.id.isEmpty, !m.name.isEmpty, !m.isErrorCard {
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
                guard var m = try? await AddonClient.meta(addon, type: kind, id: id), !m.id.isEmpty, !m.name.isEmpty, !m.isErrorCard else { continue }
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

    nonisolated static func isAnimeId(_ id: String) -> Bool { ["kitsu:", "mal:", "anilist:", "anidb:"].contains { id.hasPrefix($0) } }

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

    /// The same title or episode by its IMDb id. Most stream addons know nothing else, so a title listed under a TMDB or
    /// anime id finds no sources without it.
    private func imdbAlternate(id: String, meta: MetaItem, video: Video?) -> String? {
        if let known = imdbAlternates[id] ?? video?.imdbStreamId { return known }
        guard id.hasPrefix("tmdb:"), let imdb = meta.imdb else { return nil }
        guard let video else { return meta.isSeries ? nil : imdb }
        guard let season = video.season, let episode = video.episode else { return nil }
        return "\(imdb):\(season):\(episode)"
    }

    /// The ids to ask an addon with, best first: the title's own, then its IMDb form. Anime ids keep to the first an addon
    /// takes, since the two count episodes differently.
    private func streamIds(for addon: Addon, type: String, id: String, alternate: String?) -> [String] {
        let ids = [id, alternate].compactMap { $0 }.filter { addon.accepts(resource: "stream", type: type, id: $0) }
        return Self.isAnimeId(id) ? Array(ids.prefix(1)) : ids
    }
    /// An addon, or an extension from another app, that could bring streams.
    var hasAnyStreamAddon: Bool { active.contains { $0.provides("stream") } || ForeignStreams.hasAny }

    /// How many answers `streams` will give.
    func streamSourceCount(type: String, id: String, meta: MetaItem, video: Video?) -> Int {
        let alternate = imdbAlternate(id: id, meta: meta, video: video)
        return active.filter { !streamIds(for: $0, type: type, id: id, alternate: alternate).isEmpty }.count + ForeignStreams.jobs(foreignTitle(id: id, meta: meta, video: video)).count
    }
    private func foreignTitle(id: String, meta: MetaItem, video: Video?) -> ForeignStreams.Title {
        var ids = [id]
        for other in [imdbAlternate(id: id, meta: meta, video: video), video?.imdbStreamId] { if let other, !ids.contains(other) { ids.append(other) } }
        return ForeignStreams.Title(meta: meta, video: video, ids: ids)
    }

    /// Asks every matching addon in parallel and yields each addon's answer as it arrives. Extensions from other apps are
    /// asked at the same time; they search by what the title is called, so they need `meta` and `video`.
    func streams(type: String, id: String, meta: MetaItem, video: Video?) -> AsyncStream<AddonStreamBatch> {
        let alternate = imdbAlternate(id: id, meta: meta, video: video)
        let ids = Dictionary(active.map { ($0.id, streamIds(for: $0, type: type, id: id, alternate: alternate)) }) { a, _ in a }
        let targets = active.filter { ids[$0.id]?.isEmpty == false }
        let order = Dictionary(uniqueKeysWithValues: targets.enumerated().map { ($1.id, $0) })
        let timeout = TimeInterval(AppSettings.shared.addonTimeout)
        let title = foreignTitle(id: id, meta: meta, video: video), jobs = ForeignStreams.jobs(title)
        let about = jobs.isEmpty ? nil : Task { await ForeignStreams.request(title) }
        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: AddonStreamBatch.self) { group in
                    for addon in targets {
                        group.addTask {
                            do {
                                var list = try await AddonClient.streams(addon, type: type, ids: ids[addon.id] ?? [id], timeout: timeout)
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
                    if let about {
                        for (i, job) in jobs.enumerated() {
                            group.addTask { await ForeignStreams.ask(job, about: about, title: title, priority: targets.count + i, limit: timeout) }
                        }
                    }
                    for await batch in group { continuation.yield(batch) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in about?.cancel(); task.cancel() }
        }
    }

    // MARK: Subtitles

    func subtitles(type: String, id: String, filename: String? = nil, videoHash: String? = nil, videoSize: Int64? = nil) async -> [SubtitleTrack] {
        let targets = active.filter { $0.accepts(resource: "subtitles", type: type, id: id) }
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
