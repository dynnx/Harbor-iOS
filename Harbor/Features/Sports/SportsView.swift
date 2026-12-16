import SwiftUI

/// The Sports home: your teams, the day's games by league, and everything live.
struct SportsView: View {
    @State private var board = SportsBoardStore.shared
    @State private var favorites = SportsFavoritesStore.shared
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var group: String?
    @State private var otherDay: [SportsGame]?
    @State private var otherFailed = false
    @State private var home = SportsHomeStore.shared
    @State private var settings = SportsSettings.shared
    /// Stays up after the first pick until "Done", so several teams can be chosen.
    @State private var picking = SportsFavoritesStore.shared.teams.isEmpty && SportsEsportsStore.shared.teams.isEmpty
    @State private var esports = SportsEsportsStore.shared
    @State private var opensEsports = false

    private static let live = "live"

    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var games: [SportsGame] { favorites.wanted(isToday ? board.today : otherDay ?? []) }
    private var loading: Bool { isToday ? !board.hasLoaded : otherDay == nil && !otherFailed }

    private var shown: [SportsGame] {
        switch group {
        case nil: games
        case Self.live: games.filter(\.isLive)
        default: games.filter { $0.group == group }
        }
    }

    var body: some View {
        // With only esports picked, this page is the esports hub.
        if !favorites.needsSetup, favorites.leagues.isEmpty, favorites.watchedCalendars.isEmpty, !board.esportsTitles.isEmpty { SportsEsportsHubView(isHome: true) }
        else if favorites.needsSetup {
            SportsSetupView { withAnimation { picking = true } }.navigationTitle("Sports").navigationBarTitleDisplayMode(.inline)
        } else { page }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                personal
                if favorites.shows(.scores) {
                Text("Scores").font(.display(21, weight: .medium)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page).padding(.top, 8).accessibilityAddTraits(.isHeader)
                SportsDayStrip(day: $day)
                chips
                content
                }
                if favorites.shows(.news), !settings.hidesScores, !home.articles.isEmpty {
                    SportsBlock(title: favorites.teams.isEmpty ? "News" : "News for you") { SportsNewsList(articles: Array(home.articles.prefix(12))) }.padding(.top, 8)
                }
            }
            .padding(.top, 6).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle("Sports")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: SportsRoute.schedule) { Label("Schedule", systemImage: "calendar") }
                NavigationLink(value: SportsRoute.search) { Label("Search teams and players", systemImage: "magnifyingglass") }
                NavigationLink(value: SportsRoute.manage) { Label("Leagues, teams and options", systemImage: "slider.horizontal.3") }
            }
        }
        .refreshable { await board.refresh(force: true); await home.refresh(force: true); if !isToday { await loadDay(force: true) } }
        .task(id: "\(board.hasLoaded)|\(favorites.teams.count)|\(favorites.leagueKeys.count)|\(favorites.showsOnlyMine)") {
            guard board.hasLoaded else { return }
            while !Task.isCancelled {
                await home.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task(id: "\(board.hasLoaded)|\(LiveTVStore.shared.playlists.count)|\(board.live.map(\.uid).sorted().joined())") {
            guard board.hasLoaded else { return }
            await home.refreshChannels()
        }
        .task(id: favorites.leagueKeys) { await board.autoRefresh() }
        .task { await board.autoRefreshEsports() }
        .task(id: esports.teams.map(\.title)) {
            for title in Set(esports.teams.map(\.title)) { await esports.loadRanking(title); await esports.loadSeason(title) }
            if esports.teams.isEmpty { for title in board.esportsTitles { await esports.loadRanking(title) } }
            await SportsReminders.shared.sync(board.all)
        }
        .navigationDestination(isPresented: $opensEsports) { SportsEsportsHubView() }
        .task(id: day) { await loadDay() }
        .task(id: board.updatedAt) { await SportsReminders.shared.sync(board.all) }
    }

    private func loadDay(force: Bool = false) async {
        guard !isToday else { return }
        otherDay = nil; otherFailed = false
        let leagues = favorites.leagues
        let slice = await SportsESPNClient.shared.board(leagues, dates: SportsDates.stamp(day), force: force)
        guard !Task.isCancelled else { return }
        if !leagues.isEmpty, slice.failedLeagues.count == leagues.count { otherFailed = true; return }
        otherDay = slice.games.filter { game in
            guard game.group == "tennis" || game.group == "combat", let start = game.start else { return true }
            return Calendar.current.isDate(start, inSameDayAs: day)
        }
    }

    // MARK: Parts

    /// Your teams and what you can watch, before the day's scores.
    @ViewBuilder
    private var personal: some View {
        Text(SportsBriefing.line(today: favorites.wanted(board.today), upcoming: board.upcoming, teams: favorites.teams, spoils: !settings.hidesScores))
            .font(.system(size: 15)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, Spacing.page)
        if let lead = SportsTaste.current.lead(today: board.today, upcoming: board.upcoming, yesterday: board.yesterday, onlyMine: favorites.showsOnlyMine) {
            NavigationLink(value: SportsRoute.game(lead.game)) { SportsHeroCard(game: lead.game, reason: lead.reason) }.buttonStyle(.pressScale)
        }
        if picking || (favorites.teams.isEmpty && esports.teams.isEmpty) { SportsTeamStarter { withAnimation { picking = false } } } else { SportsTeamsRail() }
        if picking || (favorites.teams.isEmpty && esports.teams.isEmpty), !board.esportsTitles.isEmpty { SportsEsportsTeamsRail(title: nil, isPicking: true) }
        let watchable = home.watchable.filter { !favorites.showsOnlyMine || favorites.involvesFollowedTeam($0.game) }
        if favorites.shows(.watch), !watchable.isEmpty { SportsWatchRail(items: watchable) }
        if favorites.shows(.events) { SportsBigEventsRow() }
        if SportsSpecials.showsChristmasGames(), favorites.groups.contains("basketball") || favorites.groups.contains("football") { SportsChristmasGamesSection() }
        if SportsSpecials.showsPlayoffs(), favorites.groups.contains("football") { SportsPlayoffsCard() }
        if favorites.shows(.esports) { SportsEsportsHomeSection() }
        ForEach(favorites.watchedCalendars) { SportsSkatingCard(sport: $0) }
        if let offer = SportsCalendarSport.allCases.first(where: favorites.shouldOffer) { SportsSkatingOffer(sport: offer) }
        if favorites.shows(.highlights) { SportsClipRail(title: favorites.teams.isEmpty ? "Highlights" : "Highlights for you", clips: home.clips) }
        if favorites.shows(.watch), home.hasChannels == false, !ParentalStore.shared.hidesLiveTV { SportsChannelsPrompt() }
    }

    private var chips: some View {
        let used = Set(favorites.leagues.map(\.group))
        let count = games.filter(\.isLive).count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(title: "All", isSelected: group == nil) { group = nil }
                if count > 0 { Chip(title: "Live \(count)", systemImage: "dot.radiowaves.left.and.right", isSelected: group == Self.live) { group = Self.live } }
                if !board.esportsTitles.isEmpty {
                    Chip(title: "Esports", systemImage: "gamecontroller.fill", isSelected: false) { opensEsports = true }
                }
                ForEach(favorites.watchedCalendars) { sport in
                    NavigationLink(value: sport.route) {
                        HStack(spacing: 6) {
                            Image(systemName: sport.symbol).font(.system(size: 13, weight: .semibold))
                            Text(sport.title).font(.system(size: 14.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.ink).padding(.horizontal, 15).frame(height: 36)
                        .background(Color.elevated, in: Capsule()).overlay(Capsule().strokeBorder(Color.edgeSoft, lineWidth: 1))
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.pressScale)
                }
                ForEach(SportsLeagueCatalog.groups.filter { used.contains($0.key) }) { g in
                    Chip(title: g.name, systemImage: g.symbol, isSelected: group == g.key) { group = g.key }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            ForEach(0..<4, id: \.self) { _ in Skeleton().frame(height: 92).padding(.horizontal, Spacing.page) }
        } else if shown.isEmpty {
            let failed = isToday ? board.failure != nil : otherFailed
            EmptyStateView(symbol: failed ? "wifi.exclamationmark" : "sportscourt",
                           title: failed ? "No answer from the scores service" : "No games",
                           message: failed ? "Check your connection and pull down to try again."
                               : favorites.leagues.isEmpty ? "Choose some leagues to follow." : favorites.showsOnlyMine ? "None of your teams play on this day." : "Nothing in your leagues on this day. Try another day, or follow more leagues.")
                .frame(minHeight: 300)
        } else {
            ForEach(sections, id: \.league.key) { section in
                NavigationLink(value: SportsRoute.league(section.league.key)) {
                    HStack(spacing: 8) {
                        SportsLogo(url: section.league.logoURL, name: section.league.name, size: 22)
                        Text(section.league.name).font(.display(18)).foregroundStyle(Color.ink)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                        Spacer()
                    }
                    .padding(.horizontal, Spacing.page).frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 4).padding(.bottom, -8)
                let limit = group == nil && section.games.count > 6 ? 5 : section.games.count
                SportsGameList(games: Array(SportsTaste.current.sorted(section.games).prefix(limit)))
                if section.games.count > limit {
                    Button("\(section.games.count - limit) more in \(section.league.name)") { group = section.league.group }
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accent).padding(.horizontal, Spacing.page).padding(.top, -6)
                }
            }
        }
    }

    private var sections: [(league: SportsLeague, games: [SportsGame])] {
        let byLeague = Dictionary(grouping: shown, by: \.league)
        return favorites.leagues.compactMap { league in byLeague[league.tag].map { (league, $0) } }
            .enumerated().sorted { a, b in
                let x = a.element.1.contains(where: \.isLive), y = b.element.1.contains(where: \.isLive)
                return x == y ? a.offset < b.offset : x
            }.map(\.element)
    }
}

struct SportsTeamBubble: View {
    let team: SportsTeam
    var live = false

    var body: some View {
        VStack(spacing: 6) {
            SportsLogo(url: team.logoURL, name: team.name, size: 38)
                .frame(width: 60, height: 60)
                .background(Color.surface, in: Circle())
                .overlay(Circle().strokeBorder(live ? Color.danger : Color.edgeSoft, lineWidth: live ? 2 : 1))
                .overlay(alignment: .bottom) {
                    if live {
                        Text("LIVE").font(.system(size: 8.5, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2).background(Color.danger, in: Capsule()).offset(y: 5)
                    }
                }
            Text(team.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).frame(width: 70)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(team.name + (live ? ", playing now" : ""))
    }
}

/// A week either side of today.
struct SportsDayStrip: View {
    @Binding var day: Date
    private let days: [Date] = {
        let today = Calendar.current.startOfDay(for: Date())
        return (-14...14).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(days, id: \.self) { date in
                        let on = Calendar.current.isDate(date, inSameDayAs: day)
                        let today = Calendar.current.isDateInToday(date)
                        Button { Haptics.select(); day = date } label: {
                            VStack(spacing: 3) {
                                Text(today ? "Today" : date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11.5, weight: .medium))
                                Text(date.formatted(.dateTime.day())).font(.system(size: 17, weight: .bold)).monospacedDigit()
                            }
                            .foregroundStyle(on ? Color.onAccent : today ? Color.accent : Color.inkMuted)
                            .frame(width: 50, height: 52)
                            .background(on ? AnyShapeStyle(Color.accent) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .id(date)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .onAppear { proxy.scrollTo(day, anchor: .center) }
        }
    }
}

/// The day's biggest game, in the teams' own colours.
struct SportsHeroCard: View {
    let game: SportsGame
    /// Why this game leads: "Your team is on".
    var reason: String? = nil

    var body: some View {
        let tint = SportsTint(game)
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Text([game.leagueDef?.name, game.isLive && reason == "Live now" ? nil : reason].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                Spacer()
                Text(game.isLive ? "LIVE · \(SportsFormat.status(game))" : SportsFormat.status(game))
                    .font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(game.isLive ? Color.danger : .black.opacity(0.35), in: Capsule())
            }
            if game.isFieldEvent || game.away.name.isEmpty {
                Text(game.title).font(.display(24)).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 8) {
                    side(game.home)
                    Text(score).font(.system(size: game.state == .pre ? 20 : 34, weight: .heavy)).monospacedDigit().foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.5).frame(minWidth: 96)
                    side(game.away)
                }
            }
            if let line = game.moment.flatMap({ SportsSettings.shared.shows(game) ? $0 : nil }) ?? SportsFormat.broadcasts(game) {
                Text(line).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }
        }
        .padding(16)
        .background {
            ZStack {
                Color(white: 0.09)
                LinearGradient(colors: [tint.home.color.opacity(0.55), .clear, tint.away.color.opacity(0.55)], startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .padding(.horizontal, Spacing.page)
        .accessibilityElement(children: .combine)
    }

    private var score: String {
        if game.state == .pre { return "vs" }
        return SportsSettings.shared.shows(game) ? "\(game.home.score) – \(game.away.score)" : "• – •"
    }

    private func side(_ side: SportsSide) -> some View {
        VStack(spacing: 8) {
            SportsLogo(url: side.logoURL, name: side.name, size: 58, portrait: side.isAthlete)
            Text(side.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

/// "Your teams" on Harbor's Home: the next or current game of each followed team.
struct SportsHomeRail: View {
    @State private var board = SportsBoardStore.shared
    @State private var favorites = SportsFavoritesStore.shared

    private var games: [SportsGame] {
        var seen = Set<String>()
        let order = board.today.filter { $0.state != .post } + board.today.filter { $0.state == .post } + board.upcoming + board.yesterday
        return order.filter { game in
            guard let team = favorites.followedTeam(in: game) else { return false }
            return seen.insert(team.uid).inserted
        }
        .sorted { ($0.state.sortRank, $0.startMs) < ($1.state.sortRank, $1.startMs) }
    }

    var body: some View {
        if !favorites.teams.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Your teams", destination: SportsRoute.hub)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.rail) {
                        ForEach(games, id: \.uid) { game in
                            NavigationLink(value: SportsRoute.game(game)) {
                                SportsGameRow(game: game, showsLeague: true).frame(width: 300).harborCard()
                            }
                            .buttonStyle(.pressScale)
                        }
                        if games.isEmpty {
                            Text(board.hasLoaded ? "No games in the next two weeks." : "Loading scores…")
                                .font(.system(size: 14)).foregroundStyle(Color.inkMuted).frame(height: 60)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
            .task(id: favorites.leagueKeys) { await board.autoRefresh() }
        }
    }
}
