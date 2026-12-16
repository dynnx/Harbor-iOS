import SwiftUI

/// Discover's first page: today's picks for this person, and the ways into everything else.
struct DiscoverForYou: View {
    let links: AnyView
    @State private var model = BrowseRailsModel()
    @State private var pick: MetaItem?
    @State private var builtFor = ""

    private var key: String { "\(AppSettings.shared.hasTMDB)|\(BrowseSeed.daily())|\(HomeRailsStore.shared.signature)" }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Spacing.section) {
            VStack(spacing: 12) {
                DiscoverQuickActions()
                links
            }
            places
            if let pick { CriticsPickCard(meta: pick) }
            if AppSettings.shared.hasTMDB { ServicesRail() } else { BrowseKeyNotice() }
            BrowseRailsList(model: model)
        }
        .padding(.top, 6)
        .task(id: key) {
            guard builtFor != key else { return }
            let affinity = await BrowseTasteStore.shared.current()
            model.onShown = { BrowseDailyRails.record($0) }
            model.show(BrowseDailyRails.rails(affinity: affinity), affinity: affinity)
            builtFor = key
            pick = await CriticsPick.today()
        }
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
            }
            .padding(.horizontal, Spacing.page)
        }
        .scrollClipDisabled()
    }

    private func place(_ title: String, _ symbol: String, _ route: BrowseRoute) -> some View {
        NavigationLink(value: route) { PlaceLabel(title: title, symbol: symbol) }.buttonStyle(.pressScale)
    }
}

private struct PlaceLabel: View {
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
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Streaming services")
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
        let tint = RGBA(hex: service.tint) ?? .black
        Text(service.name).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75).padding(10)
            .frame(width: 138, height: 78)
            // Darkened so white names read on the bright brands too.
            .background(LinearGradient(colors: [tint.mixed(with: .black, 0.35).color, tint.mixed(with: .black, 0.62).color], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .accessibilityLabel(service.name)
    }
}
