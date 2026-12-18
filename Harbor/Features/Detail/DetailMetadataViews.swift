import SwiftUI

// Pieces the detail page gains from the optional metadata services:
// OMDb rating chips, TMDB "Watch on" providers and the movie-collection row.

struct PersonRoute: Hashable {
    var id: Int
    var name: String
    var photo: URL? = nil
}

struct CollectionRoute: Hashable {
    var id: Int
    var name: String
}

extension View {
    /// Registers the person and collection pages.
    func metadataDestinations() -> some View {
        self
            .navigationDestination(for: PersonRoute.self) { PersonView(route: $0) }
            .navigationDestination(for: CollectionRoute.self) { CollectionView(route: $0) }
    }
}

/// The bar title of a person or collection page. Studio has the name on the page, so the bar shows it after scrolling.
struct DetailPageTitle: ViewModifier {
    let title: String
    let after: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        if Studio.on { content.studioBarTitle(title, after: after) } else { content.navigationTitle(title).navigationBarTitleDisplayMode(.inline) }
    }
}

// MARK: - Ratings

/// IMDb, Rotten Tomatoes and Metascore chips. Falls back to the single star score when OMDb has nothing.
struct DetailRatingChips: View {
    let meta: MetaItem
    let omdb: OMDBScores?
    var mdblist: MDBListScores?
    /// TMDB's own score, shown only when IMDb's isn't known.
    var tmdb: String?

    private var imdbRating: String? {
        omdb?.imdbRating ?? (meta.imdb != nil ? OMDB.validRating(meta.imdbRating) : nil)
    }

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    /// Plain numbers with the name of the site under each.
    private var studio: some View {
        let scores: [(String, String, String)] = [
            imdbRating.map { ($0, "IMDb", "\($0) on IMDb") },
            (omdb?.rtCritics).map { ("\($0)%", "Rotten Tomatoes", "\($0) percent on Rotten Tomatoes") },
            (mdblist?.rtAudience).map { ("\($0)%", "Audience", "\($0) percent from the Rotten Tomatoes audience") },
            (omdb?.metascore ?? mdblist?.metacritic).map { ("\($0)", "Metascore", "Metascore \($0)") },
            (mdblist?.letterboxd).map { let s = String(format: "%.1f", $0); return (s, "Letterboxd", "\(s) of 5 on Letterboxd") },
            (mdblist?.trakt).map { ("\($0)%", "Trakt", "\($0) percent on Trakt") },
            imdbRating == nil ? tmdb.map { ($0, "TMDB", "\($0) on TMDB") } : nil,
        ].compactMap { $0 }
        return HStack(alignment: .top, spacing: 26) {
            ForEach(scores, id: \.1) { DetailStat(value: $0.0, label: $0.1).accessibilityElement(children: .ignore).accessibilityLabel($0.2) }
        }
    }

    @ViewBuilder private var classic: some View {
        let hasCritics = omdb?.rtCritics != nil || omdb?.metascore != nil || mdblist != nil
        let metascore = omdb?.metascore ?? mdblist?.metacritic
        if hasCritics || (omdb != nil && imdbRating != nil) {
            HStack(spacing: 8) {
                if let r = imdbRating {
                    chip(label: "\(r) on IMDb") {
                        Text("IMDb")
                            .font(.system(size: 10.5, weight: .heavy))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5).frame(height: 17)
                            .background(Color(red: 0.96, green: 0.77, blue: 0.09), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(r)
                    }
                }
                if let rt = omdb?.rtCritics {
                    chip(label: "\(rt) percent on Rotten Tomatoes") {
                        Circle()
                            .fill(rt >= 60 ? Color(red: 0.98, green: 0.20, blue: 0.04) : Color(red: 0.35, green: 0.62, blue: 0.16))
                            .frame(width: 13, height: 13)
                            .overlay(alignment: .top) {
                                Image(systemName: "leaf.fill").font(.system(size: 6.5, weight: .bold))
                                    .foregroundStyle(Color(red: 0.2, green: 0.6, blue: 0.2)).offset(y: -4)
                                    .opacity(rt >= 60 ? 1 : 0)
                            }
                        Text("\(rt)%")
                    }
                }
                if let audience = mdblist?.rtAudience {
                    chip(label: "\(audience) percent from the Rotten Tomatoes audience") { plain("Audience"); Text("\(audience)%") }
                }
                if let mc = metascore {
                    chip(label: "Metascore \(mc)") {
                        Text("\(mc)")
                            .font(.system(size: 11.5, weight: .heavy)).monospacedDigit()
                            .foregroundStyle(mc >= 40 && mc < 61 ? .black : .white)
                            .frame(minWidth: 22, minHeight: 19)
                            .background(mc >= 61 ? Color(red: 0.24, green: 0.66, blue: 0.24)
                                            : mc >= 40 ? Color(red: 1.0, green: 0.8, blue: 0.2)
                                            : Color(red: 0.9, green: 0.2, blue: 0.15),
                                        in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text("Metascore").foregroundStyle(Color.inkMuted)
                    }
                }
                if let letterboxd = mdblist?.letterboxd {
                    chip(label: "\(String(format: "%.1f", letterboxd)) of 5 on Letterboxd") { plain("Letterboxd"); Text(String(format: "%.1f", letterboxd)) }
                }
                if let trakt = mdblist?.trakt { chip(label: "\(trakt) percent on Trakt") { plain("Trakt"); Text("\(trakt)%") } }
                if imdbRating == nil, let tmdb { chip(label: "\(tmdb) on TMDB") { plain("TMDB"); Text(tmdb) } }
            }
        } else if let r = meta.ratingValue {
            HStack(spacing: 3) {
                Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Color.accent)
                Text(String(format: "%.1f", r)).fontWeight(.semibold).monospacedDigit().foregroundStyle(Color.ink)
            }
            .font(.system(size: 14.5, weight: .medium))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Rated \(String(format: "%.1f", r)) out of 10")
        }
    }

    private func plain(_ name: String) -> some View { Text(name).foregroundStyle(Color.inkMuted) }

    private func chip<Content: View>(label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
            .foregroundStyle(Color.ink)
            .lineLimit(1)
            .padding(.horizontal, 9).frame(height: 30)
            .background(Color.elevated, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.edgeSoft, lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
}

/// A number or word with a small grey name under it.
struct DetailStat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.studio(17, .semibold)).monospacedDigit().foregroundStyle(Color.ink)
            Text(label).font(.studio(12)).foregroundStyle(Color.inkSubtle)
        }
        .lineLimit(1)
    }
}

// MARK: - Watch providers

/// "Watch on" row: the services streaming this title in the user's region.
struct WatchProvidersRow: View {
    let providers: [WatchProvider]
    let region: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Watch on", subtitle: Studio.on ? "\(MetadataStore.regionName(region)), data by JustWatch"
                          : "Streaming in \(MetadataStore.regionName(region)) · data by JustWatch")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(providers) { p in
                        Button {
                            if let link = p.link { openURL(link) }
                        } label: {
                            HStack(spacing: 8) {
                                RemoteImage(url: p.logo, maxPoints: 40)
                                    .frame(width: 28, height: 28)
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Text(p.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                            }
                            .padding(.leading, 6).padding(.trailing, 13)
                            .frame(height: 44)
                            .background(Studio.on ? Color.elevated : Color.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Studio.on ? Color.clear : Color.edgeSoft, lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.pressScale)
                        .disabled(p.link == nil)
                        .accessibilityLabel(p.name)
                        .accessibilityHint("Opens where to watch")
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Collection

/// "Part of the X Collection" row that opens the collection grid.
struct CollectionRow: View {
    let collection: TMDBCollectionRef

    var body: some View {
        NavigationLink(value: CollectionRoute(id: collection.id, name: collection.name)) {
            if Studio.on { studio } else { classic }
        }
        .buttonStyle(.pressScale)
        .padding(.horizontal, Spacing.page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Part of \(collection.name)")
        .accessibilityAddTraits(.isButton)
    }

    private var studio: some View {
        StudioRow(title: collection.name, detail: "All films of this collection") {
            RemoteImage(url: collection.poster ?? collection.backdrop, maxPoints: 90) {
                ZStack {
                    Color.elevated
                    Image(systemName: "square.stack").foregroundStyle(Color.inkSubtle)
                }
            }
            .frame(width: 46, height: 69)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } trailing: {
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
        }
    }

    private var classic: some View {
        HStack(spacing: 12) {
            RemoteImage(url: collection.poster ?? collection.backdrop, maxPoints: 90) {
                ZStack {
                    Color.elevated
                    Image(systemName: "square.stack.fill").foregroundStyle(Color.inkSubtle)
                }
            }
            .frame(width: 46, height: 69)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Part of").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.inkSubtle)
                Text(collection.name)
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkSubtle)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }
}

// MARK: - Shared grid

/// Fixed poster grid for a list that is already loaded. Posters push the detail page.
struct StaticMetaGrid: View {
    let metas: [MetaItem]
    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: Studio.on ? 20 : 16) {
            ForEach(metas) { meta in
                NavigationLink(value: meta) {
                    if Studio.on { studio(meta) } else { classic(meta) }
                }
                .buttonStyle(.pressScale)
                .metaContextMenu(meta)
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func classic(_ meta: MetaItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PosterImage(meta: meta).aspectRatio(2.0 / 3.0, contentMode: .fit)
            Text(meta.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.inkMuted).lineLimit(1)
            if let y = meta.year {
                Text(y).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle).lineLimit(1)
            }
        }
    }

    private func studio(_ meta: MetaItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PosterImage(meta: meta).aspectRatio(2.0 / 3.0, contentMode: .fit)
            StudioCardText(title: meta.name, detail: meta.studioLine)
        }
    }
}

struct MetaGridSkeleton: View {
    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)]
    var body: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(0..<9, id: \.self) { _ in Skeleton().aspectRatio(2.0 / 3.0, contentMode: .fit) }
        }
        .padding(.horizontal, Spacing.page)
    }
}
