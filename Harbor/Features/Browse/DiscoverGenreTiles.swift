import SwiftUI

/// "Browse by genre": a compact two-row grid of gradient tiles that open Cinemeta's catalog for that genre.
struct DiscoverGenreTiles: View {
    /// The type selected in Discover. Falls back to movies when Cinemeta has no catalog for it.
    let type: String
    @Binding var isExpanded: Bool

    private var ref: CatalogRef? {
        let cinemeta = AddonStore.shared.cinemeta
        let tops = cinemeta.manifest.catalogs.filter { $0.id == "top" && !$0.genreOptions.isEmpty }
        guard let def = tops.first(where: { $0.type == type }) ?? tops.first(where: { $0.type == "movie" }) ?? tops.first
        else { return nil }
        return CatalogRef(addon: cinemeta, catalog: def)
    }

    private var tileHeight: CGFloat { Studio.on ? 78 : 64 }
    private var rows: [GridItem] { [GridItem(.fixed(tileHeight), spacing: 10), GridItem(.fixed(tileHeight), spacing: 10)] }

    var body: some View {
        if let ref {
            VStack(alignment: .leading, spacing: 6) {
                header(ref)
                if isExpanded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHGrid(rows: rows, spacing: 10) {
                            ForEach(Array(ref.catalog.genreOptions.enumerated()), id: \.element) { index, genre in
                                NavigationLink(value: CatalogRoute(ref: ref, genre: genre,
                                                                   title: "\(genre) \(MediaTypes.plural(ref.catalog.type))")) {
                                    if Studio.on { StudioGenreTile(genre: genre) } else { GenreTile(genre: genre, index: index) }
                                }
                                .buttonStyle(.pressScale)
                            }
                        }
                        .padding(.horizontal, Spacing.page)
                    }
                    .frame(height: tileHeight * 2 + 10)
                    .scrollClipDisabled()
                    .transition(.opacity)
                }
            }
        }
    }

    private func header(_ ref: CatalogRef) -> some View {
        Button {
            Haptics.select()
            withAnimation(.harbor()) { isExpanded.toggle() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Browse by genre")
                    .font(Studio.on ? .studio(Studio.sectionSize, .semibold) : .display(21, weight: .medium))
                    .foregroundStyle(Color.ink)
                Text(MediaTypes.plural(ref.catalog.type))
                    .font(Studio.on ? .studio(Studio.metaSize) : .subheadline)
                    .foregroundStyle(Color.inkSubtle)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.inkMuted)
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.page)
        .accessibilityLabel("Browse by genre, \(MediaTypes.plural(ref.catalog.type))")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Studio's genre tile: the genre's name on dimmed artwork from a well-known title.
private struct StudioGenreTile: View {
    let genre: String

    var body: some View {
        Color.surface
            .overlay { if let art { RemoteImage(url: art, maxPoints: 200) { Color.surface }.overlay(Color.black.opacity(0.52)) } }
            .overlay(alignment: .bottomLeading) {
                Text(genre).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 12).padding(.bottom, 10)
            }
            .frame(width: 148, height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(genre)
    }

    private var art: URL? { Self.titles[genre.lowercased()].flatMap { URL(string: "https://images.metahub.space/background/small/\($0)/img") } }

    /// IMDb numbers of the titles whose artwork stands for a genre.
    private static let titles = [
        "action": "tt1392190", "adventure": "tt0120737", "animation": "tt4633694", "biography": "tt15398776", "comedy": "tt2278388",
        "crime": "tt0068646", "documentary": "tt7775622", "drama": "tt0111161", "family": "tt4468740", "fantasy": "tt0457430",
        "history": "tt0172495", "horror": "tt0081505", "mystery": "tt8946378", "romance": "tt3783958", "sci-fi": "tt1856101",
        "science fiction": "tt1856101", "sport": "tt1950186", "thriller": "tt0114369", "war": "tt8579674", "western": "tt1853728",
        "music": "tt2582802", "musical": "tt1485796", "reality-tv": "tt0239195", "talk-show": "tt3530232", "game-show": "tt0159881", "news": "tt0123338",
    ]
}

/// One genre tile: a muted two-stop gradient in the genre's hue with a large ghosted symbol.
private struct GenreTile: View {
    let genre: String
    let index: Int

    var body: some View {
        let hue = GenreStyle.hue(for: genre, index: index)
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.oklch(0.46, 0.10, hue), .oklch(0.27, 0.06, hue + 28)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: GenreStyle.symbol(for: genre))
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(Color.ink.opacity(0.16))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: 6, y: -4)
                .accessibilityHidden(true)
            Text(genre)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
        .frame(width: 148, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.ink.opacity(0.08), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(genre)
    }
}

private enum GenreStyle {
    private static let table: [String: (hue: Double, symbol: String)] = [
        "action": (30, "flame.fill"), "adventure": (145, "map.fill"), "animation": (320, "paintpalette.fill"),
        "biography": (70, "person.text.rectangle.fill"), "comedy": (95, "theatermasks.fill"),
        "crime": (275, "magnifyingglass"), "documentary": (200, "camera.fill"), "drama": (350, "theatermask.and.paintbrush.fill"),
        "family": (165, "figure.2.and.child.holdinghands"), "fantasy": (300, "wand.and.stars"),
        "history": (55, "building.columns.fill"), "horror": (15, "moon.fill"), "mystery": (255, "questionmark.circle.fill"),
        "romance": (5, "heart.fill"), "sci-fi": (230, "sparkles"), "science fiction": (230, "sparkles"),
        "sport": (125, "figure.run"), "thriller": (285, "bolt.fill"), "war": (110, "shield.fill"),
        "western": (45, "sun.max.fill"), "music": (185, "music.note"), "musical": (185, "music.note"),
        "reality-tv": (340, "video.fill"), "talk-show": (215, "bubble.left.and.bubble.right.fill"),
        "game-show": (80, "trophy.fill"), "news": (240, "newspaper.fill"), "short": (175, "timer"),
    ]

    static func hue(for genre: String, index: Int) -> Double {
        table[genre.lowercased()]?.hue ?? Double((index * 47) % 360)
    }
    static func symbol(for genre: String) -> String {
        table[genre.lowercased()]?.symbol ?? "film.fill"
    }
}
