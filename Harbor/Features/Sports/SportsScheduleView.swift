import SwiftUI

/// Every game of a day in the followed leagues, with filters by sport, league and state, and a search.
struct SportsScheduleView: View {
    enum Show: String, CaseIterable, Identifiable { case all = "All", live = "Live", upcoming = "Upcoming", final = "Final"; var id: String { rawValue } }

    @State private var board = SportsBoardStore.shared
    @State private var favorites = SportsFavoritesStore.shared
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var games: [SportsGame]?
    @State private var failed = false
    @State private var sport: String?
    @State private var league: String?
    @State private var show = Show.all
    @State private var query = ""
    @State private var closed: Set<String> = []

    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var all: [SportsGame]? { (isToday && board.hasLoaded ? board.today : games).map(favorites.wanted) }

    /// Every word of the search must appear in the names, the event or the league.
    static func matches(_ game: SportsGame, _ query: String) -> Bool {
        let text = [game.home.name, game.home.abbr, game.away.name, game.away.abbr, game.context?.name ?? "", game.leagueDef?.name ?? "", game.league].joined(separator: " ")
        return query.split(separator: " ").allSatisfy { text.localizedStandardContains($0) }
    }

    private func passes(_ game: SportsGame, _ show: Show) -> Bool {
        switch show { case .all: true; case .live: game.isLive; case .upcoming: game.state == .pre; case .final: game.state == .post }
    }
    /// A night of fights counts once.
    private func count(_ games: [SportsGame]) -> Int { SportsFightCards.grouped(games).count }

    var body: some View {
        let all = all ?? []
        let found = query.isEmpty ? all : all.filter { Self.matches($0, query) }
        let inSport = found.filter { (sport == nil || $0.group == sport) && (league == nil || $0.league == league) }
        let shown = inSport.filter { passes($0, show) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if Studio.on { StudioPageHeader(title: "Schedule", count: count(shown)) }
                SportsDayStrip(day: $day)
                filters(found)
                showPicker(Show.allCases.map { s in
                    let n = count(inSport.filter { passes($0, s) })
                    return (s, n > 0 ? "\(s.rawValue) \(n)" : s.rawValue)
                })
                if self.all == nil, !failed {
                    ForEach(0..<4, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 92).padding(.horizontal, Spacing.page) }
                } else if shown.isEmpty {
                    EmptyStateView(symbol: failed ? "wifi.exclamationmark" : "calendar", title: failed ? "No answer from the scores service" : "No games", message: emptyText, actionTitle: failed ? "Try again" : nil,
                                   action: failed ? { Task { await load() } } : nil).frame(minHeight: 280)
                } else {
                    ForEach(sections(shown), id: \.league.key) { section in
                        let isClosed = closed.contains(section.league.key) && query.isEmpty
                        Button { withAnimation(Studio.on ? .studioBase : .harbor()) { if isClosed { closed.remove(section.league.key) } else { closed.insert(section.league.key) } } } label: {
                            HStack(spacing: 8) {
                                SportsLogo(url: section.league.logoURL, name: section.league.name, size: Studio.on ? 20 : 22)
                                Text(section.league.name).font(Studio.on ? .studio(16, .semibold) : .display(18)).foregroundStyle(Color.ink).lineLimit(1)
                                let live = section.games.filter(\.isLive).count
                                if live > 0, Studio.on { SportsLivePill(text: "\(live) live") } else if live > 0 { Text("\(live) live").font(.system(size: 12, weight: .sportsBold)).foregroundStyle(Color.danger) }
                                Spacer()
                                Text("\(count(section.games))").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Color.inkSubtle)
                                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.inkSubtle).rotationEffect(.degrees(isClosed ? -90 : 0))
                            }
                            .padding(.horizontal, Spacing.page).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(isClosed ? "Opens this league" : "Closes this league")
                        if !isClosed { SportsGameList(games: section.games).padding(.top, -6) }
                    }
                }
            }
            .padding(.top, 6).padding(.bottom, 40)
        }
        .harborBackground()
        .sportsBarTitle("Schedule").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find a game")
        .autocorrectionDisabled()
        .refreshable { await load(force: true) }
        .task(id: "\(SportsDates.stamp(day))|\(favorites.leagueKeys.count)") { await load() }
    }

    private var emptyText: String {
        if failed { return "Check your connection and pull down to try again." }
        if favorites.leagues.isEmpty { return "Choose some leagues to follow." }
        if !query.isEmpty { return "Nothing on this day matches your search." }
        if show != .all || sport != nil { return "Nothing here with these filters. Try another day or show all." }
        return favorites.showsOnlyMine ? "None of your teams play on this day." : "Nothing in your leagues on this day."
    }

    /// Names with counts are too long for four equal parts on a phone, so in Studio each takes the width it needs.
    @ViewBuilder
    private func showPicker(_ options: [(Show, String)]) -> some View {
        if Studio.on {
            ScrollView(.horizontal, showsIndicators: false) {
                StudioSegments(options: options, selection: $show).fixedSize().padding(.horizontal, Spacing.page)
            }
            .accessibilityLabel("Show")
        } else {
            HarborSegments("Show", selection: $show, options: options).padding(.horizontal, Spacing.page)
        }
    }

    @ViewBuilder
    private func filters(_ found: [SportsGame]) -> some View {
        let bySport = Dictionary(grouping: found, by: \.group)
        let sports = SportsLeagueCatalog.groups.filter { bySport[$0.key] != nil || $0.key == sport }
        if sports.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip(title: "All sports", isSelected: sport == nil) { sport = nil; league = nil }
                    ForEach(sports) { s in Chip(title: "\(s.name) \(count(bySport[s.key] ?? []))", systemImage: Studio.on ? nil : s.symbol, isSelected: sport == s.key) { sport = sport == s.key ? nil : s.key; league = nil } }
                }
                .padding(.horizontal, Spacing.page)
            }
        }
        let leagues = sport == nil ? [] : favorites.leagues.filter { l in l.group == sport && found.contains { $0.league == l.tag } }
        if leagues.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(leagues) { l in Chip(title: l.name, isSelected: league == l.tag) { league = league == l.tag ? nil : l.tag } } }.padding(.horizontal, Spacing.page)
            }
        }
    }

    private func sections(_ games: [SportsGame]) -> [(league: SportsLeague, games: [SportsGame])] {
        let byLeague = Dictionary(grouping: games, by: \.league)
        return favorites.leagues.compactMap { l in byLeague[l.tag].map { (l, $0) } }.enumerated().sorted { a, b in
            let x = a.element.1.contains(where: \.isLive), y = b.element.1.contains(where: \.isLive)
            return x == y ? a.offset < b.offset : x
        }.map(\.element)
    }

    private func load(force: Bool = false) async {
        failed = false
        if isToday { await board.refresh(force: force); failed = board.failure != nil && board.today.isEmpty; return }
        games = nil
        let leagues = favorites.leagues
        let slice = await SportsESPNClient.shared.board(leagues, dates: SportsDates.stamp(day), force: force)
        guard !Task.isCancelled else { return }
        if !leagues.isEmpty, slice.failedLeagues.count == leagues.count { failed = true; return }
        games = slice.games.filter { game in
            guard game.group == "tennis" || game.group == "combat", let start = game.start else { return true }
            return Calendar.current.isDate(start, inSameDayAs: day)
        }
    }
}

/// Games and leagues that match a search, above the teams and players.
struct SportsSearchExtras: View {
    let games: [SportsGame]
    let leagues: [SportsLeague]
    @State private var favorites = SportsFavoritesStore.shared

    var body: some View {
        if !games.isEmpty {
            heading("Games")
            SportsGameList(games: games, showsLeague: true)
        }
        if !leagues.isEmpty {
            heading("Leagues")
            VStack(spacing: 0) {
                ForEach(leagues) { league in
                    let on = favorites.follows(league: league.key)
                    HStack(spacing: 12) {
                        NavigationLink(value: SportsRoute.league(league.key)) {
                            HStack(spacing: 12) {
                                SportsLogo(url: league.logoURL, name: league.name, size: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(league.name).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                    Text([league.sport?.name, league.isScheduleOnly ? "schedule only" : nil].compactMap { $0 }.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button { favorites.toggle(league: league.key); Haptics.success() } label: {
                            Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? Color.accent : Color.inkSubtle).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(on ? "Unfollow \(league.name)" : "Follow \(league.name)")
                    }
                    .padding(.leading, 14).frame(minHeight: Studio.on ? 56 : 50)
                    if Studio.on, league.id != leagues.last?.id { SportsLine().padding(.horizontal, 14) }
                }
            }
            .sportsCard().padding(.horizontal, Spacing.page)
        }
    }

    private func heading(_ text: String) -> some View { Text(text).font(Studio.on ? .studio(Studio.sectionSize, .semibold) : .display(20)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page).accessibilityAddTraits(.isHeader) }
}
