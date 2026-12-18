import SwiftUI

/// Discover tab: pick a type, a catalog and (optionally) a genre, then scroll an endless poster grid.
struct DiscoverView: View {
    @AppStorage("discover.type") private var storedType = ""
    @AppStorage("discover.catalog") private var storedCatalog = ""
    @AppStorage("discover.genre") private var storedGenre = ""
    @AppStorage("discover.genresExpanded") private var genresExpanded = true
    @AppStorage("discover.page") private var page = "foryou"

    // Everything below is derived from the stored selection and validated against the installed
    // addons, so removing an addon never leaves the screen pointing at a catalog that is gone.
    private var types: [String] { AddonStore.shared.catalogTypes }
    private var selectedType: String? { types.contains(storedType) ? storedType : types.first }
    private var catalogs: [CatalogRef] { selectedType.map { AddonStore.shared.discoverCatalogs(type: $0) } ?? [] }
    private var selectedRef: CatalogRef? { catalogs.first { $0.id == storedCatalog } ?? catalogs.first }
    private var selectedGenre: String? {
        guard let catalog = selectedRef?.catalog else { return nil }
        let options = catalog.genreOptions
        if options.contains(storedGenre) { return storedGenre }
        return catalog.requiresGenre ? options.first : nil
    }

    var body: some View {
        Group {
            if OfflineMode.shared.isOn { NeedsConnectionView(title: "Discover needs a connection") } else { online }
        }
        .harborBackground()
        .navigationTitle("Discover")
    }

    @ViewBuilder private var online: some View {
        if Studio.on { studio } else { classic }
    }

    // MARK: Studio

    private static let panes = [("foryou", "For you"), ("catalogs", "Catalogs")]

    /// The title and the two panes, on the artwork or on the page.
    private func studioHeader(onArt: Bool) -> some View {
        StudioPageHeader(title: "Discover") { StudioSegments(options: Self.panes, selection: $page, onArt: onArt) }
    }

    private var studio: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if page == "foryou" {
                        DiscoverForYou(links: AnyView(studioLinks), header: { AnyView(studioHeader(onArt: $0)) }, topInset: geo.safeAreaInsets.top)
                    } else {
                        studioHeader(onArt: false).padding(.bottom, 10)
                        catalogBrowser
                    }
                }
                .padding(.bottom, 28)
            }
            .studioBarTitle("Discover")
        }
    }

    /// The other pages as an even set of tiles, then the ways to filter titles as one row of smaller ones.
    private var studioLinks: some View {
        VStack(alignment: .leading, spacing: 6) {
            DiscoverPages {
                NavigationLink(value: BooksRoute()) { DiscoverPageButton(title: "Books", symbol: "books.vertical") }
                if !ParentalStore.shared.hidesLiveTV {
                    NavigationLink(value: LiveTVRoute()) { DiscoverPageButton(title: "Live TV", symbol: "tv") }
                }
                NavigationLink(value: SportsRoute.hub) { DiscoverPageButton(title: "Sports", symbol: "sportscourt") }
                NavigationLink(value: KidsRoute()) { DiscoverPageButton(title: "Kids", symbol: "teddybear") }
                NavigationLink(value: AwardsRoute()) { DiscoverPageButton(title: "Awards", symbol: "trophy") }
                if !VideoSites.shared.usable.isEmpty {
                    NavigationLink(value: VideoSitesRoute.hub) { DiscoverPageButton(title: "Video sites", symbol: "play.rectangle.on.rectangle") }
                } else {
                    NavigationLink(value: BrowseRoute.lists) { DiscoverPageButton(title: "Lists", symbol: "list.number") }
                }
            }
            .padding(.horizontal, Spacing.page)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    NavigationLink(value: BrowseRoute.moods) { DiscoverTile(title: "Moods", symbol: "theatermasks") }
                    NavigationLink(value: BrowseRoute.collections) { DiscoverTile(title: "Collections", symbol: "square.stack") }
                    NavigationLink(value: BrowseRoute.brands(.studio)) { DiscoverTile(title: "Studios", symbol: "building.2") }
                    NavigationLink(value: BrowseRoute.brands(.network)) { DiscoverTile(title: "Networks", symbol: "antenna.radiowaves.left.and.right") }
                    if !VideoSites.shared.usable.isEmpty {
                        NavigationLink(value: BrowseRoute.lists) { DiscoverTile(title: "Curated lists", symbol: "list.number") }
                    }
                    DiscoverQuickActions()
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
        .buttonStyle(.pressScale)
    }

    // MARK: Classic

    private var classic: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HarborSegments("Discover", selection: $page, options: Self.panes)
                    .padding(.horizontal, Spacing.page).padding(.vertical, 8)
                if page == "foryou" { DiscoverForYou(links: AnyView(links)) } else { catalogBrowser }
            }
            .padding(.bottom, 28)
        }
    }

    private var links: some View {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    NavigationLink(value: SportsRoute.hub) {
                        Label("Sports", systemImage: "sportscourt.fill").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                    if !ParentalStore.shared.hidesLiveTV {
                        NavigationLink(value: LiveTVRoute()) {
                            Label("Live TV", systemImage: "tv.fill").font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        }
                    }
                    NavigationLink(value: AwardsRoute()) {
                        Label("Awards", systemImage: "trophy.fill").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                }
                HStack(spacing: 10) {
                    NavigationLink(value: BooksRoute()) {
                        Label("Books", systemImage: "books.vertical.fill").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                    if !VideoSites.shared.usable.isEmpty {
                        NavigationLink(value: VideoSitesRoute.hub) {
                            Label("Video sites", systemImage: "play.rectangle.on.rectangle.fill").font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        }
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Spacing.page)
    }

    @ViewBuilder private var catalogBrowser: some View {
                if types.isEmpty {
                    EmptyStateView(symbol: "puzzlepiece.extension", title: "No catalogs yet",
                                   message: "Install an addon that provides catalogs and its titles will show up here.")
                        .frame(minHeight: 420)
                } else {
                    typeChips
                    DiscoverGenreTiles(type: selectedType ?? "movie", isExpanded: $genresExpanded)
                        .padding(.top, 10)
                    if let ref = selectedRef {
                        catalogHeader(ref)
                            .padding(.top, Spacing.section - 8)
                        if !ref.catalog.genreOptions.isEmpty {
                            genreChips(ref)
                        }
                        MetaGrid(reloadKey: ref.id + "|" + (selectedGenre ?? "")) { [genre = selectedGenre] skip in
                            try await AddonStore.shared.catalog(ref, genre: genre, skip: skip)
                        }
                        .padding(.top, 10)
                    } else {
                        EmptyStateView(symbol: "square.stack", title: "Nothing to browse",
                                       message: "None of your addons has a \(MediaTypes.plural(selectedType ?? "").lowercased()) catalog that can be browsed.")
                            .frame(minHeight: 320)
                    }
                }
    }

    // MARK: Type

    private var typeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(types, id: \.self) { type in
                    Chip(title: MediaTypes.plural(type), systemImage: Studio.on ? nil : MediaTypes.symbol(type), isSelected: type == selectedType) {
                        guard type != selectedType else { return }
                        storedType = type
                        storedCatalog = ""
                        storedGenre = ""
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
        .scrollClipDisabled()
        .animation(.harbor(), value: selectedType)
    }

    // MARK: Catalog

    @ViewBuilder
    private func catalogHeader(_ ref: CatalogRef) -> some View {
        if catalogs.count > 1 {
            Menu {
                ForEach(catalogs) { option in
                    // A Toggle draws the checkmark; two Texts render as title + subtitle in a menu row.
                    Toggle(isOn: selectionBinding(option, current: ref)) {
                        Text(option.catalog.displayName)
                        Text(option.addon.manifest.name)
                    }
                    .toggleStyle(.automatic) // the app's own switch has no place in a menu
                }
            } label: {
                catalogLabel(ref, showsChevron: true)
            }
            .padding(.horizontal, Spacing.page)
            .accessibilityLabel("Catalog: \(ref.catalog.displayName), from \(ref.addon.manifest.name)")
            .accessibilityHint("Opens the list of catalogs")
        } else {
            catalogLabel(ref, showsChevron: false)
                .padding(.horizontal, Spacing.page)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private func catalogLabel(_ ref: CatalogRef, showsChevron: Bool) -> some View {
        if Studio.on { studioCatalogLabel(ref, showsChevron: showsChevron) } else { classicCatalogLabel(ref, showsChevron: showsChevron) }
    }

    private func studioCatalogLabel(_ ref: CatalogRef, showsChevron: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(ref.catalog.displayName).font(.studio(Studio.sectionSize, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
            }
            Text(ref.addon.manifest.name).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1).padding(.leading, 3)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func classicCatalogLabel(_ ref: CatalogRef, showsChevron: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.catalog.displayName)
                    .font(.display(24, weight: .medium))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                Text(ref.addon.manifest.name)
                    .font(.subheadline)
                    .foregroundStyle(Color.inkSubtle)
                    .lineLimit(1)
            }
            if showsChevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.inkMuted)
                    .frame(width: 30, height: 30)
                    .background(Color.elevated, in: Circle())
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func selectionBinding(_ option: CatalogRef, current: CatalogRef) -> Binding<Bool> {
        Binding(get: { option.id == current.id }, set: { isOn in
            guard isOn, option.id != current.id else { return }
            Haptics.select()
            storedCatalog = option.id
            storedGenre = ""
        })
    }

    // MARK: Genre

    private func genreChips(_ ref: CatalogRef) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                if !ref.catalog.requiresGenre {
                    Chip(title: "All", isSelected: selectedGenre == nil) { storedGenre = "" }
                }
                ForEach(ref.catalog.genreOptions, id: \.self) { genre in
                    Chip(title: genre, isSelected: genre == selectedGenre) { storedGenre = genre }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
        .frame(height: 44)
        .scrollClipDisabled()
        .padding(.top, 4)
        .animation(.harbor(), value: selectedGenre)
        .id(ref.id) // reset the scroll offset when the catalog changes
    }
}

/// One quiet tile of Discover: a plain symbol and a name. Drawn 36 points high, tapped over 44.
struct DiscoverTile: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .regular)).foregroundStyle(Color.inkMuted).frame(width: 18)
            Text(title).font(.studio(Studio.metaSize, .medium)).foregroundStyle(Color.ink).lineLimit(1)
        }
        .padding(.leading, 9).padding(.trailing, 13).frame(minHeight: 36)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// The pages in rows of three equal tiles, two with very large text. Lists fills the sixth place when there are no video sites.
private struct DiscoverPages<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 2 : 3
        Group(subviews: content) { pages in
            VStack(spacing: 8) {
                ForEach(Array(stride(from: 0, to: pages.count, by: columns)), id: \.self) { start in
                    HStack(spacing: 8) { ForEach(pages[start..<min(start + columns, pages.count)]) { $0 } }
                }
            }
        }
    }
}

/// A whole page of its own (Books, Live TV): the look of `DiscoverTile`, a little taller and in an even grid.
private struct DiscoverPageButton: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 14, weight: .regular)).foregroundStyle(Color.inkMuted).frame(width: 20)
            Text(title).font(.studio(Studio.labelSize, .medium)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
    }
}
