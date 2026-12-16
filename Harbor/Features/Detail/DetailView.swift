import SwiftUI
import Observation

@MainActor
@Observable
final class DetailModel {
    private(set) var meta: MetaItem
    private(set) var tmdb: TMDBDetails?
    private(set) var omdb: OMDBScores?
    private(set) var mdblist: MDBListScores?
    private(set) var fanart: FanartArt?
    private(set) var episodeRatings: [String: Double] = [:]
    /// The other films of the series this one belongs to, in release order.
    private(set) var parts: [MetaItem] = []
    private(set) var anime: AnimeExtras?
    private(set) var filler = AnimeFiller.Marks()
    private(set) var related: [MetaItem] = []
    private(set) var isLoading = true
    private(set) var failed = false

    init(meta: MetaItem) {
        self.meta = AddonStore.shared.cachedMeta(type: meta.type, id: meta.id) ?? meta
        omdb = OMDB.cached(self.meta.imdb)
    }

    func load() async {
        isLoading = true
        failed = false
        var target = meta
        // TMDB-sourced rows carry tmdb ids; resolve to IMDb so Cinemeta and stream addons understand them.
        if target.id.hasPrefix("tmdb:"), !AddonStore.shared.addons.contains(where: { $0.accepts(resource: "meta", type: target.type, id: target.id) }),
           let imdb = await TMDB.imdbId(for: target) {
            target.id = imdb
            target.imdbId = imdb
        }
        if let full = await AddonStore.shared.meta(type: target.type, id: target.id) {
            var merged = full
            if merged.poster == nil { merged.poster = meta.poster }
            if merged.background == nil { merged.background = meta.background }
            if merged.description == nil { merged.description = meta.description }
            meta = merged
        } else if target.id != meta.id {
            meta.id = target.id
            meta.imdbId = target.imdbId
            failed = meta.description == nil
        } else {
            failed = meta.description == nil && meta.videos == nil
        }
        isLoading = false
        async let scores = OMDB.scores(imdb: meta.imdb)
        async let details = TMDB.details(for: meta)
        async let fallback = fallbackRelated()
        omdb = await scores
        tmdb = await details
        if let own = tmdb?.translatedOverview { meta.description = own }
        related = tmdb?.recommendations.isEmpty == false ? (tmdb?.recommendations ?? []) : await fallback
        async let more = MDBList.scores(imdb: meta.imdb, isMovie: meta.isMovie)
        async let episodes = meta.seasons.isEmpty ? [:] : EpisodeRatings.load(meta.imdb)
        (mdblist, episodeRatings) = await (more, episodes)
        if AddonStore.isAnimeId(meta.id), !KidsGate.isActive, let id = await AniListStore.shared.animeId(for: meta) {
            anime = try? await AniListStore.shared.animeExtras(id)
            if let mal = anime?.malId, !meta.seasons.isEmpty { filler = await AnimeFiller.load(malId: mal) }
        }
        guard let tmdb else { return }
        fanart = await Fanart.art(tmdbId: tmdb.tmdbId, tvdbId: tmdb.tvdbId, isMovie: meta.isMovie)
        if let id = tmdb.collection?.id { parts = await TMDB.collection(id: id)?.parts ?? [] }
    }

    private func fallbackRelated() async -> [MetaItem] {
        guard meta.isMovie || meta.isSeries, let genre = meta.genres?.first else { return [] }
        let type = meta.isMovie ? "movie" : "series"
        let list = (try? await AddonStore.shared.cinemetaCatalog(type: type, genre: genre)) ?? []
        return list.filter { $0.id != meta.id }.prefix(18).map { $0 }
    }

    /// The episode Play should start: in-progress, else first unwatched aired, else the first.
    func nextUp(library: LibraryStore) -> Video? {
        let eps = meta.orderedEpisodes
        guard !eps.isEmpty else { return meta.isSeries ? meta.videos?.first : nil }
        let entry = library.entry(meta.id)
        // Watched further on AniList than here: go on from there.
        if let list = AniListLibrary.shared.anime(for: meta), list.status != .repeating, list.progress > 0 {
            let here = max(entry?.progress?.episode ?? 0, eps.last { entry?.watched.contains($0.id) == true }?.episode ?? 0)
            if list.progress >= here, let v = eps.first(where: { $0.episode == list.nextNumber }), v.hasAired { return v }
        }
        if let p = entry?.progress, let v = eps.first(where: { $0.id == p.videoId }) { return v }
        let watched = entry?.watched ?? []
        if let lastWatchedIdx = eps.lastIndex(where: { watched.contains($0.id) }), lastWatchedIdx + 1 < eps.count,
           eps[lastWatchedIdx + 1].hasAired {
            return eps[lastWatchedIdx + 1]
        }
        return eps.first { !watched.contains($0.id) && $0.hasAired } ?? eps.first
    }
}

struct DetailView: View {
    @State private var model: DetailModel
    @State private var season: Int?
    @State private var expanded = false
    @State private var autoStream: StreamRoute?
    @State private var didAutoPlay = false
    @State private var editsAniList = false
    @State private var sheet: DetailSheet?
    @State private var myRating: Int?
    /// The trailer playing over the page, in YouTube's embedded player.
    @State private var trailer: SportsWebVideo?
    /// The manga an anime was made from.
    @State private var source: AniListEntry?
    private let autoPlayVideoId: String?
    private let autoPlay: Bool
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var hSize

    init(meta: MetaItem, autoPlay: Bool = false, videoId: String? = nil) {
        _model = State(initialValue: DetailModel(meta: meta))
        self.autoPlay = autoPlay
        self.autoPlayVideoId = videoId
    }

    private var meta: MetaItem { model.meta }
    private var pictures: [URL] {
        var seen = Set<URL>()
        return ((model.fanart?.backdrops ?? []) + (model.tmdb?.backdrops ?? [])).filter { seen.insert($0).inserted }
    }
    private var trailers: [MetaTrailer] { (model.tmdb?.trailers.isEmpty == false ? model.tmdb?.trailers : meta.trailers) ?? [] }

    var body: some View {
        let library = LibraryStore.shared
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                backdrop
                VStack(alignment: .leading, spacing: 22) {
                    titleBlock
                    actions(library)
                    if let d = meta.description, !d.isEmpty { overview(d) }
                    if model.failed {
                        Label("Couldn't load full details. Pull down to retry.", systemImage: "wifi.exclamationmark")
                            .font(.system(size: 14)).foregroundStyle(Color.inkMuted)
                    }
                }
                .padding(.horizontal, Spacing.page)
                .padding(.top, -64)

                VStack(alignment: .leading, spacing: Spacing.section) {
                    if !meta.seasons.isEmpty {
                        episodesSection(library)
                    } else if let videos = meta.videos, videos.count > 1 {
                        flatVideos(videos, library)
                    } else if model.isLoading && meta.type != "movie" {
                        VStack(spacing: 10) { ForEach(0..<4, id: \.self) { _ in Skeleton().frame(height: 82) } }
                            .padding(.horizontal, Spacing.page)
                    }
                    if !KidsGate.isActive, let providers = model.tmdb?.watchProviders, !providers.isEmpty {
                        WatchProvidersRow(providers: providers, region: MetadataStore.shared.region)
                    }
                    // For a child the page ends here: people, awards and similar titles lead past the age limit.
                    if !KidsGate.isActive {
                    if let anime = model.anime { AnimeExtrasView(extras: anime) }
                    castSection
                    if let crew = model.tmdb?.crew, !crew.isEmpty { people("Behind the camera", crew) }
                    DetailMoreRows(hasEpisodeRatings: !model.episodeRatings.isEmpty, hasReviews: meta.imdb != nil || model.tmdb?.reviews.isEmpty == false,
                                   hasGuide: meta.imdb != nil) { sheet = $0 }
                    if trailers.count > 1 { DetailVideosRow(videos: trailers, play: play) }
                    if !pictures.isEmpty { DetailGalleryRow(urls: pictures) { sheet = .gallery($0) } }
                    AwardLaurelsRow(imdbId: meta.imdb, title: meta.name, year: meta.yearInt, linksToAwards: true)
                    if let collection = model.tmdb?.collection { CollectionRow(collection: collection) }
                    if model.parts.count > 1 { PosterRail(title: "The whole series", metas: model.parts) }
                    if !related.isEmpty { PosterRail(title: "More Like This", metas: related) }
                    }
                    facts
                }
                .padding(.top, 26)
                .padding(.bottom, 36)
            }
        }
        .ignoresSafeArea(edges: .top)
        .harborBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !KidsGate.isActive, let imdb = meta.imdb, let url = URL(string: "https://www.imdb.com/title/\(imdb)/") {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share")
                }
            }
        }
        .navigationDestination(item: $autoStream) { StreamPickerView(route: $0) }
        .sportsWebPlayer($trailer)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .ratings: EpisodeRatingsView(meta: meta, ratings: model.episodeRatings) { v in withAnimation(.harbor()) { season = v.season } }
            case .parents: ParentsGuideView(imdb: meta.imdb ?? "")
            case .reviews: TitleReviewsView(meta: meta, known: model.tmdb?.reviews ?? [])
            case .rate: TraktRateView(meta: meta, rating: $myRating)
            case .gallery(let index): DetailGalleryView(urls: pictures, index: index)
            }
        }
        .task(id: TraktStore.shared.isConnected) { if !KidsGate.isActive, TraktStore.canRate(meta) { myRating = await TraktStore.shared.myRating(of: meta) } }
        .refreshable { await model.load() }
        .task {
            await model.load()
            if season == nil { season = model.nextUp(library: library)?.season ?? meta.seasons.first }
            startAutoPlayIfNeeded(library)
            guard source == nil, !ParentalStore.shared.hidesAnime, let id = await AniListStore.shared.anime(for: meta) else { return }
            source = try? await AniListStore.shared.mangaSource(ofAnime: id)
        }
    }

    private var related: [MetaItem] { model.related }

    private func startAutoPlayIfNeeded(_ library: LibraryStore) {
        guard autoPlay, !didAutoPlay else { return }
        didAutoPlay = true
        if meta.isSeries || !meta.seasons.isEmpty {
            let video = autoPlayVideoId.flatMap { id in meta.videos?.first { $0.id == id } } ?? model.nextUp(library: library)
            guard let video else { return }
            start(StreamRoute(meta: meta, video: video, autoPlay: true))
        } else {
            start(StreamRoute(meta: meta, video: nil, autoPlay: true))
        }
    }

    private func start(_ route: StreamRoute) {
        if TVRemoteCasting.shared.tv != nil { TVRemoteCasting.shared.play(route) }
        else if let item = DownloadStore.shared.saved(for: route) { OfflinePlay.start(item) }
        else { autoStream = route }
    }

    // MARK: Header

    private var backdropHeight: CGFloat { hSize == .regular ? 460 : 330 }

    private var backdrop: some View {
        Color.surface
            .frame(height: backdropHeight)
            .overlay {
                RemoteImage(url: meta.heroBackgroundURL ?? meta.posterURL, maxPoints: 900) {
                    LinearGradient(colors: [.elevated, .canvasBase], startPoint: .top, endPoint: .bottom)
                }
            }
            .clipped()
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .scrollView).minY
                let h = max(proxy.size.height, 1)
                return content.scaleEffect(y > 0 ? (h + y) / h : 1, anchor: .bottom)
            }
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                       .init(color: .clear, location: 0.3),
                                       .init(color: Color.canvas.opacity(0.75), location: 0.78),
                                       .init(color: Color.canvas, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            RemoteImage(url: model.fanart?.logo ?? model.tmdb?.logo ?? meta.heroLogoURL, contentMode: .fit, maxPoints: 320) {
                Text(meta.name)
                    .font(.display(34, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .frame(maxWidth: 260, alignment: .bottomLeading)
            .frame(height: 84, alignment: .bottomLeading)
            .shadow(color: .black.opacity(0.45), radius: 10, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(meta.name)
            .accessibilityAddTraits(.isHeader)

            if let tagline = model.tmdb?.tagline {
                Text(tagline).font(.display(16, weight: .regular)).italic().foregroundStyle(Color.inkMuted)
            }

            if hasCriticScores {
                ScrollView(.horizontal, showsIndicators: false) { DetailRatingChips(meta: meta, omdb: model.omdb, mdblist: model.mdblist, tmdb: model.tmdb?.rating) }
                    .scrollClipDisabled()
            }
            HStack(spacing: 8) {
                if !hasCriticScores { DetailRatingChips(meta: meta, omdb: nil) }
                if let rated = model.omdb?.rated { Badge(text: rated) }
                Text(metaLine).lineLimit(1)
            }
            .font(.system(size: 14.5, weight: .medium))
            .foregroundStyle(Color.inkMuted)

            if let genres = meta.genres, !genres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(genres.prefix(6), id: \.self) { g in
                            Text(g)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.inkMuted)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(Color.elevated, in: Capsule())
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    /// OMDb returned something worth its own chip row (otherwise the plain star score stays in the meta line).
    private var hasCriticScores: Bool {
        if model.mdblist != nil { return true }
        guard let o = model.omdb else { return false }
        return !o.isEmpty
    }

    private var metaLine: String {
        var parts: [String] = []
        if let y = meta.releaseInfo ?? meta.year { parts.append(y) }
        if let rt = meta.runtime, !rt.isEmpty { parts.append(rt) }
        if !meta.seasons.isEmpty {
            let n = meta.seasons.filter { $0 > 0 }.count
            if n > 0 { parts.append("\(n) season\(n == 1 ? "" : "s")") }
        }
        if let s = model.tmdb?.status, meta.isSeries { parts.append(s) }
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    @ViewBuilder
    private func actions(_ library: LibraryStore) -> some View {
        let inList = library.isInWatchlist(meta.id)
        let nextUp = model.nextUp(library: library)
        let isEpisodic = !meta.seasons.isEmpty
        let resume = library.resumePoint(metaId: meta.id, videoId: nextUp?.id ?? PlaybackBuilder.streamTarget(meta: meta, video: nil).id)

        VStack(spacing: 12) {
            if !(isEpisodic && nextUp == nil) && !(model.isLoading && meta.type != "movie" && meta.videos == nil) {
                TVPlayLink(route: StreamRoute(meta: meta, video: isEpisodic || meta.isSeries ? nextUp : nil, autoPlay: true)) {
                    HStack(spacing: 9) {
                        Image(systemName: TVRemoteCasting.shared.tv.map { $0.symbol + ".fill" } ?? "play.fill")
                        Text(playTitle(nextUp: nextUp, resume: resume))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.canvasBase)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Color.ink, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .overlay(alignment: .bottom) {
                        if let resume {
                            ProgressBar(fraction: resume.fraction, height: 4, track: .black.opacity(0.12))
                                .padding(.horizontal, 14).padding(.bottom, 6)
                        }
                    }
                }
                .buttonStyle(.pressScale)
                DownloadButton(route: StreamRoute(meta: meta, video: isEpisodic || meta.isSeries ? nextUp : nil)) { status in
                    HStack(spacing: 8) {
                        Image(systemName: status.symbol).foregroundStyle(status.item == nil ? Color.ink : Color.accent)
                            .contentTransition(.symbolEffect(.replace))
                        Text([status.title, status.item == nil ? nextUp?.episodeTag : nil].compactMap { $0 }.joined(separator: " "))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color.elevated, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(.pressScale)
                if let problem = DownloadStore.shared.planProblem {
                    Text(problem).font(.footnote).foregroundStyle(Color.inkMuted).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if model.isLoading {
                Skeleton().frame(height: 54)
            }

            HStack(spacing: 10) {
                ActionTile(symbol: inList ? "bookmark.fill" : "bookmark", title: inList ? "In Watchlist" : "Watchlist", active: inList) {
                    library.toggleWatchlist(meta)
                    Haptics.success()
                }
                .contextMenu { AddToListMenu(meta: meta) }
                if !isEpisodic {
                    let vid = PlaybackBuilder.streamTarget(meta: meta, video: nil).id
                    let watched = library.isWatched(metaId: meta.id, videoId: vid)
                    ActionTile(symbol: watched ? "checkmark.circle.fill" : "checkmark.circle", title: watched ? "Watched" : "Mark Watched", active: watched) {
                        library.setWatched(!watched, meta: meta, videoIds: [vid])
                        Haptics.tap()
                    }
                }
                if TraktStore.shared.isConnected, !KidsGate.isActive, TraktStore.canRate(meta) {
                    ActionTile(symbol: myRating == nil ? "star" : "star.fill", title: myRating.map { "\($0) of 10" } ?? "Rate", active: myRating != nil) { sheet = .rate }
                        .accessibilityHint("Saves your rating on Trakt")
                }
                if AniListStore.shared.isConnected, !KidsGate.isActive, AddonStore.isAnimeId(meta.id) {
                    let mine = AniListLibrary.shared.anime(for: meta)
                    ActionTile(symbol: mine?.status?.symbol ?? "plus.circle", title: mine?.progressText ?? "AniList", active: mine?.status != nil) {
                        editsAniList = true
                    }
                    .accessibilityHint("Edits this title on your AniList")
                    .sheet(isPresented: $editsAniList) {
                        AniListLookupSheet {
                            if let mine { return mine }
                            guard let id = await AniListStore.shared.animeId(for: meta) else { return nil }
                            return try? await AniListStore.shared.media(id, .anime)
                        }
                    }
                }
                if TVRemoteCasting.shared.tv != nil, !isEpisodic || nextUp != nil {
                    // The big button plays on the TV; this one still plays here.
                    NavigationLink(value: StreamRoute(meta: meta, video: isEpisodic || meta.isSeries ? nextUp : nil, autoPlay: true)) {
                        ActionTileLabel(symbol: "iphone", title: "Play here", active: false)
                    }
                    .buttonStyle(.pressScale)
                } else if let tv = TVRemoteStore.shared.target, !isEpisodic || nextUp != nil {
                    ActionTile(symbol: tv.symbol, title: tv.brand, active: false) { playOnTV(isEpisodic || meta.isSeries ? nextUp : nil) }
                }
                if let source, !KidsGate.isActive {
                    NavigationLink(value: AniListMangaRoute(entry: source)) { ActionTileLabel(symbol: "book.pages", title: "Read manga", active: false) }.buttonStyle(.pressScale)
                }
                if !KidsGate.isActive, let t = trailers.first {
                    ActionTile(symbol: "play.rectangle", title: "Trailer", active: false) { play(t) }
                }
            }
        }
    }

    private func play(_ video: MetaTrailer) {
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(video.ytId)") else { return }
        trailer = SportsWebVideo(url: url, title: video.title ?? meta.name)
    }

    private func playOnTV(_ video: Video?) {
        router.sheet = .tvRemote
        TVRemoteStore.shared.play(meta: meta, video: video)
    }

    private func playTitle(nextUp: Video?, resume: WatchProgress?) -> String {
        let verb = resume != nil ? "Resume" : "Play"
        if let tag = nextUp?.episodeTag { return "\(verb) \(tag)" }
        if let resume {
            let mins = Int((resume.remaining / 60).rounded())
            return "Resume · \(mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(max(mins, 1))m") left"
        }
        return verb
    }

    private func overview(_ text: String) -> some View {
        Button {
            withAnimation(.harbor()) { expanded.toggle() }
        } label: {
            Text(text)
                .font(.system(size: 15.5))
                .foregroundStyle(Color.ink.opacity(0.86))
                .lineSpacing(3)
                .lineLimit(expanded ? nil : 4)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityHint(expanded ? "Collapses the description" : "Expands the description")
    }

    // MARK: Episodes

    @ViewBuilder
    private func episodesSection(_ library: LibraryStore) -> some View {
        let current = season ?? meta.seasons.first ?? 1
        let episodes = meta.episodes(in: current)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Episodes").font(.display(21, weight: .medium)).foregroundStyle(Color.ink)
                Spacer()
                Menu {
                    Button {
                        library.setWatched(true, meta: meta, videoIds: episodes.filter(\.hasAired).map(\.id))
                    } label: { Label("Mark Season as Watched", systemImage: "checkmark.circle") }
                    Button {
                        library.setWatched(false, meta: meta, videoIds: episodes.map(\.id))
                    } label: { Label("Mark Season as Unwatched", systemImage: "circle") }
                    if meta.orderedEpisodes.filter(\.hasAired).count > 1 {
                        Button {
                            if let video = meta.orderedEpisodes.filter(\.hasAired).randomElement() { start(StreamRoute(meta: meta, video: video, autoPlay: true)) }
                        } label: { Label("Play a Random Episode", systemImage: "shuffle") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 19)).foregroundStyle(Color.inkMuted)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Season options")
            }
            .padding(.horizontal, Spacing.page)

            if meta.seasons.count > 1, model.tmdb?.seasons.contains(where: { $0.poster != nil }) == true {
                SeasonPicker(numbers: meta.seasons, seasons: model.tmdb?.seasons ?? [], current: current) { s in withAnimation(.harbor()) { season = s } }
            } else if meta.seasons.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(meta.seasons, id: \.self) { s in
                                Chip(title: s == 0 ? "Specials" : "Season \(s)", isSelected: s == current) {
                                    withAnimation(.harbor()) { season = s }
                                }
                                .id(s)
                            }
                        }
                        .padding(.horizontal, Spacing.page)
                    }
                    .onChange(of: season) { _, s in if let s { withAnimation { proxy.scrollTo(s, anchor: .center) } } }
                    .onAppear { proxy.scrollTo(current, anchor: .center) }
                }
            }

            LazyVStack(spacing: 10) {
                ForEach(episodes) { ep in
                    EpisodeRow(meta: meta, video: ep, fallbackArt: meta.heroBackgroundURL,
                               rating: ep.episode.flatMap { model.episodeRatings["\(current):\($0)"] },
                               mark: ep.episode.flatMap { model.filler.filler.contains($0) ? "Filler" : model.filler.recap.contains($0) ? "Recap" : nil })
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    private func flatVideos(_ videos: [Video], _ library: LibraryStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Videos").font(.display(21, weight: .medium)).foregroundStyle(Color.ink)
            LazyVStack(spacing: 10) {
                ForEach(videos.prefix(200)) { v in EpisodeRow(meta: meta, video: v, fallbackArt: meta.heroBackgroundURL) }
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    // MARK: Cast & facts

    @ViewBuilder
    private var castSection: some View {
        if let cast = model.tmdb?.cast, !cast.isEmpty {
            people("Cast", cast)
        } else if let cast = meta.cast, !cast.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Cast")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(cast.prefix(12), id: \.self) { name in
                            Text(name)
                                .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
                                .padding(.horizontal, 14).frame(height: 38)
                                .background(Color.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.edgeSoft, lineWidth: 1))
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
            }
        }
    }

    private func people(_ title: String, _ people: [CastMember]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(people) { c in
                        NavigationLink(value: PersonRoute(id: Int(c.id) ?? 0, name: c.name, photo: c.photo)) {
                        VStack(spacing: 6) {
                            RemoteImage(url: c.photo, maxPoints: 90) {
                                ZStack {
                                    Color.elevated
                                    Image(systemName: "person.fill").font(.system(size: 26)).foregroundStyle(Color.inkSubtle)
                                }
                            }
                            .frame(width: 78, height: 78)
                            .clipShape(Circle())
                            Text(c.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.ink)
                                .lineLimit(2).multilineTextAlignment(.center)
                            if let role = c.role {
                                Text(role).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
                                    .lineLimit(2).multilineTextAlignment(.center)
                            }
                        }
                        .frame(width: 86)
                        .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressScale)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Opens their page")
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
        }
    }

    @ViewBuilder
    private var facts: some View {
        let rows: [(String, String)] = [
            ("Director", model.tmdb?.crew.isEmpty == false ? "" : (meta.director ?? []).prefix(3).joined(separator: ", ")),
            ("Writers", model.tmdb?.crew.isEmpty == false ? "" : (meta.writer ?? []).prefix(3).joined(separator: ", ")),
            ("Country", meta.country ?? ""),
            ("Released", meta.released.flatMap(DateParsing.parse).map { $0.formatted(date: .long, time: .omitted) } ?? ""),
            ("Awards", meta.awards?.nilIfEmpty ?? model.omdb?.awards ?? ""),
        ].filter { !$0.1.isEmpty }
        let brands = (model.tmdb?.networkRefs.prefix(2).map { (BrowseBrandKind.network, $0) } ?? []) + (model.tmdb?.companies.prefix(5).map { (BrowseBrandKind.studio, $0) } ?? [])
        if !brands.isEmpty, !KidsGate.isActive {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Made by")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(brands, id: \.1) { kind, brand in
                            NavigationLink(value: BrowseRoute.brand(kind, id: brand.id, name: brand.name)) {
                                Text(brand.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
                                    .padding(.horizontal, 14).frame(height: 40).background(Color.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.edgeSoft, lineWidth: 1))
                            }
                            .buttonStyle(.pressScale)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
        }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Details").font(.display(21, weight: .medium)).foregroundStyle(Color.ink).padding(.bottom, 10)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        HStack(alignment: .top, spacing: 16) {
                            Text(row.0).foregroundStyle(Color.inkSubtle).frame(width: 84, alignment: .leading)
                            Text(row.1).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 14.5))
                        .padding(.vertical, 12).padding(.horizontal, 14)
                        .accessibilityElement(children: .combine)
                        if i < rows.count - 1 { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
                    }
                }
                .harborCard()
            }
            .padding(.horizontal, Spacing.page)
        }
    }
}

struct ActionTile: View {
    let symbol: String
    let title: String
    var active: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) { ActionTileLabel(symbol: symbol, title: title, active: active) }.buttonStyle(.pressScale)
    }
}

/// An action tile's look, for links and menus.
struct ActionTileLabel: View {
    let symbol: String
    let title: String
    var active: Bool
    var working = false

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, isActive: working)
                .foregroundStyle(active ? Color.accent : Color.ink)
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.inkMuted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
    }
}

struct EpisodeRow: View {
    @Environment(AppRouter.self) private var router
    let meta: MetaItem
    let video: Video
    var fallbackArt: URL?
    /// Its IMDb score, when known.
    var rating: Double?
    /// "Filler" or "Recap" for anime.
    var mark: String?

    var body: some View {
        let library = LibraryStore.shared
        let watched = library.isWatched(metaId: meta.id, videoId: video.id)
        let fraction = library.fraction(metaId: meta.id, videoId: video.id)
        let aired = video.hasAired

        TVPlayLink(route: StreamRoute(meta: meta, video: video, autoPlay: true)) {
            HStack(alignment: .top, spacing: 12) {
                Color.elevated
                    .overlay {
                        RemoteImage(url: video.thumbnail.flatMap(URL.init(string:)) ?? fallbackArt, maxPoints: 220)
                            .blur(radius: AppSettings.shared.blurUnwatchedEpisodes && !watched && fraction < 0.02 ? 14 : 0)
                    }
                    .overlay { if watched { Color.black.opacity(0.45) } }
                    .overlay(alignment: .bottom) {
                        if fraction > 0.02 && !watched { ProgressBar(fraction: fraction, height: 3).padding(6) }
                    }
                    .overlay {
                        if watched {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Color.accent)
                        } else if aired {
                            Image(systemName: "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 32, height: 32).background(.black.opacity(0.45), in: Circle())
                        }
                    }
                    .frame(width: 132, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text([video.episode.map { "\($0)." }, video.displayTitle].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(watched ? Color.inkMuted : Color.ink)
                        .lineLimit(2)
                    if let date = video.releaseDate {
                        HStack(spacing: 8) {
                            Text(aired ? date.formatted(date: .abbreviated, time: .omitted) : "Airs \(date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.system(size: 12.5)).foregroundStyle(aired ? Color.inkSubtle : Color.accent)
                            if let mark { Badge(text: mark) }
                            if let rating, aired {
                                Label(String(format: "%.1f", rating), systemImage: "star.fill").labelStyle(.titleAndIcon)
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.accent)
                            }
                        }
                    }
                    if let o = video.overview, !o.isEmpty {
                        Text(o).font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                if aired { Color.clear.frame(width: 30, height: 1) }   // the download button's place
            }
            .padding(8)
            .background(Color.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .opacity(aired ? 1 : 0.55)
            .contentShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .disabled(!aired)
        .contextMenu {
            if aired, let tv = TVRemoteStore.shared.target {
                Button {
                    router.sheet = .tvRemote
                    TVRemoteStore.shared.play(meta: meta, video: video)
                } label: { Label("Play on \(tv.name)", systemImage: tv.symbol) }
            }
            Button {
                library.setWatched(!watched, meta: meta, videoIds: [video.id])
            } label: { Label(watched ? "Mark as Unwatched" : "Mark as Watched", systemImage: watched ? "circle" : "checkmark.circle") }
            if let s = video.season, let e = video.episode, s > 0 {
                Button {
                    let ids = meta.orderedEpisodes.filter { (($0.season ?? 0), ($0.episode ?? 0)) <= (s, e) }.map(\.id)
                    library.setWatched(true, meta: meta, videoIds: ids)
                } label: { Label("Mark Watched Up to Here", systemImage: "checkmark.circle.badge.questionmark") }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(video.episodeTag ?? ""), \(video.displayTitle)\(watched ? ", watched" : "")\(aired ? "" : ", not aired yet")")
        .accessibilityAddTraits(.isButton)
        // Beside the row rather than in it: a button inside a link would open both.
        .overlay(alignment: .trailing) {
            if aired {
                DownloadButton(route: StreamRoute(meta: meta, video: video)) { status in
                    Image(systemName: status.symbol)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(status.item == nil ? Color.inkMuted : status.item?.state == .failed ? Color.danger : Color.accent)
                        .frame(width: 44, height: 60).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
