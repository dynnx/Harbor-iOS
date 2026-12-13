import SwiftUI
import Observation

enum AppTab: Hashable { case home, discover, manga, library, search }

/// Live TV, opened from Discover.
struct LiveTVRoute: Hashable {}

/// App-level navigation state shared through the environment.
@MainActor
@Observable
final class AppRouter {
    enum Sheet: Identifiable {
        case addons, settings, tvRemote, install(String)
        var id: String {
            switch self {
            case .addons: "addons"
            case .settings: "settings"
            case .tvRemote: "tvRemote"
            case .install(let url): "install:" + url
            }
        }
    }
    var tab: AppTab
    /// Holds Live TV when the app is set to open on it.
    var discoverPath = NavigationPath()

    init() {
        let start = AppSettings.shared.startTab, limits = ParentalStore.shared
        switch start {
        case "discover": tab = .discover
        case "library": tab = .library
        case "manga" where !limits.hidesAnime: tab = .manga
        case "live" where !limits.hidesLiveTV:
            tab = .discover
            discoverPath.append(LiveTVRoute())
        default: tab = .home
        }
    }
    var sheet: Sheet?
    var homePath = NavigationPath()

    #if DEBUG
    /// Launch with `-debugRoute tab:library`, `detail:series:tt0903747`, `streams:movie:tt0111161`,
    /// `sheet:addons` or `sheet:settings` to open a screen directly (used for automated screenshots).
    func applyDebugRoute() {
        guard let route = UserDefaults.standard.string(forKey: "debugRoute") else { return }
        let parts = route.split(separator: ":").map(String.init)
        switch parts.first {
        case "tab":
            if parts.last == "live" { tab = .discover; discoverPath.append(LiveTVRoute()); return }
            tab = ["discover": .discover, "manga": .manga, "library": .library, "search": .search][parts.last ?? ""] ?? .home
        case "sheet":
            sheet = parts.last == "addons" ? .addons : parts.last == "tv" ? .tvRemote : .settings
        case "detail" where parts.count >= 3:
            homePath.append(MetaItem(id: parts[2...].joined(separator: ":"), type: parts[1], name: ""))
        case "streams" where parts.count >= 3:
            let meta = MetaItem(id: parts[2...].joined(separator: ":"), type: parts[1], name: "")
            homePath.append(ResumeRoute(meta: meta, videoId: nil))
        case "play" where parts.count >= 2:
            if let url = URL(string: parts[1...].joined(separator: ":")) {
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    var request = PlaybackRequest(url: url, title: "Sintel", subtitle: "Debug playback")
                    // `-debugSubs "es|http://…/a.srt,en|http://…/b.srt"`: addon-style subtitles for the debug video.
                    for (index, item) in (UserDefaults.standard.string(forKey: "debugSubs") ?? "").split(separator: ",").enumerated() {
                        let pair = item.split(separator: "|", maxSplits: 1).map(String.init)
                        if pair.count == 2 { request.externalSubtitles.append(SubtitleTrack(id: "debug-\(index)", url: pair[1], lang: pair[0])) }
                    }
                    PlayerPresenter.shared.play(request)
                }
            }
        case "manga" where parts.count >= 2:
            // `manga:<MangaDex uuid>` opens a title page.
            homePath.append(MangaSummary(id: SuwayomiID.manga(MangaDexClient.serverId, parts[1]), title: "", serverId: MangaDexClient.serverId))
        case "tvlock":
            Task {
                try? await Task.sleep(for: .seconds(1))
                await TVRemoteStore.shared.debugLockScreenCheck()
            }
        case "subling":
            // `subling` shows Settings → Subling; `subling:home|words|cards|reader|settings` one of its pages.
            Task {
                try? await Task.sleep(for: .seconds(2))
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                guard let root = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return }
                let pages: [String: SublingPage] = ["home": .home, "words": .words, "cards": .cards, "reader": .reader, "settings": .settings]
                if parts.count > 1, let page = pages[parts[1]] {
                    SublingPages.present(page.url)
                } else {
                    let host = UIHostingController(rootView: NavigationStack { SublingSettingsView() }.preferredColorScheme(.dark))
                    root.present(host, animated: false)
                }
            }
        default: break
        }
    }
    #endif
}

final class HarborAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == DownloadStore.sessionIdentifier else { completionHandler(); return }
        DownloadStore.shared.backgroundCompletion = completionHandler
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if let mask = PlayerOrientation.mask { return mask }
        // Phones browse in portrait; the player turns to landscape on its own.
        if UIDevice.current.userInterfaceIdiom == .phone, !PlayerOrientation.active { return .portrait }
        return .allButUpsideDown
    }
}

@main
struct HarborApp: App {
    @UIApplicationDelegateAdaptor(HarborAppDelegate.self) private var appDelegate
    @State private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _ = DownloadStore.shared
        // Serif large titles, to match Harbor's display face.
        func serif(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        }
        let nav = UINavigationBar.appearance()
        nav.largeTitleTextAttributes = [.font: serif(34, .semibold)]
        nav.titleTextAttributes = [.font: serif(18, .semibold)]
        PlayerPresenter.shared.reporter = LibraryStore.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .appLockGated()
                .environment(router)
                .preferredColorScheme(.dark)
                .tint(Color.accent)
                .onOpenURL { url in
                    guard let scheme = url.scheme?.lowercased(), ["stremio", "harbor"].contains(scheme) else { return }
                    if url.host == "mal" { _ = MALStore.shared.handleCallback(url); return }
                    if TogetherStore.shared.handleDeepLink(url) { return }
                    router.sheet = .install(url.absoluteString)
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { LibraryStore.shared.flush() }
            if phase == .background {
                ParentalStore.shared.appDidEnterBackground()
                TVRemoteStore.shared.appDidEnterBackground()
            }
            if phase == .active {
                NotificationsStore.shared.refreshInBackground()
                TVRemoteStore.shared.appDidBecomeActive()
                Task { await AniListLibrary.shared.refreshIfStale() }
            }
        }
    }
}

struct RootView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        @Bindable var presenter = PlayerPresenter.shared
        let settings = AppSettings.shared

        ZStack {
            Color.canvas.ignoresSafeArea()
            if settings.hasOnboarded {
                TabView(selection: $router.tab) {
                    Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                        NavigationStack(path: $router.homePath) { HomeView().harborDestinations() }
                    }
                    Tab("Discover", systemImage: "safari.fill", value: AppTab.discover) {
                        NavigationStack(path: $router.discoverPath) { DiscoverView().harborDestinations() }
                    }
                    if !ParentalStore.shared.hidesAnime {
                        Tab("Manga", systemImage: "book.pages.fill", value: AppTab.manga) {
                            NavigationStack { MangaView().harborDestinations() }
                        }
                    }
                    Tab("Library", systemImage: "bookmark.fill", value: AppTab.library) {
                        NavigationStack { LibraryView().harborDestinations() }
                    }
                    Tab(value: AppTab.search, role: .search) {
                        NavigationStack { SearchView().harborDestinations() }
                    }
                }
                .onChange(of: ParentalStore.shared.hidesLiveTV) { _, hidden in
                    if hidden { router.discoverPath = NavigationPath() }
                }
                .onChange(of: ParentalStore.shared.hidesAnime) { _, hidden in
                    if hidden, router.tab == .manga { router.tab = .home }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .tvRemoteBar { router.sheet = .tvRemote }
                .transition(.opacity)
            } else {
                OnboardingView {
                    withAnimation(.harbor(0.45)) { settings.hasOnboarded = true }
                }
                .transition(.opacity)
            }
        }
        .sheet(item: $router.sheet) { sheet in
            switch sheet {
            case .addons:
                NavigationStack { AddonsView().toolbar { DoneToolbar() } }
                    .presentationBackground(Color.canvas)
            case .settings:
                NavigationStack {
                    #if DEBUG
                    if UserDefaults.standard.string(forKey: "debugRoute") == "sheet:debrid" {
                        DebridSettingsView().toolbar { DoneToolbar() }
                    } else if UserDefaults.standard.string(forKey: "debugRoute") == "sheet:playback" {
                        Form { SettingsPlayerSection(settings: AppSettings.shared) }
                            .formStyle(.grouped).harborList().navigationTitle("Playback")
                            .navigationBarTitleDisplayMode(.inline).toolbar { DoneToolbar() }
                    } else if UserDefaults.standard.string(forKey: "debugRoute") == "sheet:sources" {
                        Form { SettingsStreamsSection(settings: AppSettings.shared) }
                            .formStyle(.grouped).harborList().navigationTitle("Sources & streams")
                            .navigationBarTitleDisplayMode(.inline).toolbar { DoneToolbar() }
                    } else {
                        SettingsView().toolbar { DoneToolbar() }
                    }
                    #else
                    SettingsView().toolbar { DoneToolbar() }
                        .pinGated("Unlock Settings", when: ParentalStore.shared.locksSettings)
                    #endif
                }
                    .presentationBackground(Color.canvas)
            case .tvRemote:
                NavigationStack { TVRemoteView().toolbar { DoneToolbar() } }
                    .presentationBackground(Color.canvas)
            case .install(let url):
                AddonInstallSheet(url: url)
                    .presentationDetents([.medium, .large])
                    .presentationBackground(Color.canvas)
            }
        }
        .fullScreenCover(item: $presenter.current) { request in
            PlayerScreen(request: request)
        }
        .togetherHost()
        .onChange(of: presenter.current == nil) {
            // Back to portrait browsing once the player is gone.
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
        .task {
            #if DEBUG
            router.applyDebugRoute()
            #endif
            await AddonStore.shared.refreshManifests()
            await StremioAccount.shared.sync()
        }
    }
}

/// "Done" button for sheets that host a pushed-style screen.
struct DoneToolbar: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Done") { dismiss() }.fontWeight(.semibold)
        }
    }
}

extension View {
    /// Registers every route the tab stacks can push.
    func harborDestinations() -> some View {
        self
            .navigationDestination(for: MetaItem.self) { DetailView(meta: $0) }
            .navigationDestination(for: ResumeRoute.self) { DetailView(meta: $0.meta, autoPlay: true, videoId: $0.videoId) }
            .navigationDestination(for: CatalogRoute.self) { CatalogGridView(route: $0) }
            .navigationDestination(for: StreamRoute.self) { StreamPickerView(route: $0) }
            .navigationDestination(for: AwardsRoute.self) { AwardsView(route: $0) }
            .navigationDestination(for: LiveTVRoute.self) { _ in LiveTVView() }
            .navigationDestination(for: MangaSummary.self) { MangaDetailView(manga: $0) }
            .navigationDestination(for: AniListMangaRoute.self) { MangaEntryView(entry: $0.entry) }
            .navigationDestination(for: MangaDownloadsRoute.self) { _ in MangaDownloadsView() }
    }
}
