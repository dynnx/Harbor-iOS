import SwiftUI

/// A night of fights in a list: its name, the main fight and how many there are.
struct SportsFightNightRow: View {
    let bouts: [SportsGame]
    var showsLeague = false

    private var main: SportsGame { SportsFightCards.main(bouts) }
    /// The fight whose status speaks for the night.
    private var current: SportsGame {
        bouts.first(where: \.isLive) ?? (bouts.allSatisfy { $0.state == .post } ? main : bouts.first { $0.state == .pre } ?? main)
    }

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text([showsLeague ? main.leagueDef?.name : nil, "\(bouts.count) fights"].compactMap { $0 }.joined(separator: ", "))
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                Spacer(minLength: 4)
                SportsStatusText(game: current)
            }
            Text(main.context?.name ?? main.title).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
            HStack(spacing: 9) {
                HStack(spacing: -8) { ForEach([main.home, main.away], id: \.id) { SportsLogo(url: $0.logoURL, name: $0.name, size: 26, portrait: true) } }
                Text("\(main.home.name) vs \(main.away.name)").font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted).lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var classic: some View {
        let main = SportsFightCards.main(bouts)
        let live = bouts.first(where: \.isLive)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                if showsLeague, let league = main.leagueDef { Text(league.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.inkSubtle) }
                Text(main.context?.name ?? main.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    HStack(spacing: -8) { ForEach([main.home, main.away], id: \.id) { SportsLogo(url: $0.logoURL, name: $0.name, size: 26, portrait: true) } }
                    Text("\(main.home.name) vs \(main.away.name)").font(.system(size: 13)).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
                Text("\(bouts.count) fights").font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
            }
            Spacer(minLength: 4)
            Rectangle().fill(Color.edgeSoft).frame(width: 1)
            SportsStatusText(game: live ?? (bouts.allSatisfy { $0.state == .post } ? main : bouts.first { $0.state == .pre } ?? main)).multilineTextAlignment(.center).frame(width: 86)
        }
        .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// From one fight to the rest of its night.
struct SportsFightCardLink: View {
    let game: SportsGame
    var body: some View {
        NavigationLink(value: SportsRoute.fightCard(game)) {
            HStack {
                Image(systemName: "list.bullet").foregroundStyle(Studio.on ? Color.inkMuted : Color.accent)
                Text("Full card").fontWeight(.semibold)
                Text(game.context?.name ?? "").foregroundStyle(Color.inkMuted).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.inkSubtle)
            }
            .font(.system(size: 14)).foregroundStyle(Color.ink)
            .padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
            .sportsCard().padding(.horizontal, Spacing.page)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
    }
}

/// Every fight of one night, main card first.
struct SportsFightCardView: View {
    let game: SportsGame
    @State private var sections: [SportsFightSection] = []
    @State private var loaded = false
    @State private var failed = false
    @Environment(\.scenePhase) private var phase

    private var bouts: [SportsGame] { sections.flatMap { $0.bouts.map(\.game) } }
    private var first: SportsGame { bouts.min { $0.startMs < $1.startMs } ?? game }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Studio.on ? 26 : 16) {
                VStack(spacing: 6) {
                    Text(game.context?.name ?? game.title).font(Studio.on ? .studio(Studio.titleSize, .semibold) : .display(26)).foregroundStyle(Color.ink).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    if let start = first.start { Text(start.formatted(date: .complete, time: .shortened)).font(.system(size: 14)).foregroundStyle(Color.inkMuted) }
                    Text([game.context?.venue ?? "", SportsFormat.broadcasts(game) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(Color.inkSubtle).multilineTextAlignment(.center)
                    if first.state == .pre, first.start != nil { SportsReminderButton(game: first).padding(.top, 4) }
                }
                .padding(.horizontal, Spacing.page).padding(.top, 14)
                if !sections.isEmpty {
                    ForEach(sections) { section in
                        SportsBlock(title: section.name, note: section.start.map { "From \(SportsFormat.start($0)) · \(section.bouts.count) \(section.bouts.count == 1 ? "fight" : "fights")" }, padded: false) {
                            VStack(spacing: 0) {
                                ForEach(section.bouts) { bout in
                                    NavigationLink(value: SportsRoute.game(bout.game)) { SportsBoutRow(game: bout.game, weight: bout.weight) }.buttonStyle(.plain)
                                    if bout.id != section.bouts.last?.id { Divider().overlay(Color.edgeSoft).padding(.horizontal, 14) }
                                }
                            }
                        }
                    }
                    SportsWhereToWatchBlock(game: game)
                } else if loaded {
                    EmptyStateView(symbol: failed ? "wifi.exclamationmark" : "figure.boxing", title: failed ? "Couldn't load this card" : "No fights listed yet",
                                   message: failed ? "Check your connection and try again." : "The fights appear here once they are announced.", actionTitle: "Try again") { Task { await load() } }.frame(minHeight: 260)
                } else { ForEach(0..<3, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 150).padding(.horizontal, Spacing.page) } }
            }
            .padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(game.leagueDef?.name ?? "Fight card").navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: phase) {
            guard phase != .background else { return }
            while !Task.isCancelled {
                await load()
                guard bouts.contains(where: \.isLive) else { return }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func load() async {
        do { sections = try await SportsESPNClient.shared.fightCard(for: game); failed = false } catch { if !Task.isCancelled { failed = true } }
        loaded = true
    }
}

private struct SportsBoutRow: View {
    let game: SportsGame
    let weight: String

    var body: some View {
        let open = SportsSettings.shared.shows(game)
        VStack(spacing: 6) {
            HStack {
                Text(weight).foregroundStyle(Color.inkSubtle)
                Spacer()
                SportsStatusText(game: game, size: 11.5)
            }
            .font(.system(size: 12, weight: .medium))
            HStack(spacing: 10) {
                fighter(game.home, .leading, won: open && game.state == .post && game.home.winner, lost: open && game.state == .post && game.away.winner)
                Text("vs").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                fighter(game.away, .trailing, won: open && game.state == .post && game.away.winner, lost: open && game.state == .post && game.home.winner)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func fighter(_ side: SportsSide, _ edge: HorizontalAlignment, won: Bool, lost: Bool) -> some View {
        HStack(spacing: 9) {
            if edge == .leading { face(side, won) }
            VStack(alignment: edge, spacing: 1) {
                Text(side.name).font(.system(size: 14, weight: won ? .sportsBold : .medium)).foregroundStyle(lost ? Color.inkMuted : Color.ink).lineLimit(2).multilineTextAlignment(edge == .leading ? .leading : .trailing)
                if won { Text("Won").font(.system(size: 11.5, weight: .sportsBold)).foregroundStyle(Color.success) }
                else if let record = side.record { Text(record).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Color.inkSubtle) }
            }
            if edge == .trailing { face(side, won) }
        }
        .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
    }

    private func face(_ side: SportsSide, _ won: Bool) -> some View {
        SportsLogo(url: side.logoURL, name: side.name, size: 46, portrait: true).overlay(Circle().strokeBorder(won ? Color.success : Studio.on ? .clear : Color.edgeSoft, lineWidth: won ? 2 : 1))
    }
}

// MARK: - Big events

/// The games worth planning for, from the leagues already on the page. Nothing extra is fetched for it.
@MainActor
enum SportsBigEvents {
    static func list() -> [SportsHotEvent] {
        let board = SportsBoardStore.shared, favorites = SportsFavoritesStore.shared
        return SportsHotEvents.rank(SportsFightCards.collapsed(favorites.wanted(board.today + board.upcoming)), follows: favorites.involvesFollowedTeam)
    }
    /// Only what stands out; the rest is on the page behind it.
    static func leading() -> [SportsHotEvent] { Array(list().filter { $0.reason != "In the spotlight" }.prefix(8)) }
}

struct SportsBigEventsRow: View {
    @State private var board = SportsBoardStore.shared

    var body: some View {
        let events = SportsBigEvents.leading()
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 10) {
                if Studio.on { SportsSectionTitle(title: "Big events", route: .events) } else { NavigationLink(value: SportsRoute.events) {
                    HStack(spacing: 6) {
                        Text("Big events").font(.sportsHeading(21, weight: .medium)).foregroundStyle(Color.ink)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                    }
                    .padding(.horizontal, Spacing.page).frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(.isHeader) }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Studio.on ? Studio.cardGap : Spacing.rail) {
                        ForEach(events) { event in
                            NavigationLink(value: SportsFightCards.isBout(event.game) ? SportsRoute.fightCard(event.game) : .game(event.game)) { SportsBigEventCard(event: event) }.buttonStyle(.pressScale)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
        }
    }
}

private struct SportsBigEventCard: View {
    let event: SportsHotEvent

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        let game = event.game
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(event.reason).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).lineLimit(1)
                Spacer(minLength: 4)
                if game.isLive { SportsLivePill() }
            }
            Spacer(minLength: 0)
            if !game.isFieldEvent, !game.away.name.isEmpty {
                HStack(spacing: 10) { ForEach([game.home, game.away], id: \.name) { SportsLogo(url: $0.logoURL, name: $0.name, size: 32, portrait: $0.isAthlete) } }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(SportsFightCards.isBout(game) ? game.context?.name ?? game.title : game.title).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text([game.leagueDef?.name, SportsFormat.status(game)].compactMap { $0 }.joined(separator: ", ")).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1)
            }
        }
        .padding(14).frame(width: 270, height: 156, alignment: .leading)
        .studioGroup()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var classic: some View {
        let game = event.game, tint = SportsTint(game)
        VStack(alignment: .leading, spacing: 8) {
            Text(event.reason).font(.system(size: 11.5, weight: .sportsBold)).foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 0)
            if !game.isFieldEvent, !game.away.name.isEmpty {
                HStack(spacing: 8) { ForEach([game.home, game.away], id: \.name) { SportsLogo(url: $0.logoURL, name: $0.name, size: 34, portrait: $0.isAthlete) } }
            }
            Text(SportsFightCards.isBout(game) ? game.context?.name ?? game.title : game.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
            Text([game.leagueDef?.name, SportsFormat.status(game)].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
        }
        .padding(14).frame(width: 230, height: 150, alignment: .leading)
        .background {
            ZStack { Color(white: 0.09); LinearGradient(colors: [tint.home.color.opacity(0.5), tint.away.color.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }
}

/// Everything big ahead: the ranked games, and every announced night of fights.
struct SportsEventsView: View {
    @State private var board = SportsBoardStore.shared
    @State private var favorites = SportsFavoritesStore.shared
    @State private var nights: [[SportsGame]] = []
    @State private var loaded = false

    private var fightLeagues: [SportsLeague] { favorites.leagues.filter { $0.group == "combat" } }

    var body: some View {
        let events = SportsBigEvents.list().filter { $0.game.group != "combat" }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if events.isEmpty, nights.isEmpty {
                    if loaded, board.hasLoaded {
                        EmptyStateView(symbol: "star", title: "Nothing big coming up", message: "Finals, championships and fight nights in your leagues show up here.").frame(minHeight: 320)
                    } else { ForEach(0..<4, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 92).padding(.horizontal, Spacing.page) } }
                }
                if !nights.isEmpty {
                    heading("Fight nights")
                    VStack(spacing: 0) {
                        ForEach(nights, id: \.first?.uid) { night in
                            if night.count > 1 { NavigationLink(value: SportsRoute.fightCard(night[0])) { SportsFightNightRow(bouts: night, showsLeague: true) }.buttonStyle(.plain) }
                            else if let game = night.first { NavigationLink(value: SportsFightCards.isBout(game) ? SportsRoute.fightCard(game) : .game(game)) { SportsGameRow(game: game, showsLeague: true) }.buttonStyle(.plain) }
                            if night.first?.uid != nights.last?.first?.uid { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
                        }
                    }
                    .sportsCard().padding(.horizontal, Spacing.page)
                }
                if !events.isEmpty {
                    heading("Worth watching")
                    VStack(spacing: 0) {
                        ForEach(events) { event in
                            NavigationLink(value: SportsRoute.game(event.game)) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(event.reason).font(.system(size: 11.5, weight: .sportsBold)).foregroundStyle(event.game.isLive ? Color.danger : Studio.on ? Color.inkMuted : Color.accent).padding(.leading, 14).padding(.top, Studio.on ? 14 : 10).padding(.bottom, Studio.on ? -6 : 0)
                                    SportsGameRow(game: event.game, showsLeague: true)
                                }
                            }
                            .buttonStyle(.plain).contextMenu { SportsGameMenu(game: event.game) }
                            if event.id != events.last?.id { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
                        }
                    }
                    .sportsCard().padding(.horizontal, Spacing.page)
                    Text("Picked from the schedule of your leagues: stage, kind of event, your teams and how soon.").font(.system(size: 12)).foregroundStyle(Color.inkSubtle).padding(.horizontal, Spacing.page)
                }
            }
            .padding(.top, 8).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle("Big events").navigationBarTitleDisplayMode(.inline)
        .task(id: favorites.leagueKeys) {
            if !board.hasLoaded { await board.refresh() }
            let slice = await SportsESPNClient.shared.board(fightLeagues, dates: String(SportsDates.stamp(Date()).prefix(4)))
            // In December the next year's cards are already announced.
            let next = Calendar.current.component(.month, from: Date()) >= 11 ? await SportsESPNClient.shared.board(fightLeagues, dates: "\(Calendar.current.component(.year, from: Date()) + 1)").games : []
            nights = Array(SportsFightCards.grouped((slice.games + next).filter { $0.state != .post && $0.startMs > Date().addingTimeInterval(-86400).timeIntervalSince1970 * 1000 }.sorted { $0.startMs < $1.startMs }).prefix(30))
            loaded = true
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.sportsHeading(20)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page).padding(.top, 4).accessibilityAddTraits(.isHeader)
    }
}
