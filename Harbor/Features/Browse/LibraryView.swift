import SwiftUI

/// Library tab: watchlist, lists, what was watched, the calendar, and the lists of every linked account.
struct LibraryView: View {
    enum Pane: String, CaseIterable, Identifiable {
        // Books sits early: further along, the tab is off the edge of the screen and nobody finds it.
        case watchlist, lists, books, watched, history, calendar, anilist, trakt, simkl, mal, letterboxd, servers, audiobooks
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
            case .books: "Books"
            case .audiobooks: "Audiobooks"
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
            case .audiobooks: !OwnServerStore.shared.audioServers.isEmpty
            default: true
            }
        }
    }

    @SceneStorage("library.pane") private var pane: Pane = .watchlist
    @State private var shell = LibraryShell()

    var body: some View {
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
            case .servers: MediaServerBrowseView(isPane: true)
            case .books: BooksView()
            case .audiobooks: AudiobooksView()
            }
        }
        .environment(shell)
        .safeAreaInset(edge: .top, spacing: 0) {
            if Studio.library {
                LibraryTop(shell: shell, pane: Binding(get: { shown }, set: { pane = $0 }))
            } else { classicTabs(shown) }
        }
        .harborBackground()
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if Studio.library { studioBar } else { classicBar } }
        .onChange(of: pane) {
            if Studio.library { withAnimation(.studioBase) { shell.scrolled = 0 } } else { Haptics.select() }
        }
        #if DEBUG
        .onAppear { if let name = UserDefaults.standard.string(forKey: "debugLibraryPane"), let p = Pane(rawValue: name) { pane = p; UserDefaults.standard.removeObject(forKey: "debugLibraryPane") } }
        #endif
    }

    private func classicTabs(_ shown: Pane) -> some View {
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

    // MARK: Bar buttons

    @ToolbarContentBuilder private var classicBar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            downloadsLink
            serversLink
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if StremioAccount.shared.isSignedIn { syncButton }
            if Studio.on { LibraryLayoutButton() }
        }
    }

    @ToolbarContentBuilder private var studioBar: some ToolbarContent {
        ToolbarItem(placement: .principal) { LibraryBarTitle(shell: shell) }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if StremioAccount.shared.isSignedIn { syncButton }
            downloadsLink
            serversLink
            NavigationLink { StudioNoticesView() } label: { Image(systemName: "bell") }
                .accessibilityLabel("Notifications")
        }
    }

    private var downloadsLink: some View {
        NavigationLink { DownloadsView() } label: { Image(systemName: "arrow.down.circle") }
            .accessibilityLabel("Downloads")
    }

    private var serversLink: some View {
        NavigationLink { MediaServerBrowseView() } label: { Image(systemName: "server.rack") }
            .accessibilityLabel("Media servers")
    }

    private var syncButton: some View {
        let account = StremioAccount.shared
        return Button {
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

/// Switches the Library between small posters and big pictures. From the old layout it goes straight to the pictures.
private struct LibraryLayoutButton: View {
    @AppStorage(LibraryPictures.key) private var asPictures = false

    var body: some View {
        if AppSettings.shared.classicLibrary {
            Button {
                withAnimation(.studioBase) { asPictures = true; AppSettings.shared.classicLibrary = false }
            } label: { Image(systemName: "rectangle.grid.1x2") }
                .accessibilityLabel("Show big pictures")
        } else {
            StudioIconButton(symbol: asPictures ? "square.grid.3x3" : "rectangle.grid.1x2",
                             label: asPictures ? "Show small posters" : "Show big pictures", size: 36) {
                withAnimation(.studioBase) { asPictures.toggle() }
            }
        }
    }
}

// MARK: - The Studio top

/// What the Library's top knows about the page under it: how far it has scrolled, so the title can slide away while the
/// tabs stay, and how many titles an account's list has.
@MainActor
@Observable
final class LibraryShell {
    nonisolated static let titleHeight: CGFloat = 46
    var scrolled: CGFloat = 0
    var counts: [LibraryView.Pane: Int] = [:]
}

/// Tells the Library's top how far this page has scrolled. Goes on the page's `ScrollView` or `List`.
private struct LibraryScroll: ViewModifier {
    @Environment(LibraryShell.self) private var shell: LibraryShell?

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: CGFloat.self) {
            min(max($0.contentOffset.y + $0.contentInsets.top, 0), LibraryShell.titleHeight)
        } action: { _, y in shell?.scrolled = y }
    }
}

/// Moves with the title as it slides away, or fades out with it.
private struct LibrarySlide: ViewModifier {
    let shell: LibraryShell?
    var fades = false

    func body(content: Content) -> some View {
        let scrolled = shell?.scrolled ?? 0
        content.opacity(fades ? 1 - Double(scrolled / 30) : 1).offset(y: fades ? 0 : -scrolled)
    }
}

private struct LibraryPinned: ViewModifier {
    @Environment(LibraryShell.self) private var shell: LibraryShell?

    func body(content: Content) -> some View { content.background(Color.canvas).modifier(LibrarySlide(shell: shell)) }
}

extension View {
    func libraryScroll() -> some View { modifier(LibraryScroll()) }
    /// For a page's own bar under the tabs, so it follows them up.
    func libraryPinned() -> some View { modifier(LibraryPinned()) }
}

/// "Library 62" and the tabs. Scrolling slides the title under the bar and leaves the tabs.
private struct LibraryTop: View {
    let shell: LibraryShell
    @Binding var pane: LibraryView.Pane

    var body: some View {
        VStack(spacing: 0) {
            StudioPageHeader(title: "Library", count: count) {
                if hasTitles { LibraryLayoutButton() }
            }
                .frame(height: LibraryShell.titleHeight)
                .modifier(LibrarySlide(shell: shell, fades: true))
            ScrollViewReader { bar in
                StudioTabs(options: LibraryView.Pane.allCases.filter(\.isAvailable).map { ($0, $0.title) }, selection: $pane)
                    .onAppear { bar.scrollTo(pane, anchor: .center) }
            }
        }
        .background(Color.canvas)
        .modifier(LibrarySlide(shell: shell))
    }

    /// The pages whose titles the layout button changes. The others are lists of something else.
    private var hasTitles: Bool {
        switch pane {
        case .watchlist, .watched, .trakt, .simkl, .mal, .letterboxd: true
        default: false
        }
    }

    private var count: Int? {
        let library = LibraryStore.shared
        switch pane {
        case .watchlist: return library.watchlist.count
        case .lists: return ListsStore.shared.lists.count
        case .watched: return library.entries.values.filter { !$0.watched.isEmpty }.count
        case .history: return library.history.count
        default: return shell.counts[pane]
        }
    }
}

private struct LibraryBarTitle: View {
    let shell: LibraryShell

    var body: some View {
        let isPast = shell.scrolled > 38
        Text("Library").font(.studio(16, .semibold)).foregroundStyle(Color.ink)
            .opacity(isPast ? 1 : 0)
            .animation(.studioBase, value: isPast)
            .accessibilityHidden(true)
    }
}

// MARK: - Studio titles, as posters or as rows

extension MetaItem {
    /// "2022, Series". A saved title has no year of its own, so it comes from its page when that was opened before.
    @MainActor var libraryLine: String {
        [year ?? AddonStore.shared.cachedMeta(type: type, id: id)?.year, MediaTypes.singular(type)].compactMap { $0 }.joined(separator: ", ")
    }
}

/// "S2 · E5" becomes "S02E05", as everywhere in Studio.
enum LibraryTag {
    static func studio(_ tag: String) -> String {
        tag.replacing(#/S(\d+) · E(\d+)/#) { m in
            String(format: "S%02dE%02d", Int(m.1) ?? 0, Int(m.2) ?? 0)
        }
    }
}

/// One title of a Library page: a poster with two lines under it, or a row, whichever the person picked.
struct LibraryTitleLabel: View {
    let meta: MetaItem
    var detail: String? = nil
    /// Off where every poster would carry the bookmark.
    var showBookmark = true
    @AppStorage(LibraryTitles<EmptyView>.rowsKey) private var asRows = false
    @Environment(\.libraryPictureSize) private var pictureSize

    private var isWatched: Bool { meta.isMovie && LibraryStore.shared.isWatched(metaId: meta.id, videoId: meta.id) }

    var body: some View {
        if let pictureSize { picture(pictureSize) } else if asRows { row } else { poster }
    }

    /// Fills its place: wide artwork, or the poster where the place is upright, with the name along the bottom.
    private func picture(_ size: CGSize) -> some View {
        let isUpright = size.height > size.width, isBig = size.width > 280
        let first = isUpright ? meta.posterURL : meta.heroBackgroundURL ?? meta.posterURL
        let points = min(max(size.width, size.height) * (isUpright ? 1 : 1.2), 520)
        let entry = LibraryStore.shared.entry(meta.id)
        return Color.elevated
            .overlay {
                RemoteImage(url: first, maxPoints: points) {
                    if first != meta.posterURL { RemoteImage(url: meta.posterURL, maxPoints: points) { Color.elevated } } else { Color.elevated }
                }
            }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.82), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meta.name).font(.studio(isBig ? 21 : 14.5, .semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                    Text(detail ?? meta.libraryLine).font(.studio(isBig ? Studio.metaSize : 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    if let p = entry?.progress, !p.upNext, p.fraction > 0.02 {
                        StudioProgressLine(fraction: p.fraction).frame(maxWidth: 160).padding(.top, 5)
                    }
                }
                .padding(isBig ? 16 : 11)
            }
            .overlay(alignment: .topLeading) {
                if showBookmark, entry?.inWatchlist == true {
                    Image(systemName: "bookmark.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .padding(6).background(Studio.onArt, in: Circle()).padding(8)
                } else if isWatched { LibraryCheck().padding(8) }
            }
            .overlay(alignment: .topTrailing) {
                if AppSettings.shared.showRatingsOnPosters, let rating = meta.ratingValue { RatingChip(rating: rating).padding(8) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: LibraryPictures.radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: LibraryPictures.radius, style: .continuous))
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: LibraryPictures.radius, style: .continuous))
    }

    private var poster: some View {
        VStack(alignment: .leading, spacing: 8) {
            PosterImage(meta: meta, showBookmark: showBookmark)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if isWatched, !(showBookmark && LibraryStore.shared.isInWatchlist(meta.id)) { LibraryCheck().padding(6) }
                }
            StudioCardText(title: meta.name, detail: detail ?? meta.libraryLine)
        }
    }

    private var row: some View {
        StudioRow(title: meta.name, detail: detail ?? meta.libraryLine) {
            LibraryThumb(meta: meta, width: 44)
        } trailing: {
            if isWatched { LibraryCheck() }
        }
    }
}

/// The white check of a film that was watched.
struct LibraryCheck: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold)).foregroundStyle(Color.canvasBase)
            .frame(width: 22, height: 22).background(Color.ink, in: Circle())
            .accessibilityLabel("Watched")
    }
}

/// The titles of a Library page. `cell` makes the link around a `LibraryTitleLabel`.
struct LibraryTitles<Cell: View>: View {
    static var rowsKey: String { "library.studio.rows" }

    let metas: [MetaItem]
    /// Room on the right, wider when the letters are there.
    var trailing: CGFloat = Spacing.page
    @ViewBuilder var cell: (MetaItem) -> Cell
    @AppStorage(LibraryTitles<EmptyView>.rowsKey) private var asRows = false
    @AppStorage(LibraryPictures.key) private var asPictures = false
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Group {
            if asPictures {
                LazyVStack(spacing: LibraryPictures.gap) { pictures }
            } else if asRows {
                LazyVStack(alignment: .leading, spacing: 0) { cells }
            } else {
                LazyVGrid(columns: LibraryColumns.posters, spacing: 22) { cells }
            }
        }
        .padding(.leading, Spacing.page).padding(.trailing, trailing)
    }

    private var cells: some View {
        ForEach(Array(metas.enumerated()), id: \.element.id) { index, meta in
            cell(meta)
                .buttonStyle(PressScaleStyle(scale: asRows ? 0.985 : 0.96))
                .studioRise(index)
        }
    }

    private var pictures: some View {
        ForEach(LibraryPictures.rows(metas.count, isWide: width == .regular)) { row in
            Color.clear
                .aspectRatio(row.shape.aspect, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        ForEach(Array(metas[row.range].enumerated()), id: \.element.id) { index, meta in
                            let place = row.shape.place(index, in: geo.size)
                            cell(meta)
                                .environment(\.libraryPictureSize, place.size)
                                .buttonStyle(PressScaleStyle(scale: 0.975))
                                .frame(width: place.width, height: place.height)
                                .offset(x: place.minX, y: place.minY)
                        }
                    }
                }
                .studioRise(row.index)
                .id(row.id)
        }
    }
}

extension EnvironmentValues {
    /// Set by the big pictures layout: how large this title's picture is.
    @Entry var libraryPictureSize: CGSize? = nil
}

/// The layout with big pictures: rows of one, two and three titles in different sizes, names on the pictures.
enum LibraryPictures {
    static let key = "library.studio.pictures"
    static let gap: CGFloat = 12
    static let radius: CGFloat = 14

    /// A row's height for its width, and where its titles go, in parts of the row.
    struct Shape {
        let aspect: CGFloat
        let places: [CGRect]

        func place(_ index: Int, in size: CGSize) -> CGRect {
            let p = places[index], w = size.width + gap, h = size.height + gap
            return CGRect(x: p.minX * w, y: p.minY * h, width: max(p.width * w - gap, 0), height: max(p.height * h - gap, 0))
        }
    }

    struct Row: Identifiable {
        let index: Int
        let range: Range<Int>
        let shape: Shape
        var id: String { "pictures.\(index)" }
    }

    private static let one = Shape(aspect: 16 / 9, places: [CGRect(x: 0, y: 0, width: 1, height: 1)])
    private static let two = side(2, aspect: 2.5)
    private static let uprightLeft = Shape(aspect: 1.36, places: [
        CGRect(x: 0, y: 0, width: 0.47, height: 1), CGRect(x: 0.47, y: 0, width: 0.53, height: 0.5), CGRect(x: 0.47, y: 0.5, width: 0.53, height: 0.5)])
    private static let uprightRight = Shape(aspect: 1.36, places: [
        CGRect(x: 0, y: 0, width: 0.53, height: 0.5), CGRect(x: 0, y: 0.5, width: 0.53, height: 0.5), CGRect(x: 0.53, y: 0, width: 0.47, height: 1)])
    private static let bigLeft = Shape(aspect: 2.5, places: [
        CGRect(x: 0, y: 0, width: 0.66, height: 1), CGRect(x: 0.66, y: 0, width: 0.34, height: 0.5), CGRect(x: 0.66, y: 0.5, width: 0.34, height: 0.5)])
    private static let bigRight = Shape(aspect: 2.5, places: [
        CGRect(x: 0, y: 0, width: 0.34, height: 0.5), CGRect(x: 0, y: 0.5, width: 0.34, height: 0.5), CGRect(x: 0.34, y: 0, width: 0.66, height: 1)])

    private static func side(_ count: Int, aspect: CGFloat) -> Shape {
        let w = 1 / CGFloat(count)
        return Shape(aspect: aspect, places: (0..<count).map { CGRect(x: CGFloat($0) * w, y: 0, width: w, height: 1) })
    }

    /// `isWide` is an iPad or an unfolded phone, where a single picture across would be too tall.
    static func rows(_ count: Int, isWide: Bool) -> [Row] {
        let shapes = isWide ? [bigLeft, side(3, aspect: 5), bigRight, side(3, aspect: 5)] : [one, two, uprightLeft, one, two, uprightRight]
        var rows: [Row] = [], at = 0
        while at < count {
            var shape = shapes[rows.count % shapes.count]
            let left = count - at
            if left < shape.places.count { shape = isWide ? side(left == 1 ? 3 : 2, aspect: left == 1 ? 5 : 3.4) : left == 1 ? one : two }
            let end = min(at + shape.places.count, count)
            rows.append(Row(index: rows.count, range: at..<end, shape: shape))
            at = end
        }
        return rows
    }
}

enum LibraryColumns {
    static let posters = [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)]
}

/// Switches every Library page between posters and rows.
struct LibraryRowsButton: View {
    @AppStorage(LibraryTitles<EmptyView>.rowsKey) private var asRows = false
    @AppStorage(LibraryPictures.key) private var asPictures = false

    var body: some View {
        let isList = asRows && !asPictures
        StudioIconButton(symbol: isList ? "square.grid.2x2" : "list.bullet", label: isList ? "Show as posters" : "Show as a list", size: 36) {
            withAnimation(.studioBase) { asRows = !isList; asPictures = false }
        }
    }
}

/// The line of filters above the titles: pills that scroll, and the posters or list button at the end.
struct LibraryFilterBar<Pills: View>: View {
    var showsRowsButton = true
    @ViewBuilder var pills: () -> Pills

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8, content: pills).padding(.leading, Spacing.page).padding(.trailing, showsRowsButton ? 8 : Spacing.page)
            }
            if showsRowsButton { LibraryRowsButton().padding(.trailing, Spacing.page - 4) }
        }
    }
}

/// The square cover of a list: its first four posters, or one when there are fewer.
struct LibraryMosaic: View {
    let metas: [MetaItem]
    var symbol = "list.bullet"

    var body: some View {
        Color.surface
            .overlay {
                if metas.count >= 4 {
                    VStack(spacing: 2) {
                        HStack(spacing: 2) { tile(metas[0]); tile(metas[1]) }
                        HStack(spacing: 2) { tile(metas[2]); tile(metas[3]) }
                    }
                } else if let first = metas.first { tile(first) } else {
                    Image(systemName: symbol).font(.system(size: 22, weight: .regular)).foregroundStyle(Color.inkSubtle)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .accessibilityHidden(true)
    }

    private func tile(_ meta: MetaItem) -> some View {
        Color.elevated.overlay { RemoteImage(url: meta.posterURL, maxPoints: 220) { Color.elevated } }.clipped()
    }
}

/// The top of a list's page: cover, name and how many titles it has.
struct LibraryListHeader: View {
    let name: String
    let line: String
    var about: String? = nil
    let metas: [MetaItem]

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            LibraryMosaic(metas: metas).frame(width: 116)
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.studio(Studio.titleSize, .semibold)).foregroundStyle(Color.ink).lineLimit(3).minimumScaleFactor(0.75)
                Text(line).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                if let about { Text(about).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).lineLimit(3).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.page)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Posters loading.
struct LibrarySkeleton: View {
    var body: some View {
        LazyVGrid(columns: LibraryColumns.posters, spacing: 22) {
            ForEach(0..<12, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    Skeleton().aspectRatio(2 / 3, contentMode: .fit)
                    Skeleton(radius: 4).frame(width: 84, height: 11)
                    Skeleton(radius: 4).frame(width: 52, height: 10)
                }
            }
        }
        .padding(.horizontal, Spacing.page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

/// A to Z down the right edge. Sliding along it jumps to the first title under each letter.
struct LibraryLetters: View {
    /// The first title under each letter that has any.
    let first: [String: String]
    let jump: (String) -> Void
    @State private var current: String?

    private static let all = ["#"] + (65...90).map { String(UnicodeScalar(UInt8($0))) }
    private static let step: CGFloat = 15
    static let width: CGFloat = 30

    static func letter(of name: String) -> String {
        let c = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).uppercased().first.map(String.init) ?? "#"
        return all.contains(c) ? c : "#"
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.all, id: \.self) { letter in
                Text(letter)
                    .font(.studio(10.5, .medium))
                    .foregroundStyle(first[letter] == nil ? Color.inkSubtle.opacity(0.45) : letter == current ? Color.ink : Color.inkMuted)
                    .frame(width: Self.width, height: Self.step)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { pick(at: Int($0.location.y / Self.step)) }
            .onEnded { _ in current = nil })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Letters")
        .accessibilityValue(current ?? "")
        .accessibilityAdjustableAction { direction in
            let has = Self.all.filter { first[$0] != nil }
            let at = current.flatMap(has.firstIndex) ?? -1
            let next = direction == .increment ? at + 1 : at - 1
            if has.indices.contains(next) { go(to: has[next]) }
        }
    }

    /// The letter under the finger, or the next one that has titles.
    private func pick(at index: Int) {
        let index = min(max(index, 0), Self.all.count - 1)
        guard let letter = Self.all[index...].first(where: { first[$0] != nil }) ?? Self.all[..<index].last(where: { first[$0] != nil }) else { return }
        go(to: letter)
    }

    private func go(to letter: String) {
        guard letter != current, let id = first[letter] else { return }
        current = letter
        Haptics.select()
        jump(id)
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
        .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Studio.on ? .clear : Color.ink.opacity(0.07), lineWidth: 1))
        .accessibilityHidden(true)
    }
}
