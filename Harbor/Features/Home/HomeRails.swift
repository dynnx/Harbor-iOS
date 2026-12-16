import SwiftUI
import Observation

// Home board options (streaming-service rails, classic mode) and the small TMDB fetch that feeds them.

/// A streaming service that can have its own rail on Home (TMDB watch-provider ids).
struct StreamingService: Identifiable, Hashable {
    var id: String
    var name: String
    var providerId: Int

    static let all: [StreamingService] = [
        .init(id: "netflix", name: "Netflix", providerId: 8),
        .init(id: "disney", name: "Disney+", providerId: 337),
        .init(id: "hulu", name: "Hulu", providerId: 15),
        .init(id: "prime", name: "Prime Video", providerId: 9),
        .init(id: "appletv", name: "Apple TV+", providerId: 350),
        .init(id: "max", name: "Max", providerId: 1899),
        .init(id: "paramount", name: "Paramount+", providerId: 531),
        .init(id: "peacock", name: "Peacock", providerId: 386),
    ]
}

/// What the Home board shows. Persisted in UserDefaults under `homeRails.*`.
@MainActor
@Observable
final class HomeRailsStore {
    private(set) static var shared = HomeRailsStore()
    static func useActiveProfile() { shared = HomeRailsStore() }
    @ObservationIgnored private let space = ProfileSpace.current
    @ObservationIgnored private let d = ProfileSpace.current.defaults

    /// Desktop's "Classic Stremio home mode": one row per installed addon catalog, nothing else.
    var classicHome: Bool { didSet { d.set(classicHome, forKey: "homeRails.classic") } }
    var showStreamingRails: Bool { didSet { d.set(showStreamingRails, forKey: "homeRails.streaming") } }
    /// Ids of the services that get a rail.
    var enabledServices: Set<String> { didSet { d.set(Array(enabledServices).sorted(), forKey: "homeRails.services") } }
    /// ISO 3166-1 region used for watch-provider availability.
    var region: String { didSet { d.set(region, forKey: "homeRails.region") } }

    static let regions = ["US", "CA", "GB", "IE", "AU", "NZ", "DE", "FR", "ES", "IT", "NL", "SE", "NO", "DK", "FI",
                          "PL", "PT", "BR", "MX", "AR", "IN", "JP", "KR", "PH", "SG", "ZA"]

    private init() {
        let d = ProfileSpace.current.defaults
        classicHome = d.bool(forKey: "homeRails.classic")
        showStreamingRails = d.object(forKey: "homeRails.streaming") as? Bool ?? true
        enabledServices = Set(d.stringArray(forKey: "homeRails.services") ?? StreamingService.all.map(\.id))
        let local = Locale.current.region?.identifier ?? "US"
        region = d.string(forKey: "homeRails.region") ?? (Self.regions.contains(local) ? local : "US")
    }

    var activeServices: [StreamingService] {
        showStreamingRails ? StreamingService.all.filter { enabledServices.contains($0.id) } : []
    }

    func isEnabled(_ service: StreamingService) -> Bool { enabledServices.contains(service.id) }
    func setEnabled(_ on: Bool, _ service: StreamingService) {
        if on { enabledServices.insert(service.id) } else { enabledServices.remove(service.id) }
    }

    /// Changes whenever something that shapes the board changes.
    var signature: String {
        "\(classicHome ? "classic" : "std")|\(activeServices.map(\.id).joined(separator: ","))|\(region)"
    }
}

// MARK: - TMDB fetch

/// One TMDB list request: a path plus query, and the media type to assume when results don't carry one.
struct TMDBSource: Hashable {
    var path: String
    var query: [String: String] = [:]
    /// "movie" or "tv"; nil for mixed lists such as /trending/all.
    var type: String? = nil
    /// Always request this page, whatever page the caller asks for (random picks).
    var pinnedPage: Int? = nil

    func paged(_ page: Int) -> TMDBSource {
        var s = self
        s.pinnedPage = page
        return s
    }

    static func provider(_ service: StreamingService, kind: String, region: String) -> TMDBSource {
        TMDBSource(path: "/discover/\(kind)",
                   query: ["with_watch_providers": String(service.providerId), "watch_region": region,
                           "sort_by": "popularity.desc"],
                   type: kind)
    }
}

/// Pushes a paged poster grid for one or more TMDB lists ("See all" on TMDB-backed rails).
struct TMDBGridRoute: Hashable {
    var title: String
    var sources: [TMDBSource]
}

/// Minimal TMDB v3 list client for Home rails. Results become the same `tmdb:<id>` metas that
/// `TMDB.list` produces, so the detail page resolves them to IMDb ids the usual way.
enum HomeTMDB {
    @MainActor static var key: String { AppSettings.shared.tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    @MainActor
    static func list(_ source: TMDBSource, page: Int = 1) async -> [MetaItem] {
        let key = key
        guard !key.isEmpty else { return [] }
        let hideAdult = AppSettings.shared.hideAdult
        var comps = URLComponents(string: "https://api.themoviedb.org/3" + source.path)!
        var items = source.query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "page", value: String(source.pinnedPage ?? page)))
        if hideAdult { items.append(URLQueryItem(name: "include_adult", value: "false")) }
        var headers = ["Accept": "application/json"]
        if key.count > 40 { headers["Authorization"] = "Bearer \(key)" } else { items.append(URLQueryItem(name: "api_key", value: key)) }
        comps.queryItems = items
        guard let url = comps.url, let data = try? await HTTP.data(url, headers: headers, timeout: 15),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return [] }
        return results.filter { !hideAdult || ($0["adult"] as? Bool) != true }.compactMap { item(from: $0, fallbackType: source.type) }
    }

    /// Several lists at once, interleaved so a mixed rail alternates between them.
    @MainActor
    static func merged(_ sources: [TMDBSource], page: Int = 1) async -> [MetaItem] {
        var lists = Array(repeating: [MetaItem](), count: sources.count)
        await withTaskGroup(of: (Int, [MetaItem]).self) { group in
            for (i, s) in sources.enumerated() { group.addTask { (i, await list(s, page: page)) } }
            for await (i, metas) in group { lists[i] = metas }
        }
        var out: [MetaItem] = [], seen = Set<String>()
        for row in 0..<(lists.map(\.count).max() ?? 0) {
            for l in lists where row < l.count && seen.insert(l[row].id).inserted { out.append(l[row]) }
        }
        return out
    }

    private static func item(from r: [String: Any], fallbackType: String?) -> MetaItem? {
        guard let id = r["id"] as? Int else { return nil }
        let media = (r["media_type"] as? String) ?? fallbackType ?? "movie"
        guard media == "movie" || media == "tv" else { return nil }
        let name = (r["title"] as? String) ?? (r["name"] as? String) ?? ""
        guard !name.isEmpty, let poster = r["poster_path"] as? String else { return nil }
        var m = MetaItem(id: "tmdb:\(id)", type: media == "tv" ? "series" : "movie", name: name,
                         poster: TMDB.image(poster, "w500"),
                         background: TMDB.image(r["backdrop_path"] as? String, "w1280"),
                         description: r["overview"] as? String)
        let date = (r["release_date"] as? String) ?? (r["first_air_date"] as? String)
        m.releaseInfo = date.map { String($0.prefix(4)) }?.nilIfEmpty
        m.released = date
        let vote = (r["vote_average"] as? Double) ?? (r["vote_average"] as? NSNumber)?.doubleValue ?? 0
        if vote > 0 { m.imdbRating = String(format: "%.1f", vote) }
        return m
    }
}

/// Endless grid behind a TMDB rail's "See all".
struct TMDBGridView: View {
    let route: TMDBGridRoute

    var body: some View {
        ScrollView {
            MetaGrid(reloadKey: route.title) { skip in
                // TMDB pages hold 20 results per list.
                let perPage = 20 * max(route.sources.count, 1)
                let page = skip / perPage + 1
                guard page <= 25 else { return [] }
                return await HomeTMDB.merged(route.sources, page: page)
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .harborBackground()
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Settings

/// Home options for the Settings form: classic mode and which streaming services get a rail.
struct HomeRailsSettingsSection: View {
    var body: some View {
        @Bindable var store = HomeRailsStore.shared
        let hasTMDB = AppSettings.shared.hasTMDB
        Section {
            Toggle("Classic home", isOn: $store.classicHome)
        } header: {
            Text("Home")
        } footer: {
            Text("Shows every catalog from your addons as its own row, in addon order, like Stremio's home. Harbor's curated rails are hidden.")
        }
        Section {
            Toggle("Streaming service rails", isOn: $store.showStreamingRails)
            if store.showStreamingRails {
                ForEach(StreamingService.all) { service in
                    Toggle(service.name, isOn: Binding(get: { store.isEnabled(service) },
                                                       set: { store.setEnabled($0, service) }))
                }
                Picker("Region", selection: $store.region) {
                    ForEach(HomeRailsStore.regions, id: \.self) { code in
                        Text(Locale.current.localizedString(forRegionCode: code) ?? code).tag(code)
                    }
                }
            }
        } header: {
            Text("Streaming services")
        } footer: {
            Text(hasTMDB
                 ? "Adds a \"Popular on…\" rail to Home for each service, using what is available in your region."
                 : "Needs a TMDB key. Add one under Metadata and these rails will appear on Home.")
        }
        .disabled(store.classicHome)
    }
}
