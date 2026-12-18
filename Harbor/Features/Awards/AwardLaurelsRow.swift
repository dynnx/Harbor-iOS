import SwiftUI

/// Compact row of laurels for one title's award wins and nominations. Renders nothing when the bundled
/// tables have no entry, so it can be dropped into the detail page unconditionally:
///
///     AwardLaurelsRow(imdbId: meta.imdb, title: meta.name, year: meta.yearInt)
///
/// `title`/`year` are optional; with them the row also finds titles the table lists without an IMDb id
/// and anime award winners (which the bundled anime tables key by title).
struct AwardLaurelsRow: View {
    var imdbId: String?
    var title: String? = nil
    var year: Int? = nil
    /// Make each laurel a link to that ceremony's page. Needs
    /// `.navigationDestination(for: AwardsRoute.self) { AwardsView(route: $0) }` on the enclosing stack.
    var linksToAwards: Bool = false
    /// Horizontal inset of the scrolling content; the row itself runs edge to edge.
    var inset: CGFloat = Spacing.page

    private let store = AwardsStore.shared

    private struct Laurel: Identifiable {
        var id: String
        var type: String
        var headline: String
        var line: String
        var won: Bool
        var year: Int?
    }

    private var laurels: [Laurel] {
        guard store.isLoaded else { return [] }
        var out = store.tallies(imdbId: imdbId, title: title, year: year).map { t in
            let shorthand = store.ceremony(t.type)?.shorthand
            return Laurel(id: t.type, type: t.type,
                          headline: AwardLabels.headline(t.type, shorthand: shorthand) + (t.wins > 0 ? " Winner" : " Nominee"),
                          line: AwardLabels.line(t, shorthand: shorthand), won: t.wins > 0, year: nil)
        }
        if let title {
            // Grouped per award body, most prestigious first (anime-awards.ts `groupWinsBySource`).
            let wins = store.animeWins(title: title, releaseYear: year)
            let groups = Dictionary(grouping: wins, by: \.source)
            let sources = store.animeSources.filter { groups[$0.id] != nil }.sorted { $0.prestige > $1.prestige }
            for s in sources {
                let list = groups[s.id] ?? []
                guard let top = list.first else { continue }
                let line = list.count == 1 ? "\(top.categoryName) · \(top.year)"
                    : "\(top.categoryName) · \(top.year) + \(list.count - 1) more"
                out.append(Laurel(id: "anime-" + s.id, type: s.id, headline: s.name, line: line, won: true, year: top.year))
            }
        }
        return out
    }

    var body: some View {
        let items = laurels
        Group {
            if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(items) { item in
                            if linksToAwards {
                                NavigationLink(value: AwardsRoute(ceremony: item.type, year: item.year)) { chip(item) }
                                    .buttonStyle(.pressScale)
                            } else {
                                chip(item)
                            }
                        }
                    }
                    .padding(.horizontal, inset)
                }
                .scrollClipDisabled()
                .transition(.opacity)
            }
        }
        .task { await store.ensureLoaded() }
    }

    @ViewBuilder private func chip(_ item: Laurel) -> some View {
        if Studio.on { studioChip(item) } else { classicChip(item) }
    }

    /// A flat card with quiet laurels; a win is brighter than a nomination.
    private func studioChip(_ item: Laurel) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "laurel.leading").font(.system(size: 22, weight: .regular)).foregroundStyle(Color.ink.opacity(item.won ? 0.85 : 0.35))
            VStack(spacing: 2) {
                Text(item.headline).font(.studio(Studio.metaSize, .semibold)).foregroundStyle(Color.ink)
                Text(item.line).font(.studio(12)).foregroundStyle(Color.inkMuted)
            }
            .lineLimit(1)
            Image(systemName: "laurel.trailing").font(.system(size: 22, weight: .regular)).foregroundStyle(Color.ink.opacity(item.won ? 0.85 : 0.35))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .studioGroup()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.headline). \(item.line)")
    }

    private func classicChip(_ item: Laurel) -> some View {
        let tint = Color.awardLaurel(item.type)
        return HStack(spacing: 6) {
            Image(systemName: "laurel.leading")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(tint.opacity(item.won ? 1 : 0.55))
            VStack(spacing: 1) {
                Text(item.headline.uppercased())
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(Color.inkSubtle)
                    .lineLimit(1)
                Text(item.line)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
            }
            Image(systemName: "laurel.trailing")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(tint.opacity(item.won ? 1 : 0.55))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.headline). \(item.line)")
    }
}
