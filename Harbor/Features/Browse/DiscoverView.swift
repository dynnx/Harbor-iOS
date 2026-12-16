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

    private var online: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Picker("Discover", selection: $page) {
                    Text("For you").tag("foryou")
                    Text("Catalogs").tag("catalogs")
                }
                .pickerStyle(.segmented).padding(.horizontal, Spacing.page).padding(.vertical, 8)
                if page == "foryou" { DiscoverForYou(links: AnyView(links)) } else { catalogBrowser }
            }
            .padding(.bottom, 28)
        }
    }

    private var links: some View {
                HStack(spacing: 10) {
                    NavigationLink(value: AwardsRoute()) {
                        Label("Awards", systemImage: "trophy.fill").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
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
                    Chip(title: MediaTypes.plural(type), systemImage: MediaTypes.symbol(type), isSelected: type == selectedType) {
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

    private func catalogLabel(_ ref: CatalogRef, showsChevron: Bool) -> some View {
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
