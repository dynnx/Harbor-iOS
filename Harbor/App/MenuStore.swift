import SwiftUI
import Observation

/// One page of the app. The ones in the tab bar are tabs, the others open from Discover. The raw values are what is saved.
enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case home, manga, library, discover, search, books, live, sports, kids, awards, lists
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .manga: "Manga"
        case .library: "Library"
        case .discover: "Discover"
        case .search: "Search"
        case .books: "Books"
        case .live: "Live TV"
        case .sports: "Sports"
        case .kids: "Kids"
        case .awards: "Awards"
        case .lists: "Lists"
        }
    }

    /// The outlined symbol; the tab bar fills it.
    var symbol: String {
        switch self {
        case .home: "house"
        case .manga: "book.pages"
        case .library: "bookmark"
        case .discover: "safari"
        case .search: "magnifyingglass"
        case .books: "books.vertical"
        case .live: "tv"
        case .sports: "sportscourt"
        case .kids: "teddybear"
        case .awards: "trophy"
        case .lists: "list.number"
        }
    }
    var filledSymbol: String { self == .search || self == .lists ? symbol : symbol + ".fill" }

    /// False while parental controls hide it.
    @MainActor var isAllowed: Bool {
        switch self {
        case .manga: !ParentalStore.shared.hidesAnime
        case .live: !ParentalStore.shared.hidesLiveTV
        default: true
        }
    }

    /// The page itself, as a tab or opened from another page.
    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .home: HomeView()
        case .manga: MangaView()
        case .library: LibraryView()
        case .discover: DiscoverView()
        case .search: SearchView()
        case .books: BooksPage()
        case .live: LiveTVView().alwaysDark()
        case .sports: SportsRoute.hub.destination
        case .kids: KidsView()
        case .awards: AwardsView()
        case .lists: BrowseRoute.lists.destination
        }
    }
}

/// The small tiles under the pages on Discover.
enum DiscoverShortcut: String, CaseIterable, Identifiable {
    case forYou, videoSites, moods, collections, studios, networks, queue, surprise
    var id: String { rawValue }

    var title: String {
        switch self {
        case .forYou: "For you"
        case .videoSites: "Video sites"
        case .moods: "Moods"
        case .collections: "Collections"
        case .studios: "Studios"
        case .networks: "Networks"
        case .queue: "Discovery Queue"
        case .surprise: "Surprise Me"
        }
    }
    /// Video sites need an extension.
    @MainActor var isAllowed: Bool { self != .videoSites || !VideoSites.shared.usable.isEmpty }
}

/// Which pages are in the tab bar, which wait on Discover and which are hidden. Each person has their own.
@MainActor
@Observable
final class MenuStore {
    private(set) static var shared = MenuStore()
    static func useActiveProfile() { shared = MenuStore() }
    /// A phone's tab bar holds five; a sixth would fold the rest away under "More".
    static let room = 5

    /// Page names rather than `AppTab`, so a page only a newer version knows survives a trip through this one.
    struct Layout: Codable, Equatable {
        var bar = [AppTab.home, .manga, .library, .discover, .search].map(\.rawValue)
        /// The order of the pages outside the bar, hidden ones too.
        var rest: [String] = []
        var hidden: [String] = []
        var tiles: [String] = []
        var hiddenTiles: [String] = []

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func list(_ key: CodingKeys) -> [String]? { (try? c.decodeIfPresent([String].self, forKey: key)) ?? nil }
            bar = list(.bar) ?? bar
            rest = list(.rest) ?? []
            hidden = list(.hidden) ?? []
            tiles = list(.tiles) ?? []
            hiddenTiles = list(.hiddenTiles) ?? []
        }
        var isSensible: Bool { [bar, rest, hidden, tiles, hiddenTiles].allSatisfy { $0.count <= 60 && $0.allSatisfy { $0.count <= 60 } } }
    }

    @ObservationIgnored private let d = ProfileSpace.current.defaults
    var layout: Layout { didSet { if layout != oldValue, let data = try? JSONEncoder().encode(layout) { d.set(data, forKey: "menu.layout") } } }

    private init() {
        layout = ProfileSpace.current.defaults.data(forKey: "menu.layout").flatMap { try? JSONDecoder().decode(Layout.self, from: $0) } ?? Layout()
    }

    // MARK: What shows

    /// The tab bar from left to right. Home is always in it, and the system keeps Search at the end.
    var bar: [AppTab] {
        var seen = Set<AppTab>()
        var pages = layout.bar.compactMap(AppTab.init(rawValue:)).filter { $0.isAllowed && seen.insert($0).inserted }
        if !pages.contains(.home) { pages.insert(.home, at: 0) }
        let search = pages.contains(.search)
        pages.removeAll { $0 == .search }
        while pages.count > Self.room - (search ? 1 : 0), let last = pages.lastIndex(where: { $0 != .home }) { pages.remove(at: last) }
        return search ? pages + [.search] : pages
    }

    /// Everything that isn't in the bar.
    private var rest: [AppTab] {
        let bar = bar, usual: [AppTab] = [.books, .live, .sports, .kids, .awards, .lists, .manga, .library, .discover, .search]
        return Self.sorted(usual.filter { $0.isAllowed && !bar.contains($0) }, by: layout.rest)
    }
    /// Discover can't hold itself: out of the bar it is hidden.
    private func isHidden(_ page: AppTab) -> Bool { page == .discover || layout.hidden.contains(page.rawValue) }
    var onDiscover: [AppTab] { rest.filter { !isHidden($0) } }
    var hidden: [AppTab] { rest.filter(isHidden) }

    var allTiles: [DiscoverShortcut] { Self.sorted(DiscoverShortcut.allCases.filter(\.isAllowed), by: layout.tiles) }
    var tiles: [DiscoverShortcut] { allTiles.filter { !layout.hiddenTiles.contains($0.rawValue) } }

    /// The ones `order` names first, in that order, then the others as they come.
    private static func sorted<T: RawRepresentable>(_ items: [T], by order: [String]) -> [T] where T.RawValue == String {
        let place = Dictionary(order.enumerated().map { ($1, $0) }) { a, _ in a }
        return items.enumerated().sorted { (place[$0.element.rawValue] ?? .max, $0.offset) < (place[$1.element.rawValue] ?? .max, $1.offset) }.map(\.element)
    }

    // MARK: Changing it

    func arrange(bar: [AppTab], onDiscover: [AppTab], hidden: [AppTab]) {
        var next = layout
        let shown = Set((bar + onDiscover + hidden).map(\.rawValue))
        next.bar = Self.keeping(layout.bar, in: bar.map(\.rawValue), shown)
        next.rest = Self.keeping(layout.rest, in: (onDiscover + hidden).map(\.rawValue), shown)
        next.hidden = Self.keeping(layout.hidden, in: hidden.map(\.rawValue), shown)
        layout = next
    }
    func arrange(tiles: [DiscoverShortcut]) { layout.tiles = Self.keeping(layout.tiles, in: tiles.map(\.rawValue), Set(tiles.map(\.rawValue))) }
    func toggle(_ tile: DiscoverShortcut) {
        if let i = layout.hiddenTiles.firstIndex(of: tile.rawValue) { layout.hiddenTiles.remove(at: i) } else { layout.hiddenTiles.append(tile.rawValue) }
    }

    /// `new`, with what `old` held that wasn't on screen to be arranged (hidden by parental controls, or from a newer version) where it was.
    static func keeping(_ old: [String], in new: [String], _ shown: Set<String>) -> [String] {
        var out = new
        for (index, id) in old.enumerated() where !shown.contains(id) && !out.contains(id) {
            let before = old[..<index].last { out.contains($0) }
            out.insert(id, at: before.flatMap { out.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        return out
    }
}

// MARK: - Going to a page

extension AppRouter {
    /// Opens a page wherever it is: its tab, or on top of Discover (Home, when Discover is hidden).
    func show(_ page: AppTab) {
        if bar.contains(page) { tab = page } else { open(page, in: page) }
    }

    /// Opens something that belongs to `page` by itself, with the way back leading to that page's tab or to where it opens from.
    func open(_ value: some Hashable, in page: AppTab) {
        var path = NavigationPath()
        path.append(value)
        if page == .manga, bar.contains(.manga) { tab = .manga; mangaPath = path }
        else if bar.contains(.discover) { tab = .discover; discoverPath = path }
        else { tab = .home; homePath = path }
    }

    /// Goes on from the page in front, for pages that can be a tab or opened from another one.
    func push(_ value: some Hashable) {
        switch tab {
        case .manga: mangaPath.append(value)
        case .discover: discoverPath.append(value)
        default: homePath.append(value)
        }
    }
}

// MARK: - The tabs

/// The tab bar, the way the person arranged it. It draws `router.bar`, which waits for the player to close before it changes.
struct MainTabs: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            ForEach(router.bar.filter { $0 != .search }) { page in
                Tab(page.title, systemImage: page.filledSymbol, value: page) { TabStack(page: page) }
                    .badge(page == .manga ? MangaUpdates.shared.unread.count : 0)
            }
            if router.bar.contains(.search) {
                Tab(value: AppTab.search, role: .search) { TabStack(page: .search) }
            }
        }
        .modifier(MenuChanges())
    }
}

private struct TabStack: View {
    let page: AppTab
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        switch page {
        case .home: NavigationStack(path: $router.homePath) { page.page.harborDestinations() }
        case .manga: NavigationStack(path: $router.mangaPath) { page.page.harborDestinations() }
        case .discover: NavigationStack(path: $router.discoverPath) { page.page.harborDestinations() }
        default: NavigationStack { page.page.harborDestinations() }
        }
    }
}

/// Brings a new arrangement, made here or on another device, to the tab bar. Not while something plays: the pages under the player stay as they are.
private struct MenuChanges: ViewModifier {
    @Environment(AppRouter.self) private var router

    func body(content: Content) -> some View {
        content
            .onChange(of: MenuStore.shared.bar) { take() }
            .onChange(of: PlayerPresenter.shared.current == nil) { take() }
    }

    private func take() {
        let bar = MenuStore.shared.bar
        guard PlayerPresenter.shared.current == nil, bar != router.bar else { return }
        if !bar.contains(router.tab) { router.tab = .home }
        router.bar = bar
    }
}

/// A page opened from another one. It leaves when parental controls hide it.
struct OpenedPage: View {
    let page: AppTab
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        page.page.onChange(of: page.isAllowed) { _, allowed in if !allowed { dismiss() } }
    }
}
