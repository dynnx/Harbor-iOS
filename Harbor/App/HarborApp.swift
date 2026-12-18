import SwiftUI
import Observation

enum AppTab: Hashable { case home, discover, manga, library, search }

/// Live TV, opened from Discover.
struct LiveTVRoute: Hashable {}

/// Books, opened from Discover. The same page is a tab in Library.
struct BooksRoute: Hashable {}

/// App-level navigation state shared through the environment.
@MainActor
@Observable
final class AppRouter {
    enum Sheet: Identifiable {
        case addons, settings, tvRemote, linked, install(String)
        var id: String {
            switch self {
            case .addons: "addons"
            case .settings: "settings"
            case .tvRemote: "tvRemote"
            case .linked: "linked"
            case .install(let url): "install:" + url
            }
        }
    }
    var tab: AppTab
    /// The manga open from a shelf. Shelves are in lazy lists, which would drop the reader along with the shelf when the phone turns.
    var reading: MangaReaderRequest?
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
    /// Something to tell the person, shown as an alert.
    var notice: String?

    /// Back to the start, for the next person.
    func reset() {
        let fresh = AppRouter()
        tab = fresh.tab; discoverPath = fresh.discoverPath
        homePath = NavigationPath(); mangaPath = NavigationPath()
        reading = nil; sheet = nil; notice = nil
    }
    var homePath = NavigationPath()
    var mangaPath = NavigationPath()

    #if DEBUG
    /// Launch with `-debugRoute tab:library`, `detail:series:tt0903747`, `streams:movie:tt0111161`,
    /// `sheet:addons` or `sheet:settings` to open a screen directly (used for automated screenshots).
    func applyDebugRoute() {
        guard let route = UserDefaults.standard.string(forKey: "debugRoute") else { return }
        let parts = route.split(separator: ":").map(String.init)
        switch parts.first {
        case "sports":
            // `sports` opens the Sports home; `sports:NFL:401873120` a game, `sports:team:EPL:359` a team, `sports:player:NBA:4065648` a player.
            tab = .discover
            discoverPath.append(SportsRoute.hub)
            SportsDebug.open(Array(parts.dropFirst())) { self.discoverPath.append($0) }
        case "tab":
            if parts.last == "live" { tab = .discover; discoverPath.append(LiveTVRoute()); return }
            tab = ["discover": .discover, "manga": .manga, "library": .library, "search": .search][parts.last ?? ""] ?? .home
        case "sheet":
            if parts.last == "tv" || parts.last == "link" { TVRemoteStore.shared.debugPair() }
            sheet = parts.last == "addons" ? .addons : parts.last == "tv" ? .tvRemote : parts.last == "link" ? .linked : .settings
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
        case "library" where parts.count >= 2:
            // `library:watched|history|calendar|trakt|letterboxd|…` opens one page of the Library.
            tab = .library
            UserDefaults.standard.set(parts[1], forKey: "debugLibraryPane")
        case "mangapage" where parts.count >= 2:
            // `mangapage:collections|bookmarks|history`, `mangapage:world:<id>`, `mangapage:list:<id>`.
            tab = .manga
            switch parts[1] {
            case "bookmarks": mangaPath.append(MangaBookmarksRoute())
            case "history": mangaPath.append(MangaHistoryRoute())
            case "world": if let world = MangaUniverse.all.first(where: { $0.id == parts.last }) { mangaPath.append(world) }
            case "list": if let list = MangaCollectionList.all.first(where: { $0.id == parts.last }) { mangaPath.append(list) }
            default: mangaPath.append(MangaCollectionsRoute())
            }
        case "linktest": Task { await LinkSelfTest.run() }
        case "cloudtest": Task { await CloudSelfTest.run() }
        case "updatetest": Task { await UpdateSelfTest.run() }
        case "kids": tab = .discover; discoverPath.append(KidsRoute())
        case "books": tab = .discover; discoverPath.append(BooksRoute())
        case "browse" where parts.count >= 2:
            // `browse:collections|moods|studios|networks|franchises|lists`, `browse:service:netflix`, `browse:list:afi-100-1998`.
            tab = .discover
            if let route = BrowseRoute(debug: Array(parts.dropFirst())) { discoverPath.append(route) }
        case "manga" where parts.count >= 2:
            // `manga:<MangaDex uuid>` opens a title page.
            homePath.append(MangaSummary(id: SuwayomiID.manga(MangaDexClient.serverId, parts[1]), title: "", serverId: MangaDexClient.serverId))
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
        if UIDevice.current.userInterfaceIdiom == .phone, !PlayerOrientation.active, !PlayerOrientation.reading { return .portrait }
        return .allButUpsideDown
    }
}

/// The navigation bar's title face: serif to match Harbor's display face, sans in Studio.
enum NavigationTitles {
    @MainActor static func apply() {
        func face(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            guard !Studio.on else { return base }
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        }
        let nav = UINavigationBar.appearance()
        nav.largeTitleTextAttributes = [.font: face(Studio.on ? 28 : 34, .semibold)]
        nav.titleTextAttributes = [.font: face(Studio.on ? 16 : 18, .semibold)]
    }
}

@main
struct HarborApp: App {
    @UIApplicationDelegateAdaptor(HarborAppDelegate.self) private var appDelegate
    @State private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _ = DownloadStore.shared
        // A tapped notification that starts the app is only handed over to who listens by the end of launching.
        _ = NotificationsStore.shared
        NavigationTitles.apply()
        PlayerPresenter.shared.reporter = LibraryStore.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(ProfilePickerGate())
                .appLockGated()
                .environment(router)
                .preferredColorScheme(ThemeStore.shared.colorScheme)
                .onChange(of: ProfileStore.shared.generation) { router.reset() }
                .onChange(of: Studio.on) { NavigationTitles.apply() }
                .modifier(StudioToggles())
                .tint(Color.accent)
                .onOpenURL { url in
                    if ThemeImport.isTheme(url) {
                        Task {
                            do { try await ThemeImport.add(url) } catch { router.notice = error.localizedDescription }
                        }
                        return
                    }
                    // A child can't add addons or leave the kids page through a link.
                    guard !KidsGate.isActive || url.host == "mal" else { return }
                    guard let scheme = url.scheme?.lowercased(), ["stremio", "harbor"].contains(scheme) else { return }
                    if url.host == "mal" { _ = MALStore.shared.handleCallback(url); return }
                    // From the Home Screen widget and the lock screen score.
                    if scheme == "harbor", url.host == "sports" {
                        router.tab = .discover
                        if router.discoverPath.isEmpty { router.discoverPath.append(SportsRoute.hub) }
                        return
                    }
                    if TogetherStore.shared.handleDeepLink(url) { return }
                    router.sheet = .install(url.absoluteString)
                }
        }
        .backgroundTask(.appRefresh(MangaUpdates.taskId)) {
            await MangaUpdates.shared.scheduleBackground()
            await MangaUpdates.shared.check()
        }
        .backgroundTask(.appRefresh(SportsLiveAlerts.taskId)) {
            await SportsLiveAlerts.shared.scheduleBackground()
            await SportsLiveAlerts.shared.check()
            await SportsLiveActivities.shared.refreshAll()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { LibraryStore.shared.flush() }
            if phase == .background {
                MangaUpdates.shared.scheduleBackground()
                SportsLiveAlerts.shared.scheduleBackground()
                ParentalStore.shared.appDidEnterBackground()
                TVRemoteStore.shared.appDidEnterBackground()
                CloudSync.shared.appDidEnterBackground()
                HarborReceiver.shared.appDidEnterBackground()
            }
            if phase == .active { HarborReceiver.shared.appDidBecomeActive() }
            if phase == .active, OfflineMode.shared.isOn {
                MangaDownloads.shared.resume()
            } else if phase == .active {
                NotificationsStore.shared.refreshInBackground()
                TVRemoteStore.shared.appDidBecomeActive()
                CloudSync.shared.appDidBecomeActive()
                MangaDownloads.shared.resume()
                Task { await AniListLibrary.shared.refreshIfStale() }
                MangaStore.shared.mergeSources()
                Task { await MangaTracking.shared.fillCountries() }
                Task { await MangaUpdates.shared.checkIfStale() }
                Task { await SportsLiveAlerts.shared.check() }
                SportsWidgetSync.push()
                Task { await SportsLiveActivities.shared.keepUpdated() }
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
                // A tapped "is live" alert opens the stream over whatever is on screen.
                .sportsWebPlayer(Binding(get: { NotificationsStore.shared.openedStream.flatMap { URL(string: "https://www.twitch.tv/\($0)") }.map { SportsWebVideo(url: $0) } },
                                         set: { if $0 == nil { NotificationsStore.shared.openedStream = nil } }))
            if ProfileStore.shared.active.isKid {
                KidsRootView()
            } else if settings.hasOnboarded {
                // Same order as the other apps' menus: Home, Manga, then Library, Discover.
                TabView(selection: $router.tab) {
                    Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                        NavigationStack(path: $router.homePath) { HomeView().harborDestinations() }
                    }
                    if !ParentalStore.shared.hidesAnime {
                        Tab("Manga", systemImage: "book.pages.fill", value: AppTab.manga) {
                            NavigationStack(path: $router.mangaPath) { MangaView().harborDestinations() }
                        }
                        .badge(MangaUpdates.shared.unread.count)
                    }
                    Tab("Library", systemImage: "bookmark.fill", value: AppTab.library) {
                        NavigationStack { LibraryView().harborDestinations() }
                    }
                    Tab("Discover", systemImage: "safari.fill", value: AppTab.discover) {
                        NavigationStack(path: $router.discoverPath) { DiscoverView().harborDestinations() }
                    }
                    Tab(value: AppTab.search, role: .search) {
                        NavigationStack { SearchView().harborDestinations() }
                    }
                }
                .onChange(of: ParentalStore.shared.hidesLiveTV) { _, hidden in
                    if hidden { router.discoverPath = NavigationPath() }
                }
                .onChange(of: NotificationsStore.shared.openedManga, initial: true) { _, manga in
                    guard let manga, !ParentalStore.shared.hidesAnime else { return }
                    NotificationsStore.shared.openedManga = nil
                    router.reading = nil
                    router.sheet = nil
                    router.tab = .manga
                    router.mangaPath = NavigationPath([manga])
                }
                .onChange(of: ParentalStore.shared.hidesAnime) { _, hidden in
                    if hidden, router.tab == .manga { router.tab = .home }
                }
                .fullScreenCover(item: $router.reading) { MangaReaderView(request: $0).alwaysDark() }
                .tabBarMinimizeBehavior(.onScrollDown)
                .tvRemoteBar { router.sheet = .tvRemote }
                .onChange(of: TVRemoteCasting.shared.sent) { router.sheet = .tvRemote }
                .transition(.opacity)
            } else {
                OnboardingView {
                    withAnimation(.harbor(0.45)) { settings.hasOnboarded = true }
                }
                .transition(.opacity)
            }
            if FestiveStore.shared.snowOn { SnowfallView() }
        }
        .harborUpdateOffer()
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
                    } else if let page = UserDefaults.standard.string(forKey: "debugRoute"), page.hasPrefix("sheet:page:") {
                        SettingsDebugPage(name: String(page.dropFirst(11))).toolbar { DoneToolbar() }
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
            case .linked:
                NavigationStack { TVRemoteSettingsView().toolbar { DoneToolbar() } }
                    .presentationBackground(Color.canvas)
            case .install(let url):
                AddonInstallSheet(url: url)
                    .presentationDetents([.medium, .large])
                    .presentationBackground(Color.canvas)
            }
        }
        .fullScreenCover(item: $presenter.current) { request in
            PlayerScreen(request: request).alwaysDark()
        }
        .alert("Harbor", isPresented: Binding(get: { router.notice != nil }, set: { if !$0 { router.notice = nil } })) {
            Button("OK") { router.notice = nil }
        } message: { Text(router.notice ?? "") }
        .togetherHost()
        .offlineNotice()
        .onChange(of: ProfileStore.shared.generation) {
            // The new person's addons and account haven't been looked at since the app started.
            if !OfflineMode.shared.isOn { Task { await goOnline() } }
        }
        .onChange(of: OfflineMode.shared.isOn) { _, isOn in
            guard !isOn else { return }
            MangaDownloads.shared.reconnected()
            Task { await goOnline() }
        }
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
            ForeignAddons.shared.syncNovels()
            guard !OfflineMode.shared.isOn else { return }
            await goOnline()
        }
    }

    private func goOnline() async {
        await AddonStore.shared.refreshManifests()
        await StremioAccount.shared.sync()
        DownloadStore.shared.workThroughPlan()
        await DownloadStore.shared.saveMissingExtras()
        await ForeignAddons.shared.checkForUpdates()
        await VideoSites.shared.checkForUpdates()
    }
}

#if DEBUG
/// `-debugRoute sheet:page:appearance` and friends: one settings page on its own, for screenshots.
private struct SettingsDebugPage: View {
    let name: String
    var body: some View {
        switch name {
        case "profiles": ProfilesSettingsView()
        case "github": HarborAccountView()
        case "trackers": TrackersSettingsView()
        case "customize": HomeCustomizeView()
        case "year": YearInReviewView()
        case "sponsorblock": form { SponsorBlockSettingsSection() }
        case "theme": ThemeEditorView(draft: .fromCurrent())
        case "onboarding": OnboardingView {}
        case "metadata": form { SettingsMetadataSection(settings: .shared); MetadataKeysSection() }
        case "interface": form { SettingsInterfaceSection(settings: .shared); HomeRailsSettingsSection() }
        default: form { ThemePickerSection(); CustomThemesSection(); SettingsAppearanceSection(settings: .shared); SettingsInterfaceSection(settings: .shared) }
        }
    }
    private func form(@ViewBuilder _ content: () -> some View) -> some View {
        Form { content() }.formStyle(.grouped).harborList().navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
    }
}
#endif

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
            .navigationDestination(for: LiveTVRoute.self) { _ in LiveTVView().alwaysDark() }
            .navigationDestination(for: BooksRoute.self) { _ in BooksPage() }
            .navigationDestination(for: VideoSitesRoute.self) { $0.destination }
            .navigationDestination(for: SportsRoute.self) { $0.destination }
            .navigationDestination(for: MangaSummary.self) { MangaDetailView(manga: $0) }
            .navigationDestination(for: AniListMangaRoute.self) { MangaDetailView(entry: $0.entry) }
            .navigationDestination(for: MangaSourceRoute.self) { MangaSourceBrowseView(server: $0.server) }
            .navigationDestination(for: MangaNameRoute.self) { MangaOtherSourcesView(title: $0.title) }
            .navigationDestination(for: MangaHistoryRoute.self) { _ in MangaHistoryView() }
            .navigationDestination(for: MangaBookmarksRoute.self) { _ in MangaBookmarksView() }
            .navigationDestination(for: MangaCollectionsRoute.self) { _ in MangaCollectionsView() }
            .navigationDestination(for: MangaUniverse.self) { MangaUniverseView(universe: $0) }
            .navigationDestination(for: MangaCollectionList.self) { MangaCollectionListView(list: $0) }
            .navigationDestination(for: OfflineShowRoute.self) { OfflineShowView(metaId: $0.metaId) }
            .navigationDestination(for: OfflineMangaRoute.self) { OfflineMangaView(mangaId: $0.mangaId) }
            .navigationDestination(for: MangaDownloadsRoute.self) { _ in MangaDownloadsView() }
            .navigationDestination(for: TMDBGridRoute.self) { TMDBGridView(route: $0) }
            .navigationDestination(for: AnimeGridRoute.self) { AnimeGridView(route: $0) }
            .metadataDestinations()
            .navigationDestination(for: BrowseRoute.self) { $0.destination }
            .navigationDestination(for: KidsRoute.self) { _ in KidsView() }
            .navigationDestination(for: KidsWorldRoute.self) { KidsWorldView(franchise: $0.franchise) }
    }
}
