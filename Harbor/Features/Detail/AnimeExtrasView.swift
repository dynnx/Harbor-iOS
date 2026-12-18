import SwiftUI

/// The parts of an anime's page that films and shows don't have: where it ranks, its characters, the seasons and
/// films around it, and what its viewers also liked.
struct AnimeExtrasView: View {
    /// Studio shows these in different tabs of the page.
    enum Part { case facts, characters, related }

    let extras: AnimeExtras
    var part: Part? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            stats
            if !extras.services.isEmpty { services }
            if !extras.characters.isEmpty { characters }
            let around = extras.relations.sorted { ($0.entry.year ?? 9999) < ($1.entry.year ?? 9999) }
            if !around.isEmpty { rail("Seasons and films", around.map { ($0.entry.meta, [$0.label, $0.entry.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")) }) }
            if !extras.recommendations.isEmpty { rail("Viewers also liked", extras.recommendations.map { ($0.meta, $0.year.map(String.init) ?? "") }) }
        }
    }

    // MARK: Studio

    @ViewBuilder private var studio: some View {
        VStack(alignment: .leading, spacing: 28) {
            if part == nil || part == .facts {
                studioStats
                if !extras.services.isEmpty { studioServices }
            }
            if part == nil || part == .characters, !extras.characters.isEmpty { studioCharacters }
            if part == nil || part == .related {
                let around = extras.relations.sorted { ($0.entry.year ?? 9999) < ($1.entry.year ?? 9999) }
                if !around.isEmpty { studioRail("Seasons and films", around.map { ($0.entry.meta, [$0.label, $0.entry.year.map(String.init)].compactMap { $0 }.joined(separator: ", ")) }) }
                if !extras.recommendations.isEmpty { studioRail("Viewers also liked", extras.recommendations.map { ($0.meta, $0.year.map(String.init) ?? "") }) }
            }
        }
    }

    private var studioStats: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 26) {
                ForEach(statItems, id: \.1) { value, label in DetailStat(value: value, label: label).accessibilityElement(children: .combine) }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    private var studioServices: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Streaming on")
            FlowLayout(spacing: 8) {
                ForEach(extras.services) { s in
                    Button { if let url = URL(string: s.url) { openURL(url) } } label: {
                        HStack(spacing: 6) { Text(s.site); Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).opacity(0.6) }
                    }
                    .buttonStyle(.studio(.secondary, size: .small))
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    private var studioCharacters: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Characters")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(extras.characters) { c in
                        VStack(spacing: 8) {
                            RemoteImage(url: c.image.flatMap(URL.init(string:)), maxPoints: 100) { Color.elevated }
                                .frame(width: 80, height: 80).clipShape(Circle())
                            VStack(spacing: 2) {
                                Text(c.name).font(.studio(Studio.metaSize, .medium)).foregroundStyle(Color.ink)
                                if let voice = c.voice { Text(voice).font(.studio(12)).foregroundStyle(Color.inkSubtle) }
                            }
                        }
                        .lineLimit(2).multilineTextAlignment(.center).frame(width: 92)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel([c.name, c.role, c.voice.map { "voiced by \($0)" }].compactMap { $0 }.joined(separator: ", "))
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    private func studioRail(_ title: String, _ items: [(MetaItem, String)]) -> some View {
        VStack(alignment: .leading, spacing: Studio.headerGap) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items, id: \.0.id) { meta, line in
                        NavigationLink(value: meta) {
                            VStack(alignment: .leading, spacing: 8) {
                                PosterImage(meta: meta).frame(width: 118, height: 177)
                                StudioCardText(title: meta.name, detail: line)
                            }
                            .frame(width: 118, alignment: .leading)
                        }
                        .buttonStyle(.pressScale)
                        .metaContextMenu(meta)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    // MARK: Classic

    private var statItems: [(String, String)] {
        [
            extras.score.map { ("\($0)%", "AniList score") },
            extras.ratedRank.map { ("#\($0)", "Ranked") },
            extras.popularRank.map { ("#\($0)", "Popularity") },
            extras.popularity.map { ($0.formatted(.number.notation(.compactName)), "People") },
            extras.studios.first.map { ($0, "Studio") },
            extras.source.map { ($0, "Made from") },
        ].compactMap { $0 }
    }

    private var stats: some View {
        let items = statItems
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(items, id: \.1) { value, label in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(value).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Color.ink).lineLimit(1)
                        Text(label).font(.caption).foregroundStyle(Color.inkSubtle)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10).harborCard()
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, Spacing.page)
        }
        .scrollClipDisabled()
    }

    private var services: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Streaming on")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(extras.services) { s in
                        Button { if let url = URL(string: s.url) { openURL(url) } } label: {
                            Label(s.site, systemImage: "arrow.up.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
                                .padding(.horizontal, 14).frame(height: 44).background(Color.surface, in: Capsule())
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

    private var characters: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Characters")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(extras.characters) { c in
                        VStack(spacing: 5) {
                            RemoteImage(url: c.image.flatMap(URL.init(string:)), maxPoints: 100) { Color.elevated }
                                .frame(width: 82, height: 110).clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                            Text(c.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.ink)
                            if let voice = c.voice { Text(voice).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle) }
                        }
                        .lineLimit(2).multilineTextAlignment(.center).frame(width: 92)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel([c.name, c.role, c.voice.map { "voiced by \($0)" }].compactMap { $0 }.joined(separator: ", "))
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    private func rail(_ title: String, _ items: [(MetaItem, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.rail) {
                    ForEach(items, id: \.0.id) { meta, line in
                        NavigationLink(value: meta) {
                            VStack(alignment: .leading, spacing: 5) {
                                PosterImage(meta: meta).frame(width: 118, height: 177)
                                Text(meta.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.inkMuted).lineLimit(2).multilineTextAlignment(.leading)
                                if !line.isEmpty { Text(line).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle).lineLimit(1) }
                            }
                            .frame(width: 118, alignment: .leading)
                        }
                        .buttonStyle(.pressScale)
                        .metaContextMenu(meta)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}
