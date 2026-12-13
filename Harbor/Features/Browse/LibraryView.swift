import SwiftUI

/// Library tab: watchlist, custom lists, watch history and the episode calendar behind one segmented control.
struct LibraryView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case watchlist, lists, history, calendar, anilist
        var id: String { rawValue }
        var title: String {
            switch self {
            case .watchlist: "Watchlist"
            case .lists: "Lists"
            case .history: "History"
            case .calendar: "Calendar"
            case .anilist: "AniList"
            }
        }
    }

    @SceneStorage("library.pane") private var pane: Pane = .watchlist

    var body: some View {
        let account = StremioAccount.shared
        // The AniList list exists only while an account is linked.
        let linked = AniListLibrary.shared.isActive && !ParentalStore.shared.hidesAnime
        Group {
            switch pane == .anilist && !linked ? .watchlist : pane {
            case .watchlist: LibraryWatchlistView()
            case .lists: LibraryListsView()
            case .history: LibraryHistoryView()
            case .calendar: LibraryCalendarView()
            case .anilist: AniListLibraryView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Section", selection: $pane) {
                ForEach(Pane.allCases.filter { $0 != .anilist || linked }) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, 8)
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
