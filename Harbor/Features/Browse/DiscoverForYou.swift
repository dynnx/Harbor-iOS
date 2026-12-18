import SwiftUI

/// Discover's first page: today's picks for this person, and the ways into everything else.
struct DiscoverForYou: View {
    let links: AnyView
    /// Studio only: the page's title and panes, told whether they sit on artwork.
    var header: ((Bool) -> AnyView)? = nil
    var topInset: CGFloat = 0
    @State private var model = BrowseRailsModel()
    @State private var pick: MetaItem?
    @State private var hasPicked = false
    @State private var builtFor = ""

    private var key: String { "\(AppSettings.shared.hasTMDB)|\(BrowseSeed.daily())|\(HomeRailsStore.shared.signature)" }

    var body: some View {
        Group { if Studio.on { studio } else { classic } }
            .task(id: key) {
                guard builtFor != key else { return }
                let affinity = await BrowseTasteStore.shared.current()
                model.onShown = { BrowseDailyRails.record($0) }
                let rails = BrowseDailyRails.rails(affinity: affinity)
                model.show(rails, affinity: affinity)
                builtFor = key
                // Studio's hero shows the first rail's titles, so that rail can't wait until it is scrolled to.
                if Studio.on, let first = rails.first { Task { await model.load(first) } }
                pick = await CriticsPick.today()
                if Studio.on { withAnimation(.studioPage) { hasPicked = true } } else { hasPicked = true }
            }
    }

    // MARK: Studio

    private var heroItems: [StudioHeroItem] {
        var items: [StudioHeroItem] = []
        func add(_ meta: MetaItem, _ eyebrow: String, _ detail: String?) {
            guard meta.heroBackgroundURL != nil, !items.contains(where: { $0.meta.id == meta.id }) else { return }
            var item = StudioHeroItem.featured(meta, eyebrow: eyebrow, detail: detail)
            item.about = meta.description?.nilIfEmpty
            items.append(item)
        }
        if let pick { add(pick, "Critics' pick", "Today") }
        if let rail = model.rails.first {
            for meta in (model.metas[rail.id] ?? []).filter({ $0.background != nil }).prefix(4) { add(meta, rail.title, nil) }
        }
        return items
    }

    /// Only the rails are lazy: the hero keeps its place, and the links hold Surprise Me, which opens a page of its own.
    private var studio: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            studioTop
            links.studioRise(0)
            if AppSettings.shared.hasTMDB { ServicesRail().studioRise(1) } else { BrowseKeyNotice() }
            LazyVStack(alignment: .leading, spacing: Spacing.section) { BrowseRailsList(model: model) }
        }
    }

    @ViewBuilder private var studioTop: some View {
        let items = hasPicked ? heroItems : []
        if !items.isEmpty {
            StudioHero(items: items, topInset: topInset) { header?(true) } actions: { DiscoverHeroActions(meta: $0.meta).layoutPriority(1) }
                .studioFade()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header?(false)
                if !hasPicked || model.rails.first.map({ model.metas[$0.id] == nil }) ?? false { StudioHeroSkeleton() }
            }
        }
    }

    // MARK: Classic

    private var classic: some View {
        LazyVStack(alignment: .leading, spacing: Spacing.section) {
            links
            places
            if let pick { CriticsPickCard(meta: pick) }
            if AppSettings.shared.hasTMDB { ServicesRail() } else { BrowseKeyNotice() }
            BrowseRailsList(model: model)
        }
        .padding(.top, 6)
    }

    private var places: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                place("Moods", "theatermasks", .moods)
                place("Collections", "square.stack.3d.up", .collections)
                place("Studios", "building.2", .brands(.studio))
                place("Networks", "antenna.radiowaves.left.and.right", .brands(.network))
                place("Curated lists", "list.number", .lists)
                NavigationLink(value: KidsRoute()) { PlaceLabel(title: "Kids", symbol: "teddybear") }.buttonStyle(.pressScale)
                DiscoverQuickActions()
            }
            .padding(.horizontal, Spacing.page)
        }
        .scrollClipDisabled()
    }

    private func place(_ title: String, _ symbol: String, _ route: BrowseRoute) -> some View {
        NavigationLink(value: route) { PlaceLabel(title: title, symbol: symbol) }.buttonStyle(.pressScale)
    }
}

/// The buttons of one title in Discover's hero. The widest set that fits is shown.
private struct DiscoverHeroActions: View {
    let meta: MetaItem
    @State private var trailer: SportsWebVideo?
    @State private var looking: String?
    /// Titles that turned out to have no trailer.
    @State private var without: Set<String> = []

    private var isSaved: Bool { LibraryStore.shared.isInWatchlist(meta.id) }
    private var saveTitle: String { isSaved ? "In library" : "Add to library" }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { split; trailerPill("Play trailer"); details }
            HStack(spacing: 8) { split; trailerPill("Trailer") }
            HStack(spacing: 8) { plain; trailerPill("Play trailer") }
            HStack(spacing: 8) { plain; trailerPill("Trailer") }
            HStack(spacing: 4) { plain; details }
            HStack(spacing: 4) {
                StudioIconButton(symbol: isSaved ? "checkmark" : "plus", label: isSaved ? "Remove from library" : "Add to library", size: 36, isOn: true, action: save)
                details
            }
        }
        .contextMenu { menu }
        .sportsWebPlayer($trailer)
    }

    private var split: some View {
        StudioSplitButton(title: saveTitle, symbol: isSaved ? "checkmark" : "plus", height: 36, action: save) { menu }
    }
    private var plain: some View { StudioSplitButton(title: saveTitle, symbol: isSaved ? "checkmark" : "plus", height: 36, action: save) }

    @ViewBuilder private var menu: some View {
        NavigationLink(value: ResumeRoute(meta: meta, videoId: nil)) { Label("Play", systemImage: "play") }
        NavigationLink(value: meta) { Label("Details", systemImage: "info.circle") }
        Button(action: save) { Label(isSaved ? "Remove from library" : "Add to library", systemImage: isSaved ? "bookmark.slash" : "bookmark") }
        if meta.isMovie {
            let watched = LibraryStore.shared.isWatched(metaId: meta.id, videoId: meta.id)
            Button { LibraryStore.shared.setWatched(!watched, meta: meta, videoIds: [meta.id]) } label: {
                Label(watched ? "Mark as unwatched" : "Mark as watched", systemImage: watched ? "eye.slash" : "eye")
            }
        }
        if let imdb = meta.imdb, let url = URL(string: "https://www.imdb.com/title/\(imdb)/") {
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
        }
    }

    private var details: some View {
        NavigationLink(value: meta) { StudioIcon(symbol: "info.circle", size: 36) }.buttonStyle(.pressScale).accessibilityLabel("Details")
    }

    @ViewBuilder private func trailerPill(_ title: String) -> some View {
        if without.contains(meta.id) || KidsGate.isActive {
            NavigationLink(value: meta) { Text("Details") }.buttonStyle(.studio(.secondary, size: .medium))
        } else {
            Button(action: playTrailer) {
                HStack(spacing: 7) {
                    Image(systemName: "play").font(.system(size: 11, weight: .semibold))
                    Text(title)
                }
                .opacity(looking == meta.id ? 0 : 1)
                .overlay { if looking == meta.id { ProgressView().controlSize(.small).tint(Color.ink) } }
            }
            .buttonStyle(.studio(.secondary, size: .medium)).accessibilityLabel("Play trailer")
        }
    }

    private func save() {
        Haptics.success()
        _ = withAnimation(.studioPop) { LibraryStore.shared.toggleWatchlist(meta) }
    }

    private func playTrailer() {
        guard looking == nil else { return }
        let asked = meta
        Haptics.tap()
        looking = asked.id
        Task {
            var found = asked.trailers?.first
            if found == nil { found = await TMDB.details(for: asked)?.trailers.first }
            if found == nil { found = await AddonStore.shared.meta(type: asked.type, id: asked.id)?.trailers?.first }
            looking = nil
            if let found, let url = URL(string: "https://www.youtube.com/watch?v=\(found.ytId)") {
                trailer = SportsWebVideo(url: url, title: found.title ?? asked.name)
            } else {
                Haptics.warn()
                _ = withAnimation(.studioBase) { without.insert(asked.id) }
            }
        }
    }
}

struct PlaceLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol).font(.subheadline.weight(.medium)).foregroundStyle(Color.ink)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Color.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.edgeSoft, lineWidth: 1))
    }
}

/// One acclaimed film a day: four lists whose pages change with the date, never something already watched.
enum CriticsPick {
    @MainActor static func today(now: Date = Date()) async -> MetaItem? {
        let seen = BrowseSeenSet.watched(), day = BrowseSeed.dayOfYear(now)
        var pool: [MetaItem] = []
        if AppSettings.shared.hasTMDB {
            func list(_ offset: Int, _ query: [String: String]) -> TMDBSource {
                TMDBSource(path: "/discover/movie", query: query, type: "movie", pinnedPage: (day + offset) % 5 + 1)
            }
            pool = await HomeTMDB.merged([
                list(0, ["vote_average.gte": "8.0", "vote_count.gte": "5000", "sort_by": "vote_average.desc"]),
                list(1, ["vote_average.gte": "7.6", "vote_count.gte": "1500", "primary_release_date.gte": "2018-01-01", "sort_by": "vote_average.desc"]),
                list(2, ["vote_average.gte": "7.5", "vote_count.gte": "1200", "sort_by": "vote_count.desc"]),
                list(3, ["vote_average.gte": "7.5", "vote_count.gte": "800", "primary_release_date.lte": "1999-12-31", "sort_by": "vote_average.desc"]),
            ])
        } else {
            let rated = (try? await AddonStore.shared.cinemetaCatalog(type: "movie", id: "imdbRating")) ?? []
            pool = BrowseSeed.rotated(rated, by: day)
        }
        return pool.first { $0.background != nil && !seen.contains($0) }
    }
}

private struct CriticsPickCard: View {
    let meta: MetaItem
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        NavigationLink(value: meta) {
            Color.surface
                .overlay { RemoteImage(url: meta.heroBackgroundURL ?? meta.posterURL, maxPoints: 800) }
                .overlay { LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.82)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Critics' pick for today", systemImage: "quote.opening").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                        Text(meta.name).font(.display(26, weight: .medium)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8)
                        Text([meta.year, meta.ratingValue.map { String(format: "%.1f", $0) }].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                        if let text = meta.description, !text.isEmpty {
                            Text(text).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                        }
                    }
                    .multilineTextAlignment(.leading).padding(16)
                }
                .aspectRatio(hSize == .regular ? 21 / 9 : 16 / 10.5, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .metaContextMenu(meta)
        .padding(.horizontal, Spacing.page)
        .accessibilityLabel("Critics' pick for today: \(meta.name)")
    }
}

private struct ServicesRail: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 10) {
            SectionHeader(title: "Streaming services", subtitle: Studio.on ? String(StreamingService.all.count) : nil)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(StreamingService.all) { service in
                        NavigationLink(value: BrowseRoute.service(service.id)) { ServiceTile(service: service) }.buttonStyle(.pressScale)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

private struct ServiceTile: View {
    let service: StreamingService

    var body: some View {
        if Studio.on {
            Text(service.name).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75).padding(10)
                .frame(width: 138, height: 72)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else { classic }
    }

    private var classic: some View {
        let tint = RGBA(hex: service.tint) ?? .black
        return Text(service.name).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75).padding(10)
            .frame(width: 138, height: 78)
            // Darkened so white names read on the bright brands too.
            .background(LinearGradient(colors: [tint.mixed(with: .black, 0.35).color, tint.mixed(with: .black, 0.62).color], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .accessibilityLabel(service.name)
    }
}
