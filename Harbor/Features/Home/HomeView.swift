import SwiftUI

/// Opens a title and immediately starts (or resumes) playback.
struct ResumeRoute: Hashable {
    var meta: MetaItem
    var videoId: String?
}

struct HomeView: View {
    @State private var model = HomeModel()
    @State private var filter: HomeFilter = {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "debugFilter"), let f = HomeFilter(rawValue: name) { return f }
        #endif
        return .all
    }()
    @Environment(AppRouter.self) private var router

    var body: some View {
        Group {
            if OfflineMode.shared.isOn { OfflineView() } else { online }
        }
        .harborBackground()

        .toolbar {
            ToolbarItem(placement: .topBarLeading) { HarborWordmark() }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { router.sheet = .tvRemote } label: { Image(systemName: "av.remote") }
                    .accessibilityLabel("TV remote")
                TogetherButton()
                ProfileButton()
                Button { router.sheet = .addons } label: { Image(systemName: "puzzlepiece.extension") }
                    .accessibilityLabel("Addons")
                Button { router.sheet = .settings } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleDisplayMode(.inline)
    }

    private var online: some View {
        let signature = model.signature(for: filter)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.section) {
                filterBar
                if model.failed && !model.isLoading {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load your home",
                                   message: "Harbor couldn't reach the catalog servers. Check your connection and try again.",
                                   actionTitle: "Try again") { Task { await model.load(filter: filter, force: true) } }
                        .frame(minHeight: 420)
                    // Connected to something that leads nowhere, like a plane's Wi-Fi.
                    Button("Use offline mode") { withAnimation(.harbor()) { OfflineMode.shared.isForced = true } }
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    if !model.hero.isEmpty {
                        HeroCarousel(items: model.hero)
                    } else if model.isLoading {
                        Skeleton(radius: Radius.xxl)
                            .aspectRatio(16.0 / 13.0, contentMode: .fit)
                            .frame(maxHeight: 440)
                            .padding(.horizontal, Spacing.page)
                    }
                    if filter == .all, AppSettings.shared.showContinueWatching {
                        let items = ContinueItem.current()
                        if !items.isEmpty { ContinueWatchingRail(items: Array(items.prefix(20))) }
                        if !ParentalStore.shared.hidesAnime, HomeRailsStore.shared.showContinueReading { ContinueReadingRail() }
                    }
                    if filter == .all, HomeRailsStore.shared.showNewEpisodes { NewEpisodesRail() }
                    if filter == .all, FestiveStore.shared.homeOn {
                        ChristmasBanner()
                        PosterRail<Int>(title: "Christmas films", metas: ChristmasMovies.metas, destination: nil)
                    }
                    if filter == .all { SportsHomeRail() }
                    if filter == .anime { AniListAnimeShelves() }
                    if filter == .all, !TraktStore.shared.recommendations.isEmpty {
                        PosterRail<Int>(title: "Recommended by Trakt", metas: Array(TraktStore.shared.recommendations.prefix(20)), destination: nil)
                    }
                    ForEach(filter == .all ? HomeRailsStore.shared.arranged(model.visibleRows) : model.visibleRows) { row in
                        if !row.isLoaded {
                            RailSkeleton().onAppear { model.request(row.id) }
                        } else if row.style == .rank {
                            RankRail(title: row.title, metas: row.metas)
                        } else if let grid = row.tmdbRoute {
                            PosterRail(title: row.title, metas: row.metas, destination: grid)
                        } else if let grid = row.animeRoute {
                            PosterRail(title: row.title, metas: row.metas, destination: grid)
                        } else {
                            PosterRail(title: row.title, metas: row.metas, destination: row.route)
                        }
                    }
                }
            }
            .padding(.bottom, 28)
            .animation(.harbor(0.35), value: model.hero.count)
        }
        .refreshable {
            async let lists: Void = AniListLibrary.shared.refresh()
            await model.load(filter: filter, force: true)
            await lists
        }
        .task(id: signature) { await model.load(filter: filter) }
    }

    private var filterBar: some View {
        ScrollViewReader { bar in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(HomeFilter.allCases.filter { $0 != .anime || !ParentalStore.shared.hidesAnime }) { f in
                    Chip(title: f.title, isSelected: filter == f) {
                        withAnimation(.harbor()) { filter = f }
                    }
                    .id(f)
                }
            }
        }
        .contentMargins(.horizontal, Spacing.page, for: .scrollContent)
        .onChange(of: filter, initial: true) { withAnimation(.harbor()) { bar.scrollTo(filter) } }
        }
        .padding(.top, 4)
        .padding(.bottom, -12)
    }
}

/// Mark + "Harbor" in the display face, used as the home title.
struct HarborWordmark: View {
    var body: some View {
        HStack(spacing: 7) {
            Image("HarborMark")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: 20)
                .foregroundStyle(Color.harborGold)
                .overlay(alignment: .topLeading) { if FestiveStore.shared.themeOn { SantaHat().rotationEffect(.degrees(-18)).offset(x: -6, y: -9) } }
            Text("Harbor")
                .font(.display(22, weight: .semibold))
                .foregroundStyle(Color.ink)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Harbor")
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Hero

struct HeroCarousel: View {
    let items: [MetaItem]
    @State private var current: String?
    @State private var userTouched = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { meta in
                        HeroCard(meta: meta)
                            .containerRelativeFrame(.horizontal) { w, _ in min(w - Spacing.page * 2, 760) }
                            .id(meta.id)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content.opacity(phase.isIdentity ? 1 : 0.55).scaleEffect(phase.isIdentity ? 1 : 0.97)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Spacing.page, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in userTouched = true })

            HStack(spacing: 6) {
                ForEach(items) { meta in
                    Capsule()
                        .fill(meta.id == (current ?? items.first?.id) ? Color.ink.opacity(0.85) : Color.ink.opacity(0.2))
                        .frame(width: meta.id == (current ?? items.first?.id) ? 20 : 6, height: 6)
                }
            }
            .animation(.harbor(), value: current)
            .accessibilityHidden(true)
        }
        .task(id: items.map(\.id).joined()) {
            current = items.first?.id
            guard !reduceMotion, items.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, !userTouched, scenePhase == .active else { continue }
                let i = items.firstIndex { $0.id == current } ?? 0
                withAnimation(.harbor(0.7)) { current = items[(i + 1) % items.count].id }
            }
        }
    }
}

struct HeroCard: View {
    let meta: MetaItem
    @State private var logoFailed = false

    var body: some View {
        let library = LibraryStore.shared
        let inList = library.isInWatchlist(meta.id)
        ZStack(alignment: .bottomLeading) {
            NavigationLink(value: meta) {
                Color.surface
                    .overlay {
                        RemoteImage(url: meta.heroBackgroundURL, maxPoints: 800) {
                            LinearGradient(colors: [.elevated, .surface], startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .overlay {
                        LinearGradient(stops: [.init(color: .clear, location: 0.3),
                                               .init(color: .black.opacity(0.55), location: 0.62),
                                               .init(color: .black.opacity(0.92), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .clipped()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(meta.name)
            .accessibilityHint("Opens details")

            VStack(alignment: .leading, spacing: 10) {
                RemoteImage(url: meta.heroLogoURL, contentMode: .fit, maxPoints: 300) {
                    Text(meta.name)
                        .font(.display(30, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                .frame(maxWidth: 230, maxHeight: 76, alignment: .bottomLeading)
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                HeroMetaLine(meta: meta).allowsHitTesting(false)

                HStack(spacing: 10) {
                    NavigationLink(value: ResumeRoute(meta: meta, videoId: nil)) {
                        Label("Play", systemImage: "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.canvasBase)
                            .padding(.horizontal, 26)
                            .frame(height: 50)
                            .background(Color.ink, in: Capsule())
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel("Play \(meta.name)")

                    Button {
                        library.toggleWatchlist(meta)
                        Haptics.success()
                    } label: {
                        Image(systemName: inList ? "checkmark" : "plus")
                            .font(.system(size: 18, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(Color.ink)
                            .frame(width: 50, height: 50)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel(inList ? "Remove from Watchlist" : "Add to Watchlist")

                    NavigationLink(value: meta) {
                        Image(systemName: "info")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color.ink)
                            .frame(width: 50, height: 50)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel("Details")
                }
                .padding(.top, 2)
            }
            .padding(20)
        }
        .aspectRatio(16.0 / 13.0, contentMode: .fit)
        .frame(maxHeight: 440)
        .clipShape(RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
    }
}

struct HeroMetaLine: View {
    let meta: MetaItem
    var body: some View {
        let parts: [String] = [meta.year, MediaTypes.singular(meta.type)].compactMap { $0 } + (meta.genres ?? []).prefix(2)
        HStack(spacing: 8) {
            if let r = meta.ratingValue {
                HStack(spacing: 3) {
                    Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Color.accent)
                    Text(String(format: "%.1f", r)).fontWeight(.semibold).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rated \(String(format: "%.1f", r))")
            }
            Text(parts.joined(separator: " · ")).lineLimit(1)
        }
        .font(.system(size: 13.5, weight: .medium))
        .foregroundStyle(Color.ink.opacity(0.82))
    }
}

// MARK: - Continue watching

struct ContinueWatchingRail: View {
    let items: [ContinueItem]
    @State private var editing: AniListEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Continue Watching")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Spacing.rail) {
                    ForEach(items) { item in
                        switch item {
                        case .library(let entry): card(entry)
                        case .anilist(let entry): card(entry)
                        }
                    }
                }
                .padding(.horizontal, Spacing.page)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
        .sheet(item: $editing) { AniListEditor(entry: $0) }
    }

    private func card(_ entry: LibraryEntry) -> some View {
        NavigationLink(value: ResumeRoute(meta: entry.meta, videoId: entry.progress?.videoId)) {
            ContinueCard(entry: entry)
        }
        .buttonStyle(.pressScale)
        .contextMenu {
            NavigationLink(value: entry.meta) { Label("Details", systemImage: "info.circle") }
            Button {
                LibraryStore.shared.hideFromContinue(entry.id)
                // Otherwise its AniList twin would take the empty place.
                if let twin = AniListLibrary.shared.anime(for: entry.meta) { AniListLibrary.shared.hide(twin) }
            } label: { Label("Remove from Continue Watching", systemImage: "xmark.circle") }
        }
    }

    private func card(_ entry: AniListEntry) -> some View {
        NavigationLink(value: ResumeRoute(meta: entry.meta, videoId: entry.nextVideoId)) {
            AniListContinueCard(entry: entry)
        }
        .buttonStyle(.pressScale)
        .contextMenu {
            NavigationLink(value: entry.meta) { Label("Details", systemImage: "info.circle") }
            AniListMenu(entry: entry) { editing = entry }
            Button { AniListLibrary.shared.hide(entry) } label: { Label("Remove from Continue Watching", systemImage: "xmark.circle") }
        }
    }
}

struct ContinueCard: View {
    let entry: LibraryEntry

    private var backdrop: URL? {
        if let b = entry.background, let u = URL(string: b) { return u }
        if entry.id.hasPrefix("tt") { return URL(string: "https://images.metahub.space/background/medium/\(entry.id)/img") }
        return entry.poster.flatMap(URL.init(string:))
    }

    var body: some View {
        let p = entry.progress
        ContinueCardFrame(title: entry.name, subtitle: p?.episodeTag.map { [$0, p?.episodeTitle].compactMap { $0 }.joined(separator: " — ") },
                          status: statusText, backdrop: backdrop, fraction: p.flatMap { $0.upNext ? nil : $0.fraction })
    }

    private var statusText: String {
        guard let p = entry.progress else { return "Resume" }
        if p.upNext { return "Up next" }
        let mins = Int((p.remaining / 60).rounded())
        return mins >= 60 ? "\(mins / 60)h \(mins % 60)m left" : "\(max(mins, 1))m left"
    }
}

/// Wide artwork card shared by Harbor's own progress and AniList's.
struct ContinueCardFrame: View {
    let title: String
    let subtitle: String?
    let status: String
    let backdrop: URL?
    let fraction: Double?
    /// Named in the corner when the card comes from a tracker.
    var source: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.surface
                .overlay { RemoteImage(url: backdrop, maxPoints: 420) }
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            Text(status).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            Spacer(minLength: 0)
                            if let source { Text(source).font(.system(size: 11, weight: .medium)).opacity(0.75) }
                        }
                        .foregroundStyle(Color.ink)
                        if let fraction { ProgressBar(fraction: fraction) }
                    }
                    .padding(10)
                }
                .frame(width: 264, height: 148)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                }
            }
            .frame(width: 264, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, subtitle, status, source].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}
