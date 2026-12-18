import SwiftUI

/// "What do you watch?" Only the sports and games picked here appear on the Sports page.
struct SportsSetupView: View {
    /// Called by "Done" on the first visit. As a page of its own, each tap counts at once and there is no button.
    var onDone: (() -> Void)?

    @State private var favorites = SportsFavoritesStore.shared
    @State private var esports = SportsEsportsStore.shared
    @State private var groups: Set<String> = []
    @State private var games: Set<SportsEsportsTitle> = []
    @State private var ready = false

    var body: some View {
        ScrollView { list.padding(.top, 8).padding(.bottom, 24) }
            .safeAreaInset(edge: .bottom) { if let onDone { done(onDone) } }
            .harborBackground()
    }

    @ViewBuilder
    private func done(_ onDone: @escaping () -> Void) -> some View {
        if Studio.on { studioDone(onDone) } else { classicDone(onDone) }
    }

    /// A flat bar: the page stops above it, under a faint line.
    private func studioDone(_ onDone: @escaping () -> Void) -> some View {
        let empty = groups.isEmpty && games.isEmpty
        return HStack(spacing: 10) {
            Button("Show everything") { favorites.showEverything(); onDone() }.buttonStyle(.studio(.secondary, size: .large))
            Button { apply(); onDone() } label: { Text("Done").frame(maxWidth: .infinity) }
                .buttonStyle(.studio(.primary, size: .large, fill: true)).disabled(empty).opacity(empty ? 0.4 : 1).animation(.studioBase, value: empty)
        }
        .padding(.horizontal, Spacing.page).padding(.vertical, 12)
        .background { Color.canvas.ignoresSafeArea() }
        .overlay(alignment: .top) { SportsLine() }
    }

    private func classicDone(_ onDone: @escaping () -> Void) -> some View {
        let empty = groups.isEmpty && games.isEmpty
        return HStack(spacing: 10) {
            Button("Show everything") { favorites.showEverything(); onDone() }.buttonStyle(GlassPillStyle())
            Button { apply(); onDone() } label: { Text("Done").frame(maxWidth: .infinity) }.buttonStyle(PrimaryPillStyle()).disabled(empty).opacity(empty ? 0.4 : 1)
        }
        .padding(.horizontal, Spacing.page).padding(.vertical, 10)
        .background { LinearGradient(colors: [.clear, Color.canvas], startPoint: .top, endPoint: .center).ignoresSafeArea() }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What do you watch?").font(Studio.on ? .studio(Studio.titleSize, .semibold) : .display(26, weight: .semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Text("Only what you pick shows up in Sports. You can change it any time.").font(.system(size: Studio.on ? Studio.labelSize : 14.5)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                ForEach(SportsEsportsTitle.allCases) { title in
                    tile(title == .lol ? "League" : title.shortName, "gamecontroller.fill", title.accent, on: games.contains(title)) { games.formSymmetricDifference([title]) }
                }
                ForEach(SportsLeagueCatalog.populatedGroups) { group in
                    tile(group.name, group.symbol, Color.accent, on: groups.contains(group.key)) { groups.formSymmetricDifference([group.key]) }
                }
                ForEach(SportsCalendarSport.allCases) { sport in
                    tile(sport.title, sport.symbol, Color.accent, on: groups.contains(sport.groupKey)) { groups.formSymmetricDifference([sport.groupKey]) }
                }
            }
        }
        .padding(.horizontal, Spacing.page)
        .onAppear {
            guard !ready else { return }
            ready = true
            // On the first visit only what they already follow is ticked.
            groups = favorites.needsSetup && !favorites.favorites.personalized ? Set(favorites.teams.map(\.group)) : favorites.groups
            games = favorites.needsSetup ? Set(esports.teams.map(\.title)) : Set(SportsBoardStore.shared.esportsTitles)
        }
    }

    private func apply() {
        favorites.choose(groups: groups)
        esports.setTitles(SportsEsportsTitle.allCases.filter(games.contains))
    }

    private func tile(_ name: String, _ symbol: String, _ tint: Color, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.select(); action(); if onDone == nil { apply() } } label: {
            if Studio.on { studioTile(name, symbol, on: on) } else { VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(on ? tint : Color.inkSubtle).frame(height: 30)
                Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? Color.ink : Color.inkMuted).lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 88)
            .background(on ? Color.accentSoft : Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(on ? Color.accent : Color.edgeSoft, lineWidth: on ? 1.5 : 1)) }
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension SportsSetupView {
    /// A flat tile: grey sign, name, and a white check once chosen.
    fileprivate func studioTile(_ name: String, _ symbol: String, on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: symbol).font(.system(size: 19)).foregroundStyle(on ? Color.ink : Color.inkSubtle).frame(height: 24)
                Spacer(minLength: 4)
                Image(systemName: "checkmark.circle.fill").font(.system(size: 19)).foregroundStyle(Color.canvasBase, Color.ink)
                    .opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.8)
            }
            Spacer(minLength: 8)
            Text(name).font(.studio(Studio.labelSize, .medium)).foregroundStyle(on ? Color.ink : Color.inkMuted).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 92)
        .background(on ? Color.elevated : Color.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .animation(.studioBase, value: on)
    }
}

struct SportsChooseView: View {
    var body: some View {
        SportsSetupView().navigationTitle("Sports you watch").navigationBarTitleDisplayMode(.inline)
    }
}
