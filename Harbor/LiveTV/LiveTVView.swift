import SwiftUI

/// Live TV tab root. Lives inside the app shell's `NavigationStack`.
struct LiveTVView: View {
    @State private var store = LiveTVStore.shared
    @State private var filter: LiveFilter = .all
    @State private var search = ""
    @State private var visible: [LiveChannel] = []
    @State private var resolvedKey: QueryKey?
    @State private var now = Date()
    @State private var editor: LiveTVEditorTarget?
    @State private var showGuide = false
    @State private var showPlaylists = false
    @State private var showGroups = false
    @State private var showRecordings = false
    @State private var showOnDemand = false
    @State private var showReminders = false
    @State private var multiview = MultiviewStore.shared
    // Studio only.
    @State private var pane = LivePane.first
    @State private var isCollapsed = false
    @State private var sheet: LiveSheet?
    @State private var hasRisen = false
    @Environment(\.scenePhase) private var scenePhase

    private struct QueryKey: Hashable {
        var filter: LiveFilter
        var search: String
        var catalog: Int
        var favourites: Int
        var recents: [String]
        var country: String?
    }

    private var queryKey: QueryKey {
        QueryKey(filter: filter, search: search, catalog: store.catalogRevision,
                 favourites: filter == .favourites ? store.favouritesRevision : 0,
                 recents: filter == .recents ? store.recentIDs : filter == .mostWatched ? store.mostWatchedIDs : [],
                 country: store.country)
    }

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        Group {
            if Studio.on { studio } else { classic }
        }
        .harborBackground()
        .task { await store.bootstrap() }
        .task {
            // Keeps "now playing" and progress bars current.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                now = Date()
                store.refreshStale()
            }
        }
        .sheet(item: $editor) { LiveTVPlaylistEditor(target: $0) }
        .sheet(isPresented: $showPlaylists) {
            NavigationStack { LiveTVPlaylistsView(showsDone: true) }
        }
        .navigationDestination(isPresented: $showOnDemand) { LiveOnDemandView() }
        .sheet(isPresented: $showReminders) { NavigationStack { LiveRemindersView() } }
        .sheet(isPresented: $showGroups) {
            NavigationStack { LiveTVGroupsView() }
        }
        .navigationDestination(isPresented: $showGuide) { LiveTVGuideView(filter: $filter) }
        .navigationDestination(isPresented: $showRecordings) { RecordingsView() }
        .fullScreenCover(isPresented: $multiview.isPresented) { MultiviewScreen() }
        .alert("This channel can't be played", isPresented: playbackAlert, presenting: store.playbackError) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text([error.errorDescription, error.recoverySuggestion].compactMap { $0 }.joined(separator: " "))
        }
        .onChange(of: store.visibleGroups) { _, groups in
            // The selected group can disappear after a refresh or when it is hidden.
            if case .group(let name) = filter, !groups.contains(where: { $0.name == name }) { filter = .all }
        }
    }

    private var classic: some View {
        Group {
            if store.playlists.isEmpty {
                LiveTVEmptyState { editor = .add($0) }
            } else {
                browse
            }
        }
        .navigationTitle("Live TV")
        .toolbar { toolbar }
    }

    private var playbackAlert: Binding<Bool> {
        Binding(get: { store.playbackError != nil }, set: { if !$0 { store.playbackError = nil } })
    }

    // MARK: Browse

    private var browse: some View {
        Group {
            if showsSkeleton {
                LiveTVSkeletonList(grid: store.layout == .grid)
            } else if store.layout == .grid {
                grid
            } else {
                list
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LiveTVChipsBar(filter: $filter, dimmed: isSearching) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Channels collected with "Add to Multiview" wait here until the user opens it.
            if !multiview.tiles.isEmpty, !multiview.isPresented {
                MultiviewQueueBar()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.harbor(), value: multiview.tiles.isEmpty)
        .searchable(text: $search, prompt: "Search channels")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .task(id: queryKey) { await resolve() }
        .animation(.harbor(), value: store.layout)
    }

    private func resolve() async {
        let key = queryKey
        // Debounce typing; everything else applies at once.
        if resolvedKey != nil, resolvedKey?.search != key.search, !key.search.isEmpty {
            try? await Task.sleep(for: .milliseconds(180))
            if Task.isCancelled { return }
        }
        let result = await store.channels(for: key.filter, search: key.search)
        if Task.isCancelled { return }
        if result != visible { visible = result }
        resolvedKey = key
    }

    private var showsSkeleton: Bool {
        guard store.isReady, let resolvedKey else { return true }
        // The catalog changed and the new result isn't in yet: don't flash "No channels".
        if visible.isEmpty, resolvedKey.catalog != store.catalogRevision { return true }
        return store.catalog.channels.isEmpty && store.isLoading
    }

    private var list: some View {
        List {
            statusRows
            if visible.isEmpty {
                emptyResult
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                if isSearching {
                    Text("\(visible.count.formatted()) \(visible.count == 1 ? "channel" : "channels") across all groups")
                        .font(.footnote)
                        .foregroundStyle(Color.inkSubtle)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 8, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
                }
                ForEach(visible) { channel in
                    Button {
                        play(channel)
                    } label: {
                        LiveChannelRow(channel: channel, now: now)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 0, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.edgeSoft)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 64 }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) { favouriteButton(channel).tint(Color.accent) }
                    .contextMenu { channelMenu(channel) }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.refreshAll() }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                statusRows
                if visible.isEmpty {
                    emptyResult
                } else {
                    LazyVGrid(columns: LiveTVMetrics.gridColumns, spacing: 16) {
                        ForEach(visible) { channel in
                            Button {
                                play(channel)
                            } label: {
                                LiveChannelTile(channel: channel, now: now)
                            }
                            .buttonStyle(.pressScale)
                            .contextMenu { channelMenu(channel) }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.refreshAll() }
    }

    /// Error banners and "updating" lines shared by list and grid.
    @ViewBuilder
    private var statusRows: some View {
        if !isSearching, LiveSuggestions.shared.shouldAsk {
            LiveSuggestionsCard { if Studio.on { withAnimation(.studioBase) { pane = .sources } } else { showPlaylists = true } }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 10, leading: Spacing.page, bottom: 6, trailing: Spacing.page))
        }
        ForEach(store.failedPlaylists, id: \.playlist.id) { item in
            LiveTVErrorBanner(title: "Couldn't update \u{201C}\(item.playlist.name)\u{201D}", error: item.error,
                              isRetrying: store.loadingPlaylists.contains(item.playlist.id)) {
                Task { await store.refresh(item.playlist.id, forceGuide: true) }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 10, leading: Spacing.page, bottom: 2, trailing: Spacing.page))
        }
        if store.isLoading, !store.catalog.channels.isEmpty {
            LiveTVStatusLine(text: "Updating channels\u{2026}")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 10, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
        } else if store.isGuideLoading {
            LiveTVStatusLine(text: "Updating the guide\u{2026}")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 10, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
        }
    }

    @ViewBuilder
    private var emptyResult: some View {
        let content: (symbol: String, title: String, message: String) = {
            if isSearching { return ("magnifyingglass", "No channels match \u{201C}\(search)\u{201D}", "Check the spelling, or try part of the name.") }
            switch filter {
            case .favourites: return ("star", "No favorites yet", "Swipe a channel to the left, or touch and hold it, to add it here.")
            case .mostWatched: return ("flame", "Nothing here yet", "Channels you play more than once appear here.")
            case .networks: return ("antenna.radiowaves.left.and.right", "No big networks found", "None of your channels matches one of the main networks.")
            case .recents: return ("clock", "Nothing watched yet", "Channels you play appear here.")
            default:
                if !store.failedPlaylists.isEmpty { return ("tv.slash", "No channels loaded", "Fix the playlist above, then pull down to refresh.") }
                return ("tv", "No channels here", "Pull down to refresh, or check that this playlist contains live channels.")
            }
        }()
        if Studio.on {
            StudioEmpty(symbol: content.symbol, title: content.title, message: content.message).frame(minHeight: 340)
        } else {
        VStack(spacing: 10) {
            Image(systemName: content.symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Color.inkSubtle)
                .accessibilityHidden(true)
            Text(content.title).font(.headline).foregroundStyle(Color.ink).multilineTextAlignment(.center)
            Text(content.message).font(.subheadline).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 56)
        }
    }

    // MARK: Actions

    private func play(_ channel: LiveChannel) {
        Haptics.tap()
        store.play(channel, in: visible)
    }

    private func favouriteButton(_ channel: LiveChannel) -> some View {
        let favourite = store.isFavourite(channel)
        return Button {
            Haptics.select()
            store.toggleFavourite(channel)
        } label: {
            Label(favourite ? "Remove from Favorites" : "Add to Favorites", systemImage: favourite ? "star.slash" : "star")
        }
    }

    @ViewBuilder
    private func channelMenu(_ channel: LiveChannel) -> some View {
        Button("Play", systemImage: "play") { play(channel) }
        if Studio.on { Button("Channel details", systemImage: "info.circle") { sheet = LiveSheet(channel: channel, list: visible) } }
        favouriteButton(channel)
        MultiviewMenuButton(channel: channel)
        if channel.group != LiveChannel.uncategorized || store.visibleGroups.count > 1 {
            Button("Show \u{201C}\(channel.group)\u{201D}", systemImage: "square.stack") {
                search = ""
                filter = .group(channel.group)
            }
            Button("Hide \u{201C}\(channel.group)\u{201D}", systemImage: "eye.slash") {
                if filter == .group(channel.group) { filter = .all }
                store.setGroup(channel.group, hidden: true)
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if !store.playlists.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Haptics.tap()
                    multiview.present()
                } label: {
                    Label("Multiview", systemImage: "rectangle.split.2x2")
                }
                .accessibilityLabel("Multiview")

                Button {
                    showGuide = true
                } label: {
                    Label("TV guide", systemImage: "calendar.day.timeline.left")
                }
                .accessibilityLabel("TV guide")

                Button {
                    Haptics.select()
                    store.layout = store.layout == .list ? .grid : .list
                } label: {
                    Label(store.layout == .list ? "Show as grid" : "Show as list",
                          systemImage: store.layout == .list ? "square.grid.2x2" : "list.bullet")
                }
                .accessibilityLabel(store.layout == .list ? "Show as grid" : "Show as list")

                Menu {
                    if store.playlists.count > 1 {
                        Picker("Playlist", selection: activePlaylist) {
                            Text("All playlists").tag(String?.none)
                            ForEach(store.playlists.filter { $0.isOn && $0.hasChannels }) { Text($0.name).tag(String?.some($0.id)) }
                        }
                        .pickerStyle(.inline)
                    }
                    if store.catalog.countries.count > 1 {
                        Menu {
                            Picker("Country", selection: Binding(get: { store.country }, set: { store.setCountry($0) })) {
                                Text("All countries").tag(String?.none)
                                ForEach(store.catalog.countries) { Text("\($0.name) (\($0.count.formatted()))").tag(String?.some($0.code)) }
                            }
                        } label: {
                            Label(store.catalog.countries.first { $0.code == store.country }?.name ?? "Country", systemImage: "globe")
                        }
                    }
                    Section {
                        Button("On demand", systemImage: "film.stack") { showOnDemand = true }
                        Button("Reminders", systemImage: "bell") { showReminders = true }
                        Button("Recordings", systemImage: "record.circle") { showRecordings = true }
                    }
                    Section {
                        Button("Add playlist", systemImage: "plus") { editor = .add(.m3uURL) }
                        Button("Playlists", systemImage: "list.bullet.rectangle") { showPlaylists = true }
                        Button("Groups", systemImage: "square.stack") { showGroups = true }
                    }
                    Section {
                        Button("Refresh now", systemImage: "arrow.clockwise") { Task { await store.refreshAll() } }
                            .disabled(store.isLoading)
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
    }

    private var activePlaylist: Binding<String?> {
        Binding(get: { store.activePlaylistID }, set: { store.setActivePlaylist($0) })
    }
}

// MARK: - Studio

/// The panes of the Studio page.
enum LivePane: String, CaseIterable, Hashable {
    case guide, channels, onDemand, recordings, sources

    var title: String {
        switch self {
        case .guide: "Guide"
        case .channels: "Channels"
        case .onDemand: "On demand"
        case .recordings: "Recordings"
        case .sources: "Sources"
        }
    }

    /// `-debugLivePane channels` opens another pane, for screenshots.
    static var first: LivePane {
        #if DEBUG
        UserDefaults.standard.string(forKey: "debugLivePane").flatMap(LivePane.init(rawValue:)) ?? .guide
        #else
        .guide
        #endif
    }
}

/// The channel whose details are open, and the list it was picked from.
private struct LiveSheet: Identifiable {
    let channel: LiveChannel
    let list: [LiveChannel]
    var id: String { channel.id }
}

extension LiveTVView {
    @ViewBuilder
    private var studio: some View {
        if store.playlists.isEmpty {
            LiveTVEmptyState { editor = .add($0) }
        } else {
            ZStack { studioPane.transition(.opacity) }
                .safeAreaInset(edge: .top, spacing: 0) { studioHeader }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !multiview.tiles.isEmpty, !multiview.isPresented {
                        MultiviewQueueBar().transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.studioPage, value: multiview.tiles.isEmpty)
                .navigationTitle("Live TV")
                .toolbarTitleDisplayMode(.inline)
                .toolbar { studioToolbar }
                .onChange(of: pane) { isCollapsed = false }
                .sheet(item: $sheet) { studioSheet($0) }
        }
    }

    @ViewBuilder
    private var studioPane: some View {
        switch pane {
        case .guide:
            LiveTVGuideView(filter: $filter, search: $search, isCollapsed: $isCollapsed,
                            details: { sheet = LiveSheet(channel: $0, list: $1) }, openSources: { withAnimation(.studioBase) { pane = .sources } })
        case .channels: studioChannels
        case .onDemand: LiveOnDemandView(isCollapsed: $isCollapsed)
        case .recordings: RecordingsView(isEmbedded: true, isCollapsed: $isCollapsed)
        case .sources: LiveTVPlaylistsView(isEmbedded: true, isCollapsed: $isCollapsed)
        }
    }

    /// The title gives way to the content once it scrolls; the tabs stay.
    private var studioHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isCollapsed {
                StudioPageHeader(title: "Live TV", count: store.catalog.channels.count,
                                 caption: now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .padding(.bottom, 6)
                    .transition(.opacity)
            }
            StudioTabs(options: LivePane.allCases.map { ($0, $0.title) }, selection: $pane)
        }
        .background(Color.canvas.ignoresSafeArea(edges: .top))
    }

    @ToolbarContentBuilder
    private var studioToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text("Live TV").font(.studio(16, .semibold)).foregroundStyle(Color.ink)
                .opacity(isCollapsed ? 1 : 0).accessibilityHidden(true)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Multiview", systemImage: "rectangle.split.2x2") {
                Haptics.tap()
                multiview.present()
            }
            Menu {
                Section {
                    Button("Reminders", systemImage: "bell") { showReminders = true }
                    Button("Groups", systemImage: "square.stack") { showGroups = true }
                }
                Section {
                    Button("Add playlist", systemImage: "plus") { editor = .add(.m3uURL) }
                    Button("Refresh now", systemImage: "arrow.clockwise") { Task { await store.refreshAll() } }
                        .disabled(store.isLoading)
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .accessibilityLabel("More")
        }
    }

    // MARK: Channels

    private var studioChannels: some View {
        Group {
            if showsSkeleton {
                LiveTVSkeletonList(grid: store.layout == .grid)
            } else if store.layout == .grid {
                studioGrid.studioFade()
            } else {
                studioList.studioFade()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    LiveSearchField(text: $search, prompt: "Search channels").padding(.trailing, 4)
                    LiveSourceMenu()
                    StudioIconButton(symbol: store.layout == .list ? "square.grid.2x2" : "list.bullet",
                                     label: store.layout == .list ? "Show as grid" : "Show as list", size: 38) {
                        withAnimation(.studioBase) { store.layout = store.layout == .list ? .grid : .list }
                    }
                }
                .padding(.horizontal, Spacing.page)
                .padding(.top, 8)
                LiveTVChipsBar(filter: $filter, dimmed: isSearching)
            }
            .background(Color.canvas)
        }
        .task(id: queryKey) { await resolve() }
        .task {
            // Only what is there at the start rises; rows that scroll back in are simply there.
            try? await Task.sleep(for: .seconds(1.2))
            hasRisen = true
        }
    }

    private func rise(_ channel: LiveChannel) -> Int {
        hasRisen ? 99 : visible.prefix(9).firstIndex { $0.id == channel.id } ?? 99
    }

    @ViewBuilder
    private var searchCount: some View {
        if isSearching {
            Text("\(visible.count.formatted()) \(visible.count == 1 ? "channel" : "channels") across all groups")
                .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
        }
    }

    private var studioList: some View {
        List {
            statusRows
            if visible.isEmpty {
                emptyResult
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                if isSearching {
                    searchCount
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: Spacing.page, bottom: 2, trailing: Spacing.page))
                }
                ForEach(visible) { channel in
                    studioRow(channel)
                        .studioRise(rise(channel))
                        .listRowInsets(EdgeInsets(top: 0, leading: Spacing.page, bottom: 0, trailing: 6))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) { favouriteButton(channel).tint(Color.raised) }
                        .contextMenu { channelMenu(channel) }
                }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .liveHeaderCollapse($isCollapsed)
        .refreshable { await store.refreshAll() }
    }

    private func studioRow(_ channel: LiveChannel) -> some View {
        HStack(spacing: 0) {
            Button { play(channel) } label: { LiveChannelRow(channel: channel, now: now) }
                .buttonStyle(StudioDimStyle())
            Button {
                Haptics.tap()
                sheet = LiveSheet(channel: channel, list: visible)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.inkMuted)
                    .frame(width: 44, height: 56).contentShape(Rectangle())
            }
            .buttonStyle(StudioDimStyle())
            .accessibilityLabel("Details for \(channel.name)")
        }
    }

    private var studioGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                statusRows
                if visible.isEmpty {
                    emptyResult
                } else {
                    searchCount
                    LazyVGrid(columns: LiveTVMetrics.gridColumns, spacing: 20) {
                        ForEach(visible) { channel in
                            Button { play(channel) } label: { LiveChannelTile(channel: channel, now: now) }
                                .buttonStyle(.pressScale)
                                .contextMenu { channelMenu(channel) }
                                .studioRise(rise(channel))
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .liveHeaderCollapse($isCollapsed)
        .refreshable { await store.refreshAll() }
    }

    // MARK: Sheets

    private func studioSheet(_ item: LiveSheet) -> some View {
        LiveChannelSheet(
            channel: item.channel,
            watch: { picked in
                sheet = nil
                Haptics.tap()
                store.play(picked, in: item.list)
            },
            showGroup: {
                sheet = nil
                search = ""
                filter = .group(item.channel.group)
                withAnimation(.studioBase) { pane = .channels }
            },
            hideGroup: {
                sheet = nil
                if filter == .group(item.channel.group) { filter = .all }
                store.setGroup(item.channel.group, hidden: true)
            })
    }
}

/// The dark search pill above channels, the guide and films.
struct LiveSearchField: View {
    @Binding var text: String
    let prompt: String
    var startsFocused = false
    /// Adds a cross that also closes an empty field.
    var close: (() -> Void)? = nil
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Color.inkMuted))
                .font(.studio(Studio.bodySize)).foregroundStyle(Color.ink)
                .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                .focused($isFocused)
            if !text.isEmpty || close != nil {
                Button {
                    text = ""
                    close?()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkMuted)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(StudioDimStyle())
                .accessibilityLabel(text.isEmpty ? "Close search" : "Clear search")
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, text.isEmpty && close == nil ? 13 : 0)
        .frame(height: 44)
        .background { Capsule().fill(Color.elevated).frame(height: 38) }
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .onAppear { if startsFocused { isFocused = true } }
    }
}

/// Which playlist and country the channels come from. White while it narrows the list.
struct LiveSourceMenu: View {
    private let store = LiveTVStore.shared

    var body: some View {
        let playlists = store.playlists.filter { $0.isOn && $0.hasChannels }
        let countries = store.catalog.countries
        if store.playlists.count > 1 || countries.count > 1 {
            Menu {
                if store.playlists.count > 1 {
                    Picker("Playlist", selection: Binding(get: { store.activePlaylistID }, set: { store.setActivePlaylist($0) })) {
                        Text("All playlists").tag(String?.none)
                        ForEach(playlists) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    .pickerStyle(.inline)
                }
                if countries.count > 1 {
                    Menu {
                        Picker("Country", selection: Binding(get: { store.country }, set: { store.setCountry($0) })) {
                            Text("All countries").tag(String?.none)
                            ForEach(countries) { Text("\($0.name) (\($0.count.formatted()))").tag(String?.some($0.code)) }
                        }
                    } label: {
                        Label(countries.first { $0.code == store.country }?.name ?? "Country", systemImage: "globe")
                    }
                }
            } label: {
                StudioIcon(symbol: "line.3.horizontal.decrease", size: 38, isOn: store.activePlaylistID != nil || store.country != nil)
            }
            .accessibilityLabel("Playlist and country")
        }
    }
}

/// Tells the page's header when the content below has moved. The two limits lie further apart than the title is tall, so
/// hiding it can't bring it straight back.
private struct LiveHeaderCollapse: ViewModifier {
    @Binding var isCollapsed: Bool

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: Int.self) {
            let y = $0.contentOffset.y + $0.contentInsets.top
            return y > 110 ? 1 : y < 6 ? -1 : 0
        } action: { _, side in
            guard side != 0, isCollapsed != (side > 0) else { return }
            withAnimation(.studioBase) { isCollapsed = side > 0 }
        }
    }
}

extension View {
    /// A row straight on the page: no card, no line.
    func liveFlatRow(top: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = Spacing.page) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: Spacing.page, bottom: bottom, trailing: trailing))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    func liveHeaderCollapse(_ isCollapsed: Binding<Bool>) -> some View { modifier(LiveHeaderCollapse(isCollapsed: isCollapsed)) }
}

/// The system's empty page in the classic look, Studio's in Studio.
struct LiveEmpty: View {
    let title: String
    let symbol: String
    var message: String? = nil

    var body: some View {
        if Studio.on {
            StudioEmpty(symbol: symbol, title: title, message: message ?? "")
        } else {
            ContentUnavailableView(title, systemImage: symbol, description: message.map { Text($0) })
        }
    }
}

// MARK: - Empty state

/// Shown until the first playlist is added.
struct LiveTVEmptyState: View {
    let add: (LivePlaylistKind) -> Void
    private let suggestions = LiveSuggestions.shared

    @ScaledMetric(relativeTo: .largeTitle) private var headline: CGFloat = 34

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioPageHeader(title: "Live TV", caption: "Free channels, or a playlist of your own").padding(.bottom, 30)
                if !suggestions.missing.isEmpty {
                    studioIntro("Want free channels?", "Pick a list to start watching. They are made by other people, and nothing is added until you say so.")
                    VStack(spacing: 2) {
                        ForEach(Array(suggestions.missing.enumerated()), id: \.element.id) { index, suggestion in
                            LiveSuggestionRow(suggestion: suggestion).studioRise(index)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                    .padding(.bottom, 34)
                }
                studioIntro("Bring your own channels", "Add a playlist from your TV provider and Harbor turns it into a channel list with a programme guide.")
                VStack(spacing: 2) {
                    studioSource(.m3uURL, "M3U link", "A web address ending in .m3u or .m3u8")
                    studioSource(.xtream, "Xtream Codes", "Server, username and password")
                    studioSource(.m3uFile, "File", "An .m3u file from Files, or pasted text")
                }
                .padding(.horizontal, Spacing.page)
                Button { add(.m3uURL) } label: { Label("Add playlist", systemImage: "plus") }
                    .buttonStyle(.studio(.primary))
                    .padding(.horizontal, Spacing.page)
                    .padding(.top, 16)
                Text("Harbor doesn't have channels or subscriptions of its own. Only add sources you have the right to watch.")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.page)
                    .padding(.top, 18)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .studioBarTitle("Live TV")
    }

    private func studioIntro(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.studio(Studio.sectionSize, .semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Text(detail).font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Spacing.page)
        .padding(.bottom, 10)
    }

    private func studioSource(_ kind: LivePlaylistKind, _ title: String, _ detail: String) -> some View {
        Button { add(kind) } label: {
            StudioRow(title: title, detail: detail) { LiveSymbolTile(symbol: kind.symbol) } trailing: {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.inkSubtle).accessibilityHidden(true)
            }
        }
        .buttonStyle(StudioDimStyle())
        .accessibilityElement(children: .combine)
    }

    private var classic: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(Color.accentSoft).frame(width: 88, height: 88)
                    Image(systemName: "tv")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(Color.accent)
                }
                .padding(.bottom, 24)
                .accessibilityHidden(true)

                if !suggestions.missing.isEmpty {
                    Text("Want free channels?")
                        .font(.display(min(headline, 44), weight: .medium))
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 10)
                    Text("Pick a list to start watching. They are made by other people, and nothing is added until you say so.")
                        .font(.body)
                        .foregroundStyle(Color.inkMuted)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 20)
                    VStack(spacing: 0) {
                        ForEach(suggestions.missing) { suggestion in
                            LiveSuggestionRow(suggestion: suggestion).padding(.horizontal, 14).padding(.vertical, 8)
                            if suggestion != suggestions.missing.last { Divider().overlay(Color.edgeSoft).padding(.leading, 62) }
                        }
                    }
                    .harborCard()
                    .padding(.bottom, 40)
                }

                Text("Bring your own channels")
                    .font(.display(min(headline, 44), weight: .medium))
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 10)

                Text("Add a playlist from your TV provider and Harbor turns it into a channel list with a programme guide.")
                    .font(.body)
                    .foregroundStyle(Color.inkMuted)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 28)

                VStack(spacing: 0) {
                    source("link", "M3U link", "A web address ending in .m3u or .m3u8")
                    Divider().overlay(Color.edgeSoft).padding(.leading, 52)
                    source("server.rack", "Xtream Codes", "Server, username and password")
                    Divider().overlay(Color.edgeSoft).padding(.leading, 52)
                    source("doc.text", "File", "An .m3u file from Files, or pasted text")
                }
                .harborCard()
                .padding(.bottom, 28)

                Button { add(.m3uURL) } label: {
                    Label("Add playlist", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryPillStyle(tint: .accent, foreground: .onAccent))
                .padding(.bottom, 16)

                Text("Harbor doesn't have channels or subscriptions of its own. Only add sources you have the right to watch.")
                    .font(.footnote)
                    .foregroundStyle(Color.inkSubtle)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 24)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func source(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.inkMuted)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Text(detail).font(.footnote).foregroundStyle(Color.inkMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Groups

/// Show or hide groups. Hidden groups disappear from the chips, from "All" and from search.
struct LiveTVGroupsView: View {
    @State private var store = LiveTVStore.shared
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private var groups: [LiveGroup] {
        let needle = LiveTVText.fold(search.trimmingCharacters(in: .whitespaces))
        return needle.isEmpty ? store.orderedGroups : store.orderedGroups.filter { LiveTVText.fold($0.name).contains(needle) }
    }

    var body: some View {
        List {
            Section {
                ForEach(groups) { group in
                    Toggle(isOn: binding(group.name)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.isPinned(group.name) ? "\(Image(systemName: "pin.fill")) \(group.name)" : "\(group.name)").foregroundStyle(Color.ink)
                            Text("\(group.count.formatted()) \(group.count == 1 ? "channel" : "channels")")
                                .font(.footnote)
                                .foregroundStyle(Color.inkSubtle)
                        }
                    }
                    .tint(Color.accent)
                    .harborRows()
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button(store.isPinned(group.name) ? "Unpin" : "Pin", systemImage: "pin") { store.togglePinned(group.name) }.tint(Studio.on ? Color.raised : Color.accent)
                    }
                }
                .onMove(perform: search.isEmpty ? { store.moveGroups(from: $0, to: $1) } : nil)
            } footer: {
                Text("Swipe right to pin a group to the front, or touch and hold it to move it. Groups that are switched off are left out of All, search and the guide. Favorites stay visible.")
            }
        }
        .scrollContentBackground(.hidden)
        .harborBackground()
        .searchable(text: $search, prompt: "Search groups")
        .navigationTitle("Groups")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Show all") { store.showAllGroups() }.disabled(store.hiddenGroups.isEmpty)
            }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .overlay {
            if groups.isEmpty {
                LiveEmpty(title: search.isEmpty ? "No groups" : "No groups match", symbol: "square.stack",
                          message: search.isEmpty ? "Groups appear once a playlist has loaded." : "Try a shorter name.")
            }
        }
    }

    private func binding(_ name: String) -> Binding<Bool> {
        Binding(get: { !store.isHidden(name) }, set: { store.setGroup(name, hidden: !$0) })
    }
}
