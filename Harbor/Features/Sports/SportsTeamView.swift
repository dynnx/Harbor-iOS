import SwiftUI

/// A team: next game, form, results and fixtures, squad, injuries, news, ground.
struct SportsTeamView: View {
    let team: SportsTeam
    enum Tab: String, CaseIterable, Identifiable { case overview = "Overview", games = "Games", squad = "Squad", stats = "Stats", injuries = "Injuries", table = "Table", about = "About", news = "News"; var id: String { rawValue }
        static var start: Tab { SportsDebugTab.name.flatMap(Tab.init) ?? .overview }
    }

    @State private var profile: SportsTeamProfile?
    @State private var games: [SportsGame] = []
    @State private var table: SportsStandingsTable?
    @State private var failure: String?
    @State private var loaded = false
    @State private var tab = Tab.start
    @State private var squadSearch = ""
    @State private var favorites = SportsFavoritesStore.shared

    private var league: SportsLeague? { SportsLeagueCatalog.league(key: team.leagueKey) }
    /// Schedules leave out team colours; this team's own come from its profile.
    private func coloured(_ game: SportsGame) -> SportsGame {
        guard let profile else { return game }
        var g = game
        if g.home.id == team.id, (g.home.color ?? "").isEmpty { g.home.color = profile.color; g.home.altColor = profile.altColor }
        if g.away.id == team.id, (g.away.color ?? "").isEmpty { g.away.color = profile.color; g.away.altColor = profile.altColor }
        return g
    }

    private var hidesResults: Bool { SportsSettings.shared.hidesScores && !SportsSettings.shared.revealed.contains("team:\(team.uid)") }
    private var past: [SportsGame] { games.filter { $0.state == .post }.sorted { $0.startMs > $1.startMs } }
    private var next: [SportsGame] { games.filter { $0.state != .post }.sorted { $0.startMs < $1.startMs } }

    private var tabs: [Tab] {
        Tab.allCases.filter { t in
            switch t {
            case .overview: true
            case .games: !games.isEmpty
            case .squad: profile?.squad.isEmpty == false
            case .stats: league.map { !$0.isScheduleOnly && ["football", "basketball", "baseball", "hockey"].contains($0.group) } ?? false
            case .injuries: profile?.injuries.isEmpty == false
            case .about: league != nil
            case .table: table != nil
            case .news: profile?.news.isEmpty == false
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Studio.on ? 24 : 16) {
                if Studio.on { studioHeader } else { header }
                if loaded {
                    if tabs.count > 1 {
                        if Studio.on { StudioTabs(options: tabs.map { ($0, $0.rawValue) }, selection: $tab) } else { ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) { ForEach(tabs) { t in Chip(title: t.rawValue, isSelected: tab == t) { tab = t } } }.padding(.horizontal, Spacing.page)
                        } }
                    }
                    switch tab {
                    case .overview: overview
                    case .games: gameLists
                    case .squad: squad
                    case .stats: SportsTeamStatsTab(team: profile?.team ?? team)
                    case .injuries: SportsBlock(title: "Injuries") { SportsInjuryRows(rows: profile?.injuries ?? []) }
                    case .about: SportsTeamAboutTab(team: profile?.team ?? team)
                    case .table: if let table { SportsTableView(table: table, marked: [team.id], onlyMarked: true) }
                    case .news: if let news = profile?.news { SportsBlock(title: "News") { SportsNewsList(articles: news) } }
                    }
                } else {
                    ForEach(0..<3, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 120).padding(.horizontal, Spacing.page) }
                }
            }
            .padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(team.name).navigationBarTitleDisplayMode(.inline)
        .task { if !loaded { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        guard let league else { failure = "Harbor doesn't cover this league."; loaded = true; return }
        let client = SportsESPNClient.shared
        async let schedule = try? client.schedule(teamID: team.id, league: league)
        async let standings = try? client.standings(leagueTag: league.tag)
        do { profile = try await client.profile(team: team, league: league); failure = nil } catch { failure = error.localizedDescription }
        games = await schedule ?? games
        if let found = await standings ?? nil, found.row(teamID: team.id) != nil { table = found }
        loaded = true
    }

    private var studioHeader: some View {
        let following = favorites.follows(teamID: team.id, leagueKey: team.leagueKey)
        let line = [hidesResults ? nil : profile?.standing, league?.name].compactMap { $0?.isEmpty == false ? $0 : nil }.first ?? ""
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                SportsLogo(url: team.logoURL, name: team.name, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(team.name).font(.studio(Studio.titleSize, .semibold)).foregroundStyle(Color.ink).lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                    if !line.isEmpty { Text(line).font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted) }
                }
                Spacer(minLength: 0)
            }
            if let records = profile?.records.filter({ $0.value != "0-0" && $0.value != "0-0-0" }), !records.isEmpty, !hidesResults {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(records) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.value).font(.studio(17, .semibold)).monospacedDigit().foregroundStyle(Color.ink)
                            Text(r.label).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Button { favorites.toggle(team: team); Haptics.success() } label: { Label(following ? "Following" : "Follow", systemImage: following ? "star.fill" : "star") }
                .buttonStyle(.studio(following ? .secondary : .primary))
        }
        .padding(.top, 12).padding(.horizontal, Spacing.page)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        let color = [profile?.color, profile?.altColor].compactMap { $0.flatMap(SportsRGB.init(hex:)) }.first { $0.luminance > 0.02 }?.readable.color ?? Color.accent
        let following = favorites.follows(teamID: team.id, leagueKey: team.leagueKey)
        return VStack(spacing: 10) {
            SportsLogo(url: team.logoURL, name: team.name, size: 92)
            Text(team.name).font(.display(27)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
            Text([hidesResults ? nil : profile?.standing, league?.name].compactMap { $0?.isEmpty == false ? $0 : nil }.first ?? "").font(.system(size: 14)).foregroundStyle(Color.inkMuted)
            if let records = profile?.records.filter({ $0.value != "0-0" && $0.value != "0-0-0" }), !records.isEmpty, !hidesResults {
                HStack(spacing: 22) {
                    ForEach(records) { r in
                        VStack(spacing: 2) {
                            Text(r.value).font(.system(size: 17, weight: .sportsBold)).monospacedDigit().foregroundStyle(Color.ink)
                            Text(r.label).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
                        }
                    }
                }
                .padding(.top, 4)
            }
            Button { favorites.toggle(team: team); Haptics.success() } label: { Label(following ? "Following" : "Follow", systemImage: following ? "star.fill" : "star") }
                .buttonStyle(PrimaryPillStyle(tint: following ? .elevated : .ink, foreground: following ? .ink : .canvasBase)).padding(.top, 6)
        }
        .padding(.top, 18).padding(.horizontal, Spacing.page)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            LinearGradient(colors: [color.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom).padding(.top, -200).allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var overview: some View {
        if let failure, games.isEmpty {
            EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load this team", message: failure, actionTitle: "Try again") { Task { await load() } }.frame(minHeight: 260)
        }
        if let game = next.first {
            NavigationLink(value: SportsRoute.game(game)) { SportsHeroCard(game: coloured(game)) }.buttonStyle(.pressScale)
        }
        let form = SportsExtrasParser.form(past, teamID: team.id)
        if !form.isEmpty {
            SportsResultsGate(key: "team:\(team.uid)", title: "Form") { SportsBlock(title: "Form", note: "Last five \(league.map { "in \($0.name)" } ?? "here"), newest on the right.") { SportsFormStrip(games: form, size: 34) } }
        }
        if !past.isEmpty { heading("Latest results"); SportsGameList(games: Array(past.prefix(3)), showsLeague: false) }
        if next.count > 1 { heading("Coming up"); SportsGameList(games: Array(next.dropFirst().prefix(4)), showsLeague: false) }
        if let p = profile, !p.venue.isEmpty || !p.coach.isEmpty {
            SportsBlock(title: "Club", padded: true) {
                if !p.venueImage.isEmpty {
                    RemoteImage(url: URL(string: p.venueImage), maxPoints: 380) { Color.elevated }
                        .frame(height: 170).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                ForEach([("Home ground", [p.venue, p.venueCity].filter { !$0.isEmpty }.joined(separator: ", ")), ("Coach", p.coach)].filter { !$0.1.isEmpty }, id: \.0) { row in
                    HStack { Text(row.0).foregroundStyle(Color.inkMuted); Spacer(); Text(row.1).foregroundStyle(Color.ink).multilineTextAlignment(.trailing) }.font(.system(size: 14))
                }
            }
        }
    }

    @ViewBuilder
    private func heading(_ text: String) -> some View {
        if Studio.on { SportsSectionTitle(title: text).padding(.bottom, -12) } else { Text(text).font(.display(19)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Spacing.page).padding(.bottom, -6) }
    }

    @ViewBuilder
    private var gameLists: some View {
        if !next.isEmpty { heading("Coming up"); SportsGameList(games: next) }
        if !past.isEmpty { heading("Results"); SportsGameList(games: past) }
    }

    @ViewBuilder
    private var squad: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.inkSubtle)
            TextField("Find a player", text: $squadSearch).autocorrectionDisabled().foregroundStyle(Color.ink)
            if !squadSearch.isEmpty { Button { squadSearch = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkSubtle).frame(width: 44, height: 44) }.accessibilityLabel("Clear") }
        }
        .font(.system(size: 15)).padding(.leading, 14).frame(minHeight: 44).sportsCard().padding(.horizontal, Spacing.page)
        let found = (profile?.squad ?? []).compactMap { group -> SportsSquadGroup? in
            guard !squadSearch.isEmpty else { return group }
            let players = group.players.filter { $0.name.localizedStandardContains(squadSearch) || $0.jersey == squadSearch || $0.positionName.localizedStandardContains(squadSearch) }
            return players.isEmpty ? nil : SportsSquadGroup(name: group.name, players: players)
        }
        if found.isEmpty { Text("Nobody in the squad matches that.").font(.system(size: 14)).foregroundStyle(Color.inkMuted).padding(.top, 20) }
        ForEach(found) { group in
            SportsBlock(title: group.name) {
                ForEach(group.players) { p in
                    NavigationLink(value: SportsRoute.player(id: p.id, name: p.name, leagueKey: team.leagueKey)) {
                        HStack(spacing: 10) {
                            SportsLogo(url: URL(string: p.image.isEmpty ? p.flag : p.image), name: p.name, size: 36, portrait: true)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(p.name).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                    if !p.injury.isEmpty { Text(p.injury).font(.system(size: 11, weight: .sportsBold)).foregroundStyle(Color.danger) }
                                }
                                let line = p.stats.isEmpty ? [p.position, p.age.map { "Age \($0)" } ?? "", p.height].filter { !$0.isEmpty }.joined(separator: " · ")
                                    : p.stats.map { "\($0.label) \($0.value)" }.joined(separator: " · ")
                                Text(line).font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle)
                            }
                            Spacer()
                            Text(p.jersey).font(.system(size: 17, weight: .sportsBold)).monospacedDigit().foregroundStyle(Color.inkMuted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct SportsPlayerView: View {
    let id: String
    let name: String
    let leagueKey: String
    @State private var player: SportsPlayerProfile?
    @State private var loaded = false

    private var league: SportsLeague? { SportsLeagueCatalog.league(key: leagueKey) }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Studio.on ? 24 : 16) {
                if let p = player { page(p) }
                else if loaded {
                    EmptyStateView(symbol: "person.crop.circle.badge.questionmark", title: name, message: "There is no page for this player yet.", actionTitle: "Try again") { Task { await load() } }.frame(minHeight: 380)
                } else { ForEach(0..<3, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 140).padding(.horizontal, Spacing.page) } }
            }
            .padding(.top, 12).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .task { if player == nil { await load() } }
    }

    private func load() async {
        if let league, !id.isEmpty { player = (try? await SportsESPNClient.shared.player(id: id, league: league)) ?? nil }
        loaded = true
    }

    @ViewBuilder
    private func page(_ p: SportsPlayerProfile) -> some View {
        VStack(spacing: 8) {
            SportsLogo(url: URL(string: p.image.isEmpty ? p.flag : p.image), name: p.name, size: 120, portrait: true)
                .background(Studio.on ? Color.surface : (SportsRGB(hex: p.color)?.readable.color ?? Color.raised).opacity(0.5), in: Circle())
            Text(p.name).font(.display(27)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
            let line = [p.jersey.isEmpty ? "" : "#\(p.jersey)", p.position].filter { !$0.isEmpty }.joined(separator: " · ")
            Text(line).font(.system(size: 14)).foregroundStyle(Color.inkMuted)
            if !p.teamName.isEmpty, let league {
                NavigationLink(value: SportsRoute.team(SportsTeam(id: p.teamID, leagueKey: leagueKey, group: league.group, name: p.teamName, abbr: "", logo: p.teamLogo))) {
                    HStack(spacing: 8) { SportsLogo(url: URL(string: p.teamLogo), name: p.teamName, size: 22); Text(p.teamName).font(.system(size: 14, weight: .semibold)); Image(systemName: "chevron.right").font(.system(size: 10, weight: .sportsBold)) }
                        .foregroundStyle(Color.ink).padding(.horizontal, 14).frame(minHeight: Studio.on ? 44 : 40).background(Studio.on ? Color.elevated : Color.surface, in: Capsule())
                }
                .buttonStyle(.pressScale)
            }
        }
        .padding(.horizontal, Spacing.page)
        if !p.headline.isEmpty {
            SportsBlock(title: p.headlineTitle.isEmpty ? "This season" : p.headlineTitle) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), alignment: .top)], spacing: 14) {
                    ForEach(p.headline) { s in
                        VStack(spacing: 2) {
                            Text(s.value).font(.system(size: 22, weight: .sportsBold)).monospacedDigit().foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.6)
                            Text(s.label).font(.system(size: 12)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
                            if !s.rank.isEmpty { Text("\(s.rank) in league").font(.system(size: Studio.on ? Studio.microSize : 11, weight: Studio.on ? .regular : .semibold)).foregroundStyle(Studio.on ? Color.inkSubtle : Color.accent) }
                        }
                    }
                }
            }
        }
        if !p.games.isEmpty {
            SportsBlock(title: "Recent games", padded: false) {
                SportsNumbersTable(labels: ["", ""] + p.gameLabels, rows: p.games.map { g in
                    .init(id: g.id, name: "\(g.date.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "") \(g.atHome ? "vs" : "at") \(g.opponent)", values: [g.result, g.score] + g.values)
                })
            }
        }
        if !p.splits.isEmpty {
            SportsBlock(title: "Season by season", padded: false) {
                SportsNumbersTable(labels: p.statLabels, rows: p.splits.map { .init(id: $0.id, name: $0.name, values: $0.values) }, nameWidth: 170)
            }
        }
        if !p.facts.isEmpty {
            SportsBlock(title: "About") {
                ForEach(p.facts) { f in
                    HStack { Text(f.label).foregroundStyle(Color.inkMuted); Spacer(); Text(f.value).foregroundStyle(Color.ink).multilineTextAlignment(.trailing) }.font(.system(size: 14))
                }
            }
        }
        if !p.news.isEmpty { SportsBlock(title: "News") { SportsNewsList(articles: Array(p.news.prefix(8))) } }
    }
}

/// A league: its table, coming games and news.
struct SportsLeagueView: View {
    let leagueKey: String
    enum Tab: String, CaseIterable, Identifiable { case games = "Games", season = "Season", table = "Table", teams = "Teams", news = "News"; var id: String { rawValue } }
    @State private var tab = Tab.games
    @State private var games: [SportsGame]?
    @State private var table: SportsStandingsTable?
    @State private var season: SportsRacingSeason?
    @State private var teams: [SportsTeam] = []
    @State private var news: [SportsArticle] = []
    @State private var favorites = SportsFavoritesStore.shared

    private var league: SportsLeague? { SportsLeagueCatalog.league(key: leagueKey) }
    private var tabs: [Tab] {
        Tab.allCases.filter { $0 == .games || ($0 == .season && season?.races.isEmpty == false) || ($0 == .table && table != nil) || ($0 == .teams && !teams.isEmpty) || ($0 == .news && !news.isEmpty) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Studio.on ? 22 : 16) {
                if Studio.on {
                    StudioPageHeader(title: league?.name ?? "League")
                    StudioTabs(options: tabs.map { ($0, $0.rawValue) }, selection: $tab)
                } else { ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tabs) { t in
                            Chip(title: t.rawValue, isSelected: tab == t) { tab = t }
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                } }
                switch tab {
                case .games: gameList
                case .season: if let season { SportsRacingSeasonView(leagueTag: league?.tag ?? "", season: season) }
                case .table: if let table { SportsTableView(table: table, marked: Set(favorites.teams.filter { $0.leagueKey == leagueKey }.map(\.id))) }
                case .teams:
                    VStack(spacing: 0) { ForEach(teams) { SportsTeamRow(team: $0) } }.sportsPlainList()
                case .news: SportsBlock(title: nil) { SportsNewsList(articles: news) }
                }
            }
            .padding(.top, 8).padding(.bottom, 40)
        }
        .harborBackground()
        .sportsBarTitle(league?.name ?? "League")
        .toolbar {
            let on = favorites.follows(league: leagueKey)
            Button { favorites.toggle(league: leagueKey); Haptics.success() } label: { Label(on ? "Unfollow league" : "Follow league", systemImage: on ? "star.fill" : "star") }
        }
        .task {
            guard let league else { games = []; return }
            let client = SportsESPNClient.shared
            async let t = try? client.standings(leagueTag: league.tag)
            async let n = try? client.news(league: league)
            async let list = try? client.teams(in: league)
            async let racing = SportsRacing.has(league.tag) ? SportsRacing.season(league.tag) : nil
            let now = Date()
            var found: [SportsGame] = []
            let calendar = SportsLeagueCatalog.calendarGroups.contains(league.group)
            let later = Calendar.current.date(byAdding: .day, value: 21, to: now) ?? now
            let stamps = calendar ? [String(Calendar.current.component(.year, from: now))] : Array(Set([SportsDates.monthStamp(now), SportsDates.monthStamp(later)])).sorted()
            for stamp in stamps { found += (try? await client.scoreboard(league, dates: stamp)) ?? [] }
            var seen = Set<String>()
            games = found.filter { seen.insert($0.uid).inserted }
            season = await racing
            let plain = await t ?? nil
            table = season?.table ?? plain
            news = await n ?? []
            teams = await list ?? []
        }
    }

    @ViewBuilder
    private var gameList: some View {
        if let games {
            let start = Calendar.current.startOfDay(for: Date())
            let coming = games.filter { $0.isLive || ($0.start ?? .distantPast) >= start }.sorted { $0.startMs < $1.startMs }
            let before = games.filter { $0.state == .post && ($0.start ?? .distantPast) < start }.sorted { $0.startMs > $1.startMs }
            if games.isEmpty { EmptyStateView(symbol: "sportscourt", title: "No games listed", message: "Nothing is scheduled right now.").frame(minHeight: 260) }
            byDay(Array(coming.prefix(60)))
            if !before.isEmpty {
                if Studio.on { SportsSectionTitle(title: "Results").padding(.top, 8) } else { Text("Results").font(.display(21)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page) }
                byDay(Array(before.prefix(40)))
            }
        } else { ForEach(0..<4, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 90).padding(.horizontal, Spacing.page) } }
    }

    private func byDay(_ games: [SportsGame]) -> some View {
        var order: [Date] = [], map: [Date: [SportsGame]] = [:]
        for g in games {
            let d = Calendar.current.startOfDay(for: g.start ?? Date())
            if map[d] == nil { order.append(d) }
            map[d, default: []].append(g)
        }
        return ForEach(order, id: \.self) { d in
            Text(SportsFormat.day(d)).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page).padding(.bottom, Studio.on ? -12 : -8)
            SportsGameList(games: map[d]!)
        }
    }
}

struct SportsTeamRow: View {
    let team: SportsTeam
    var note: String? = nil
    var body: some View {
        let on = SportsFavoritesStore.shared.follows(teamID: team.id, leagueKey: team.leagueKey)
        HStack(spacing: 12) {
            NavigationLink(value: SportsRoute.team(team)) {
                HStack(spacing: 12) {
                    SportsLogo(url: team.logoURL, name: team.name, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(team.name).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                        if let note { Text(note).font(.system(size: 12)).foregroundStyle(Color.inkSubtle) }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { SportsFavoritesStore.shared.toggle(team: team); Haptics.success() } label: {
                Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? Color.accent : Color.inkMuted).frame(width: 44, height: 44)
            }
            .accessibilityLabel(on ? "Unfollow \(team.name)" : "Follow \(team.name)")
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
    }
}
