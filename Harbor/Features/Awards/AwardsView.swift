import SwiftUI

/// Push target for the awards room: `AwardsRoute()` opens the first ceremony, `AwardsRoute(ceremony: "oscar")`
/// or `AwardsRoute(ceremony: "crunchyroll")` a specific one.
struct AwardsRoute: Hashable {
    var ceremony: String? = nil
    var year: Int? = nil
}

extension Color {
    /// Laurel tint of a ceremony (desktop's `laurelColorFor`).
    static func awardLaurel(_ type: String) -> Color {
        let v = AwardLabels.laurelHex(type)
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// Awards room: pick a ceremony, then a year, and browse its categories with winners and nominees as
/// posters that open the normal detail page.
struct AwardsView: View {
    var route = AwardsRoute()

    @State private var selected: String?
    @State private var year: Int?
    @State private var showAbout = false
    private let store = AwardsStore.shared

    private var isAnime: Bool { selected.map { store.animeSource($0) != nil } ?? false }
    private var years: [Int] {
        guard let selected else { return [] }
        return isAnime ? store.animeYears(for: selected) : store.years(for: selected)
    }

    var body: some View {
        Group { if Studio.on { studio } else { classic } }
            .task {
                await store.ensureLoaded()
                if selected == nil { select(route.ceremony ?? store.ceremonies.first?.type, preferring: route.year) }
            }
    }

    // MARK: Studio

    private var studio: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.section) {
                VStack(alignment: .leading, spacing: 6) {
                    StudioPageHeader(title: "Awards")
                    if store.isLoaded { studioTabs }
                }
                if store.isLoaded, let selected {
                    studioHeader(selected)
                    if let year {
                        if isAnime {
                            AnimeAwardYearGrid(source: selected, year: year)
                        } else {
                            ForEach(Array(store.categories(for: selected, year: year).enumerated()), id: \.element.id) { index, cat in
                                AwardCategoryRail(category: cat).studioRise(min(index, 10))
                            }
                        }
                    }
                } else if store.loadFailed {
                    StudioEmpty(symbol: "trophy", title: "Awards unavailable", message: "The bundled award tables could not be read.").padding(.top, 80)
                } else {
                    RailSkeleton()
                    RailSkeleton()
                    RailSkeleton()
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 40)
        }
        .studioBarTitle("Awards")
        .harborBackground()
    }

    /// Every ceremony, then the anime awards.
    private var studioTabs: some View {
        ScrollViewReader { proxy in
            StudioTabs(options: store.ceremonies.map { ($0.type, $0.shorthand) } + store.animeSources.map { ($0.id, $0.name) },
                       selection: Binding(get: { selected ?? "" }, set: { select($0) }))
                // A laurel on a title's page can open any of them, so the open one may start out of sight.
                .onAppear { if let selected { proxy.scrollTo(selected, anchor: .center) } }
        }
    }

    private func studioHeader(_ type: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(store.ceremony(type)?.title ?? store.animeSource(type)?.name ?? "")
                    .font(.studio(21, .semibold)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                if let tagline = store.ceremony(type)?.tagline, !tagline.isEmpty {
                    Text(tagline).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                }
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            if let about = store.ceremony(type)?.description, !about.isEmpty {
                Button { withAnimation(.studioBase) { showAbout.toggle() } } label: {
                    Text(about).font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted).lineLimit(showAbout ? nil : 2)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(StudioDimStyle())
                .accessibilityHint(showAbout ? "Shows less" : "Shows all of it")
            }
            studioYears
        }
        .padding(.horizontal, Spacing.page)
    }

    /// The year as a menu, with a step back and forward beside it.
    @ViewBuilder private var studioYears: some View {
        if let year, let place = years.firstIndex(of: year) {
            HStack(spacing: 4) {
                Menu {
                    Picker("Year", selection: Binding(get: { year }, set: { new in Haptics.select(); withAnimation(.studioBase) { self.year = new } })) {
                        ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                    }
                } label: { StudioMenuLabel(title: String(year)) }
                .accessibilityLabel("Year, \(String(year))")
                .padding(.trailing, 4)
                StudioIconButton(symbol: "chevron.left", label: "Earlier year", size: 36) { step(to: place + 1) }
                    .disabled(place + 1 >= years.count).opacity(place + 1 >= years.count ? 0.35 : 1)
                StudioIconButton(symbol: "chevron.right", label: "Later year", size: 36) { step(to: place - 1) }
                    .disabled(place == 0).opacity(place == 0 ? 0.35 : 1)
            }
        }
    }

    private func step(to place: Int) {
        guard years.indices.contains(place) else { return }
        withAnimation(.studioBase) { year = years[place] }
    }

    // MARK: Classic

    private var classic: some View {
        ScrollView {
            if store.isLoaded {
                LazyVStack(alignment: .leading, spacing: Spacing.section) {
                    ceremonyPicker
                    if let selected {
                        header(selected)
                        yearPicker
                        if let year {
                            if isAnime {
                                AnimeAwardYearGrid(source: selected, year: year)
                            } else {
                                ForEach(store.categories(for: selected, year: year)) { cat in
                                    AwardCategoryRail(category: cat, tint: .awardLaurel(selected))
                                }
                            }
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 40)
            } else if store.loadFailed {
                EmptyStateView(symbol: "trophy", title: "Awards unavailable",
                               message: "The bundled award tables could not be read.")
                    .padding(.top, 80)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            }
        }
        .harborBackground()
        .navigationTitle("Awards")
        .navigationBarTitleDisplayMode(.large)
    }

    private func select(_ type: String?, preferring wanted: Int? = nil) {
        guard let type, store.ceremony(type) != nil || store.animeSource(type) != nil else {
            if let first = store.ceremonies.first?.type, first != type { select(first) }
            return
        }
        selected = type
        let ys = store.animeSource(type) != nil ? store.animeYears(for: type) : store.years(for: type)
        // Keep the year when switching ceremony if the new one has it.
        let keep = wanted ?? year
        year = keep.flatMap { ys.contains($0) ? $0 : nil } ?? ys.first
    }

    // MARK: Pickers

    private var ceremonyPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.ceremonies) { c in
                    Chip(title: c.shorthand, isSelected: selected == c.type) {
                        withAnimation(.harbor()) { select(c.type) }
                    }
                }
                if !store.animeSources.isEmpty {
                    Rectangle().fill(Color.edge).frame(width: 1, height: 22).padding(.horizontal, 4)
                    ForEach(store.animeSources) { s in
                        Chip(title: s.name, isSelected: selected == s.id) {
                            withAnimation(.harbor()) { select(s.id) }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    @ViewBuilder
    private func header(_ type: String) -> some View {
        let tint = Color.awardLaurel(type)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "laurel.leading").font(.system(size: 30, weight: .regular)).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.ceremony(type)?.title ?? store.animeSource(type)?.name ?? "")
                        .font(.display(24, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let tagline = store.ceremony(type)?.tagline, !tagline.isEmpty {
                        Text(tagline).font(.system(size: 13)).foregroundStyle(Color.inkSubtle)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "laurel.trailing").font(.system(size: 30, weight: .regular)).foregroundStyle(tint)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if let about = store.ceremony(type)?.description, !about.isEmpty {
                Text(about)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.inkMuted)
                    .lineLimit(showAbout ? nil : 2)
                    .onTapGesture { withAnimation(.harbor()) { showAbout.toggle() } }
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private var yearPicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(years, id: \.self) { y in
                        Chip(title: String(y), isSelected: year == y) {
                            withAnimation(.harbor()) { year = y }
                        }
                        .id(y)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .onChange(of: selected) {
                if let year { proxy.scrollTo(year, anchor: .center) }
            }
        }
    }
}

// MARK: - Category rail

/// One category of a ceremony year: the winner(s) first, then the nominees.
struct AwardCategoryRail: View {
    let category: AwardYearCategory
    var tint: Color = .harborGold

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 10) {
            SectionHeader(title: category.category.name,
                          subtitle: category.nominees.isEmpty ? nil : "\(category.all.count) nominated")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.rail) {
                    ForEach(category.all) { n in
                        AwardNomineeCard(nominee: n, tint: tint)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

/// Poster with the work's title and the people named for it. Works without an IMDb id show a plain card.
struct AwardNomineeCard: View {
    let nominee: AwardNominee
    var tint: Color = .harborGold
    var width: CGFloat = 118

    var body: some View {
        if let meta = nominee.meta {
            NavigationLink(value: meta) { content(meta) }
                .buttonStyle(.pressScale)
                .metaContextMenu(meta)
        } else {
            content(nil)
        }
    }

    private func content(_ meta: MetaItem?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            AwardPoster(meta: meta, title: nominee.title, won: nominee.won, tint: tint)
                .frame(width: width, height: width * 1.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(nominee.title)
                    .font(.system(size: 13, weight: Studio.on ? .semibold : .medium))
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !nominee.recipients.isEmpty, nominee.recipients.first != nominee.title {
                    Text(nominee.recipients.joined(separator: ", "))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.inkSubtle)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(meta == nil ? [] : .isButton)
    }

    private var label: String {
        var parts = [nominee.won ? "Winner" : "Nominee", nominee.title]
        if !nominee.recipients.isEmpty, nominee.recipients.first != nominee.title {
            parts.append(nominee.recipients.joined(separator: ", "))
        }
        return parts.joined(separator: ", ")
    }
}

/// Poster artwork with a laurel "Winner" ribbon; a titled tile when there is nothing to load.
struct AwardPoster: View {
    let meta: MetaItem?
    let title: String
    var won: Bool
    var tint: Color = .harborGold

    var body: some View {
        Group {
            if let meta {
                PosterImage(meta: meta)
            } else if Studio.on {
                Color.surface
                    .overlay {
                        Text(title).font(.studio(Studio.labelSize, .medium)).foregroundStyle(Color.inkMuted)
                            .multilineTextAlignment(.center).lineLimit(5).padding(10)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            } else {
                ZStack {
                    LinearGradient(colors: [.elevated, .surface], startPoint: .top, endPoint: .bottom)
                    Text(title)
                        .font(.display(14, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .multilineTextAlignment(.center)
                        .lineLimit(5)
                        .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .strokeBorder(Color.hairline, lineWidth: 1))
            }
        }
        .overlay(alignment: .bottomLeading) {
            if won, Studio.on {
                StudioArtPill(text: "Winner", symbol: "trophy.fill").padding(6)
            } else if won {
                HStack(spacing: 3) {
                    Image(systemName: "laurel.leading")
                    Text("Winner")
                    Image(systemName: "laurel.trailing")
                }
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(.black.opacity(0.72), in: Capsule())
                .padding(6)
            }
        }
        .overlay {
            if won, !Studio.on {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(tint.opacity(0.7), lineWidth: 1.5)
            }
        }
    }
}

// MARK: - Anime year

/// Every winner of an anime award in one year. These tables list winners only, one per category.
struct AnimeAwardYearGrid: View {
    let source: String
    let year: Int
    private let store = AwardsStore.shared

    var body: some View {
        let wins = store.animeWinners(for: source, year: year)
        let tint = Color.awardLaurel(source)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "\(year) winners", subtitle: "\(wins.count) \(wins.count == 1 ? "category" : "categories")")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: Spacing.rail, alignment: .top)],
                      alignment: .leading, spacing: Studio.on ? 22 : 18) {
                ForEach(wins) { win in
                    AnimeAwardCard(win: win, meta: store.animeMeta(for: win), tint: tint)
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }
}

struct AnimeAwardCard: View {
    let win: AnimeAwardWin
    let meta: MetaItem?
    var tint: Color = .harborGold

    var body: some View {
        if let meta {
            NavigationLink(value: meta) { content }
                .buttonStyle(.pressScale)
                .metaContextMenu(meta)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 7) {
            AwardPoster(meta: meta, title: win.title, won: win.isAOTY, tint: tint)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
            Group { if Studio.on { studioWords } else { classicWords } }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(win.categoryName), \(win.title)")
        .accessibilityAddTraits(meta == nil ? [] : .isButton)
    }

    private var studioWords: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(win.title).font(.studio(Studio.metaSize, .semibold)).foregroundStyle(Color.ink).lineLimit(2)
            Text(win.categoryName).font(.studio(12)).foregroundStyle(Color.inkSubtle).lineLimit(2)
        }
        .multilineTextAlignment(.leading)
    }

    private var classicWords: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(win.categoryName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(win.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
    }
}
