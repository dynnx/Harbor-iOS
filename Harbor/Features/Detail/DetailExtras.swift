import SwiftUI
import Charts

/// The sheets a title's page can open.
enum DetailSheet: Identifiable, Hashable {
    case ratings, parents, reviews, rate
    case gallery(Int)

    var id: String {
        switch self { case .ratings: "ratings"; case .parents: "parents"; case .reviews: "reviews"; case .rate: "rate"; case .gallery(let i): "gallery\(i)" }
    }
}

extension View {
    /// The card behind a block of text: outlined in the classic look, flat in Studio.
    @ViewBuilder func detailCard() -> some View { if Studio.on { studioGroup() } else { harborCard() } }
}

// MARK: - More about a title

/// Rows that open episode ratings, reviews and the parents' guide.
struct DetailMoreRows: View {
    let hasEpisodeRatings: Bool
    let hasReviews: Bool
    let hasGuide: Bool
    let open: (DetailSheet) -> Void

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    @ViewBuilder private var studio: some View {
        let rows: [(String, String, String, DetailSheet)] = [
            hasEpisodeRatings ? ("chart.xyaxis.line", "Episode ratings", "How people scored every episode", .ratings) : nil,
            hasReviews ? ("text.bubble", "Reviews", "What people wrote", .reviews) : nil,
            hasGuide ? ("figure.and.child.holdinghands", "Parents' guide", "Violence, language and more", .parents) : nil,
        ].compactMap { $0 }
        if !rows.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    Button { open(row.3) } label: {
                        StudioRow(title: row.1, detail: row.2) {
                            Image(systemName: row.0).font(.system(size: 17)).foregroundStyle(Color.inkMuted).frame(width: 26)
                        } trailing: {
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                        }
                        .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.edgeSoft).frame(height: 1).padding(.leading, 40) } }
                    }
                    .buttonStyle(StudioDimStyle())
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    @ViewBuilder private var classic: some View {
        if hasEpisodeRatings || hasReviews || hasGuide {
            VStack(spacing: 0) {
                if hasEpisodeRatings {
                    row("chart.xyaxis.line", "Episode ratings", "How people scored every episode", .ratings)
                    if hasReviews || hasGuide { Divider().overlay(Color.edgeSoft).padding(.leading, 54) }
                }
                if hasReviews {
                    row("text.bubble", "Reviews", "What people wrote", .reviews)
                    if hasGuide { Divider().overlay(Color.edgeSoft).padding(.leading, 54) }
                }
                if hasGuide { row("figure.and.child.holdinghands", "Parents' guide", "Violence, language and more", .parents) }
            }
            .harborCard()
            .padding(.horizontal, Spacing.page)
        }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, _ sheet: DetailSheet) -> some View {
        Button { open(sheet) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.accent).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold)).foregroundStyle(Color.ink)
                    Text(detail).font(.footnote).foregroundStyle(Color.inkSubtle)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkSubtle)
            }
            .multilineTextAlignment(.leading).padding(14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Episode ratings

/// Every episode's IMDb score, as a coloured grid or a line.
struct EpisodeRatingsView: View {
    let meta: MetaItem
    let ratings: [String: Double]
    /// Goes to a season on the page behind.
    let show: (Video) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("detail.ratings.graph") private var asGraph = false
    @State private var picked: Video?

    private struct Season: Identifiable { var id: Int; var episodes: [(Video, Double)]; var average: Double }

    private var seasons: [Season] {
        meta.seasons.filter { $0 > 0 }.compactMap { s in
            let rated = meta.episodes(in: s).compactMap { v in v.episode.flatMap { ratings["\(s):\($0)"] }.map { (v, $0) } }
            guard !rated.isEmpty else { return nil }
            return Season(id: s, episodes: rated, average: rated.map(\.1).reduce(0, +) / Double(rated.count))
        }
    }

    static func color(_ rating: Double) -> Color {
        switch rating {
        case 9...: Color(red: 0.20, green: 0.66, blue: 0.40)
        case 8..<9: Color(red: 0.47, green: 0.78, blue: 0.42)
        case 7..<8: Color(red: 0.96, green: 0.80, blue: 0.32)
        case 6..<7: Color(red: 0.96, green: 0.60, blue: 0.28)
        default: Color(red: 0.90, green: 0.40, blue: 0.35)
        }
    }

    var body: some View {
        let seasons = seasons
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HarborSegments("Look", selection: $asGraph, options: [(false, "Grid"), (true, "Graph")])
                    if asGraph { graph(seasons) } else { ForEach(seasons) { grid($0) } }
                }
                .padding(Spacing.page)
            }
            .harborBackground()
            .navigationTitle("Episode ratings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if let picked { card(picked).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
        .presentationDetents([.large])
    }

    private func grid(_ season: Season) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Season \(season.id)").font(.display(19, weight: .medium)).foregroundStyle(Color.ink)
                Spacer()
                Text("Average \(String(format: "%.1f", season.average))").font(.footnote).monospacedDigit().foregroundStyle(Color.inkMuted)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48, maximum: 72), spacing: 6)], spacing: 6) {
                ForEach(season.episodes, id: \.0.id) { video, rating in
                    Button {
                        Haptics.select()
                        withAnimation(.harbor()) { picked = picked == video ? nil : video }
                    } label: {
                        VStack(spacing: 1) {
                            Text("E\(video.episode ?? 0)").font(.system(size: 10.5, weight: Studio.on ? .medium : .semibold)).opacity(0.7)
                            Text(String(format: "%.1f", rating)).font(.system(size: 15, weight: Studio.on ? .semibold : .bold))
                        }
                        .monospacedDigit().foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 46)
                        .background(Self.color(rating), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay { if picked == video { RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Color.ink, lineWidth: 2.5) } }
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel("Season \(season.id), episode \(video.episode ?? 0), \(String(format: "%.1f", rating))")
                }
            }
        }
    }

    private func graph(_ seasons: [Season]) -> some View {
        let points = seasons.flatMap { s in s.episodes.map { (season: s.id, video: $0.0, rating: $0.1) } }
        let low = max(0, (points.map(\.rating).min() ?? 5).rounded(.down) - 0.5)
        return VStack(alignment: .leading, spacing: 10) {
            Chart(Array(points.enumerated()), id: \.offset) { i, p in
                LineMark(x: .value("Episode", i + 1), y: .value("Rating", p.rating), series: .value("Season", p.season))
                    .foregroundStyle(Color.accent).interpolationMethod(.monotone)
                PointMark(x: .value("Episode", i + 1), y: .value("Rating", p.rating))
                    .foregroundStyle(Self.color(p.rating)).symbolSize(picked == p.video ? 160 : 44)
            }
            .chartYScale(domain: low...10)
            .chartXAxis(.hidden)
            .chartScrollableAxes(.horizontal)
            .chartXVisibleDomain(length: max(8, min(points.count, 26)))
            .chartOverlay { chart in
                GeometryReader { space in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { at in
                        guard let frame = chart.plotFrame, let x: Double = chart.value(atX: at.x - space[frame].minX) else { return }
                        let i = min(points.count - 1, max(0, Int(x.rounded()) - 1))
                        Haptics.select()
                        withAnimation(.harbor()) { picked = points[i].video }
                    }
                }
            }
            .frame(height: 300)
            .accessibilityLabel("Ratings from the first episode to the last")
            Text("Each line is a season. Tap near a point to see the episode.").font(.footnote).foregroundStyle(Color.inkSubtle)
        }
    }

    private func card(_ video: Video) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text([video.episodeTag, video.season.flatMap { s in video.episode.flatMap { ratings["\(s):\($0)"] } }.map { String(format: "%.1f on IMDb", $0) }]
                    .compactMap { $0 }.joined(separator: "  ")).font(.footnote.weight(.medium)).foregroundStyle(Color.inkMuted)
                Text(video.displayTitle).font(.callout.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2)
            }
            Spacer(minLength: 8)
            if Studio.on {
                Button("Open") { show(video); dismiss() }.buttonStyle(.studio(.primary))
            } else {
                Button("Open") { show(video); dismiss() }.buttonStyle(AccentButtonStyle()).fixedSize()
            }
        }
        .padding(14).background(Color.elevated, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)).padding(Spacing.page)
    }
}

// MARK: - Parents' guide

struct ParentsGuideView: View {
    let imdb: String
    @Environment(\.dismiss) private var dismiss
    @State private var categories: [ParentsGuideCategory]?
    @State private var failed = false
    @State private var open = Set<String>()
    @State private var revealed = Set<ParentsGuideCategory.Note>()

    var body: some View {
        NavigationStack {
            ScrollView {
                if let categories, categories.isEmpty {
                    EmptyStateView(symbol: "figure.and.child.holdinghands", title: "No guide yet", message: "Nobody has written a parents' guide for this title.").frame(minHeight: 420)
                } else if let categories {
                    VStack(spacing: 12) {
                        ForEach(categories) { section($0) }
                        Text("Written and voted on by people on IMDb.").font(.footnote).foregroundStyle(Color.inkSubtle).padding(.top, 4)
                    }
                    .padding(Spacing.page)
                } else if failed {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load the guide", message: "Check the connection and try again.", actionTitle: "Try again") { Task { await load() } }
                        .frame(minHeight: 420)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 140)
                }
            }
            .harborBackground()
            .navigationTitle("Parents' guide").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task { await load() }
    }

    private func load() async {
        failed = false
        do { categories = try await ParentsGuide.load(imdb) } catch is CancellationError {} catch { failed = true }
    }

    private func tint(_ level: Int) -> Color {
        switch level { case 3: .danger; case 2: Studio.on ? .ink : .accent; case 1: .inkMuted; default: .inkSubtle }
    }

    private func section(_ c: ParentsGuideCategory) -> some View {
        let isOpen = open.contains(c.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.select()
                withAnimation(.harbor()) { open.toggle(c.id) }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.title).font(.callout.weight(.semibold)).foregroundStyle(Color.ink)
                            Spacer(minLength: 8)
                            Text(c.severity).font(.footnote.weight(Studio.on ? .medium : .semibold)).foregroundStyle(tint(c.level))
                        }
                        HStack(spacing: 4) {
                            ForEach(1..<4, id: \.self) { i in Capsule().fill(i <= c.level ? tint(c.level) : Color.raised).frame(height: Studio.on ? 3 : 4) }
                        }
                    }
                    if !c.notes.isEmpty {
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle).rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                }
                .multilineTextAlignment(.leading).padding(14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(c.notes.isEmpty)
            .accessibilityElement(children: .combine)
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(c.notes, id: \.self) { note in
                        if note.isSpoiler, !revealed.contains(note) {
                            Button("Show a spoiler") { withAnimation(.harbor()) { _ = revealed.insert(note) } }.font(.footnote.weight(.medium)).foregroundStyle(Color.accent)
                        } else {
                            Text(note.text).font(.subheadline).foregroundStyle(Color.inkMuted).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding([.horizontal, .bottom], 14)
            }
        }
        .detailCard()
    }
}

// MARK: - Reviews

struct TitleReviewsView: View {
    let meta: MetaItem
    /// The ones that came with the page.
    let known: [TitleReview]
    @Environment(\.dismiss) private var dismiss
    @State private var reviews: [TitleReview]?
    @State private var expanded = Set<String>()

    var body: some View {
        NavigationStack {
            ScrollView {
                if let reviews, reviews.isEmpty {
                    EmptyStateView(symbol: "text.bubble", title: "No reviews yet", message: "Nobody has written about this title yet.").frame(minHeight: 420)
                } else if let reviews {
                    LazyVStack(spacing: 12) { ForEach(reviews) { card($0) } }.padding(Spacing.page)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 140)
                }
            }
            .harborBackground()
            .navigationTitle("Reviews").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .task {
            guard reviews == nil else { return }
            var all = known
            if let imdb = meta.imdb { all = await TraktStore.comments(imdb: imdb, isMovie: meta.type == "movie") + known }
            reviews = all
        }
    }

    private func card(_ r: TitleReview) -> some View {
        let isOpen = expanded.contains(r.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(r.author).font(.callout.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1)
                if let rating = r.rating {
                    Label(rating.formatted(.number.precision(.fractionLength(0...1))), systemImage: Studio.on ? "star" : "star.fill").labelStyle(.titleAndIcon)
                        .font(.footnote.weight(Studio.on ? .regular : .semibold)).foregroundStyle(Studio.on ? Color.inkMuted : Color.accent)
                }
                Spacer(minLength: 0)
                if r.likes > 0 { Label("\(r.likes)", systemImage: "heart").font(.footnote).foregroundStyle(Color.inkSubtle).accessibilityLabel("\(r.likes) likes") }
            }
            if r.hasSpoilers, !isOpen {
                Button("This one has spoilers. Show it") { withAnimation(.harbor()) { _ = expanded.insert(r.id) } }
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.accent).frame(minHeight: 36)
            } else {
                Button { withAnimation(.harbor()) { expanded.toggle(r.id) } } label: {
                    Text(r.text).font(.subheadline).foregroundStyle(Color.inkMuted).lineSpacing(2).lineLimit(isOpen ? nil : 6)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            Text([r.source, r.date?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(Color.inkSubtle)
        }
        .padding(14).detailCard()
    }
}

// MARK: - Rate on Trakt

struct TraktRateView: View {
    let meta: MetaItem
    @Binding var rating: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        VStack(spacing: 18) {
            Text("Rate \(meta.name)").font(.display(22, weight: .medium)).foregroundStyle(Color.ink).multilineTextAlignment(.center).lineLimit(2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(1...10, id: \.self) { n in
                    Button { save(n) } label: {
                        Text("\(n)").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(rating == n ? Color.canvasBase : Color.ink)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(rating == n ? Color.ink : Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityAddTraits(rating == n ? .isSelected : [])
                }
            }
            .disabled(saving)
            if failed { StatusLine(kind: .failure, text: "Trakt didn't save that. Try again in a moment.") }
            if rating != nil {
                if Studio.on {
                    Button("Remove my rating", role: .destructive) { save(nil) }.buttonStyle(.studio(.quiet)).disabled(saving)
                } else {
                    Button("Remove my rating", role: .destructive) { save(nil) }.disabled(saving)
                }
            }
        }
        .padding(24)
        .presentationDetents([.height(330)])
        .presentationBackground(Color.canvas)
    }

    private func save(_ value: Int?) {
        saving = true
        failed = false
        Task {
            defer { saving = false }
            if await TraktStore.shared.rate(meta, value) { Haptics.success(); rating = value; dismiss() } else { Haptics.warn(); failed = true }
        }
    }
}

// MARK: - Pictures

struct DetailGalleryRow: View {
    let urls: [URL]
    let open: (Int) -> Void

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    /// Two pictures beside each other.
    private var studio: some View {
        VStack(alignment: .leading, spacing: Studio.headerGap) {
            SectionHeader(title: "Pictures")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 300), spacing: 12)], spacing: 12) {
                ForEach(Array(urls.prefix(20).enumerated()), id: \.offset) { i, url in
                    Button { open(i) } label: {
                        Color.surface.aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay { RemoteImage(url: url, maxPoints: 300) }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel("Picture \(i + 1) of \(min(urls.count, 20))")
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Pictures")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Spacing.rail) {
                    ForEach(Array(urls.prefix(20).enumerated()), id: \.offset) { i, url in
                        Button { open(i) } label: {
                            RemoteImage(url: url, maxPoints: 240).frame(width: 214, height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                        }
                        .buttonStyle(.pressScale)
                        .accessibilityLabel("Picture \(i + 1) of \(min(urls.count, 20))")
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

struct DetailGalleryView: View {
    let urls: [URL]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TabView(selection: $index) {
            ForEach(Array(urls.prefix(20).enumerated()), id: \.offset) { i, url in
                RemoteImage(url: url, contentMode: .fit, maxPoints: 1200) { ProgressView() }.tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(.black)
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Close")
                Spacer()
                Text("\(index + 1) of \(min(urls.count, 20))").monospacedDigit()
                Spacer()
                ShareLink(item: urls[index]) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }.accessibilityLabel("Share picture")
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 12)
        }
        .alwaysDark()
    }
}

// MARK: - Trailers

struct DetailVideosRow: View {
    let videos: [MetaTrailer]
    let play: (MetaTrailer) -> Void

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        VStack(alignment: .leading, spacing: Studio.headerGap) {
            SectionHeader(title: "Trailers and extras")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Studio.cardGap) {
                    ForEach(videos.prefix(16), id: \.ytId) { video in
                        Button { play(video) } label: {
                            StudioLandscapeCard(title: video.title ?? "Trailer", image: URL(string: "https://i.ytimg.com/vi/\(video.ytId)/mqdefault.jpg"), width: 240)
                        }
                        .buttonStyle(.pressScale)
                        .accessibilityLabel("Play \(video.title ?? "trailer")")
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Trailers and extras")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.rail) {
                    ForEach(videos.prefix(16), id: \.ytId) { video in
                        Button { play(video) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                RemoteImage(url: URL(string: "https://i.ytimg.com/vi/\(video.ytId)/mqdefault.jpg"), maxPoints: 240)
                                    .frame(width: 200, height: 112)
                                    .overlay { Image(systemName: "play.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(.white).frame(width: 38, height: 38).background(.black.opacity(0.5), in: Circle()) }
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                                Text(video.title ?? "Trailer").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.inkMuted).lineLimit(2)
                                    .multilineTextAlignment(.leading).frame(width: 200, alignment: .leading)
                            }
                        }
                        .buttonStyle(.pressScale)
                        .accessibilityLabel("Play \(video.title ?? "trailer")")
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Seasons

/// Season posters with the number of episodes; the chosen season's story goes under them.
struct SeasonPicker: View {
    let numbers: [Int]
    let seasons: [TitleSeason]
    let current: Int
    let choose: (Int) -> Void

    var body: some View {
        let info = Dictionary(seasons.map { ($0.number, $0) }) { a, _ in a }
        VStack(alignment: .leading, spacing: 12) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(numbers, id: \.self) { n in
                            let chosen = n == current
                            Button { choose(n) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    RemoteImage(url: info[n]?.poster, maxPoints: 110) {
                                        ZStack { Color.elevated; Text(n == 0 ? "SP" : "\(n)").font(.display(26, weight: .semibold)).foregroundStyle(Color.inkSubtle) }
                                    }
                                    .frame(width: 92, height: 138)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                                    .overlay { RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(chosen ? Color.accent : Color.hairline, lineWidth: chosen ? 2.5 : 1) }
                                    Text(n == 0 ? "Specials" : "Season \(n)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(chosen ? Color.ink : Color.inkMuted)
                                    if let s = info[n] {
                                        Text([s.year, s.episodes > 0 ? "\(s.episodes) ep." : nil].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
                                    }
                                }
                                .lineLimit(1).frame(width: 92, alignment: .leading)
                            }
                            .buttonStyle(.pressScale)
                            .id(n)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(n == 0 ? "Specials" : "Season \(n)")
                            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
                .onChange(of: current, initial: true) { withAnimation { proxy.scrollTo(current, anchor: .center) } }
            }
            if let text = info[current]?.overview {
                Text(text).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(4).padding(.horizontal, Spacing.page)
            }
        }
    }
}
