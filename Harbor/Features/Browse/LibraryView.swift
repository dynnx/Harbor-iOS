import SwiftUI

/// Library tab: watchlist, lists, what was watched, the calendar, and the lists of every linked account.
struct LibraryView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case watchlist, lists, watched, history, calendar, anilist, trakt, simkl, mal, letterboxd, servers
        var id: String { rawValue }
        var title: String {
            switch self {
            case .watchlist: "Watchlist"
            case .lists: "Lists"
            case .watched: "Watched"
            case .history: "History"
            case .calendar: "Calendar"
            case .anilist: "AniList"
            case .trakt: "Trakt"
            case .simkl: "Simkl"
            case .mal: "MyAnimeList"
            case .letterboxd: "Letterboxd"
            case .servers: "My servers"
            }
        }
        /// An account's own list is only there while the account is linked.
        @MainActor var isAvailable: Bool {
            switch self {
            case .anilist: AniListLibrary.shared.isActive && !ParentalStore.shared.hidesAnime
            case .trakt: TraktStore.shared.isConnected
            case .simkl: SimklStore.shared.isConnected
            case .mal: MALStore.shared.isConnected && !ParentalStore.shared.hidesAnime
            case .letterboxd: LetterboxdStore.shared.isConnected
            case .servers: !MediaServerStore.shared.connections.isEmpty
            default: true
            }
        }
    }

    @SceneStorage("library.pane") private var pane: Pane = .watchlist

    var body: some View {
        let account = StremioAccount.shared
        let shown = pane.isAvailable ? pane : .watchlist
        Group {
            switch shown {
            case .watchlist: LibraryWatchlistView()
            case .lists: LibraryListsView()
            case .watched: LibraryWatchedView()
            case .history: LibraryHistoryView()
            case .calendar: LibraryCalendarView()
            case .anilist: AniListLibraryView()
            case .trakt: LibraryAccountView(account: .trakt)
            case .simkl: LibraryAccountView(account: .simkl)
            case .mal: LibraryAccountView(account: .mal)
            case .letterboxd: LibraryAccountView(account: .letterboxd)
            case .servers: MediaServerBrowseView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ScrollViewReader { bar in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Pane.allCases.filter(\.isAvailable)) { p in
                            Chip(title: p.title, isSelected: p == shown) { withAnimation(.harbor()) { pane = p } }.id(p)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .onChange(of: pane, initial: true) { withAnimation(.harbor()) { bar.scrollTo(pane) } }
            }
            .padding(.vertical, 4)
            .background(Color.canvas)
        }
        .harborBackground()
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                NavigationLink { DownloadsView() } label: { Image(systemName: "arrow.down.circle") }
                    .accessibilityLabel("Downloads")
                NavigationLink { MediaServerBrowseView() } label: { Image(systemName: "server.rack") }
                    .accessibilityLabel("Media servers")
            }
            if account.isSignedIn {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await account.sync() }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: account.isSyncing)
                    }
                    .disabled(account.isSyncing)
                    .accessibilityLabel(account.isSyncing ? "Syncing with Stremio" : "Sync with Stremio")
                }
            }
        }
        .onChange(of: pane) { Haptics.select() }
        #if DEBUG
        .onAppear { if let name = UserDefaults.standard.string(forKey: "debugLibraryPane"), let p = Pane(rawValue: name) { pane = p; UserDefaults.standard.removeObject(forKey: "debugLibraryPane") } }
        #endif
    }
}

/// Small poster thumbnail shared by history and calendar rows.
struct LibraryThumb: View {
    let meta: MetaItem
    var width: CGFloat = 50

    var body: some View {
        RemoteImage(url: meta.posterURL, maxPoints: 120) {
            ZStack {
                Color.elevated
                Image(systemName: MediaTypes.symbol(meta.type))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.inkSubtle)
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Color.ink.opacity(0.07), lineWidth: 1))
        .accessibilityHidden(true)
    }
}
