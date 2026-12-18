import SwiftUI

/// One game: score, live pictures, plays, numbers, line-ups, table. Refreshes itself while the game is on.
struct SportsMatchView: View {
    let game: SportsGame

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", plays = "Plays", stats = "Stats", lineups = "Line-ups", players = "Players", injuries = "Injuries", meetings = "Meetings", table = "Table", news = "News"
        var id: String { rawValue }
        static var start: Tab { SportsDebugTab.name.flatMap(Tab.init) ?? .overview }
    }

    @State private var detail: SportsMatchDetail?
    @State private var loaded = false
    @State private var failure: String?
    @State private var standings: SportsStandingsTable?
    @State private var form: (home: [SportsFormGame], away: [SportsFormGame]) = ([], [])
    @State private var sources: [SportsWatchSource]?
    @State private var starting: String?
    @State private var playError: String?
    @State private var tab = Tab.start
    @State private var settings = SportsSettings.shared
    @Environment(\.scenePhase) private var phase

    private var shown: SportsGame { detail?.merged(over: game) ?? game }

    private var tabs: [Tab] {
        var out: [Tab] = [.overview]
        if let d = detail {
            if !d.extras.plays.isEmpty || !d.events.isEmpty { out.append(.plays) }
            if !d.extras.comparisons.isEmpty || !d.stats.isEmpty { out.append(.stats) }
            if !d.homeRoster.isEmpty || !d.awayRoster.isEmpty || SportsDepthBlock.offers(shown) { out.append(.lineups) }
            if !d.playerStats.isEmpty { out.append(.players) }
            if !d.extras.homeInjuries.isEmpty || !d.extras.awayInjuries.isEmpty { out.append(.injuries) }
        }
        if SportsESPNClient.hasMeetings(shown) { out.append(.meetings) }
        if standings != nil { out.append(.table) }
        if detail?.extras.news.isEmpty == false { out.append(.news) }
        return out
    }

    var body: some View {
        let g = shown
        ScrollView {
            LazyVStack(spacing: Studio.on ? 26 : 16) {
                SportsMatchHeader(game: g, detail: detail)
                actions(g)
                if SportsFightCards.isBout(g) { SportsFightCardLink(game: g) }
                if settings.shows(g) {
                    if tabs.count > 1, Studio.on {
                        StudioTabs(options: tabs.map { ($0, $0.rawValue) }, selection: $tab)
                    } else if tabs.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(tabs) { t in Chip(title: t.rawValue, isSelected: tab == t) { tab = t } }
                            }
                            .padding(.horizontal, Spacing.page)
                        }
                    }
                    if g.state == .post, tab == .overview { SportsClipRail(title: "Highlights", clips: detail?.extras.clips ?? []) }
                    content(g)
                    if g.state != .post, tab == .overview { SportsClipRail(title: "Highlights", clips: detail?.extras.clips ?? []) }
                } else {
                    Button("Show the score") { settings.revealed.insert(g.uid) }
                        .buttonStyle(PrimaryPillStyle()).padding(.top, 30)
                }
            }
            .padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(g.leagueDef?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu { SportsGameMenu(game: g) } label: { Label("More", systemImage: "ellipsis") }
            }
        }
        .refreshable { await load() }
        .task(id: phase) {
            guard phase != .background else { return }
            while !Task.isCancelled {
                await load()
                let g = shown
                let soon = g.state == .pre && (g.start.map { $0.timeIntervalSinceNow < 15 * 60 } ?? false)
                guard g.isLive || soon else { return }
                try? await Task.sleep(for: .seconds(g.isLive ? 20 : 60))
            }
        }
        .task {
            if let league = game.leagueDef, !SportsLeagueCatalog.fieldGroups.contains(league.group), league.group != "combat", league.group != "tennis" {
                standings = try? await SportsESPNClient.shared.standings(leagueTag: game.league)
            }
        }
        .onAppear { SportsFavoritesStore.shared.noteOpened(leagueKey: game.leagueDef?.key) }
        .task { sources = await SportsWatchFinder.shared.sources(for: game) }
        .task(id: loaded) {
            guard loaded, detail?.extras.homeForm.isEmpty ?? true, !SportsLeagueCatalog.calendarGroups.contains(game.group) else { return }
            form = await SportsESPNClient.shared.form(for: game)
        }
        .alert("Couldn't play that", isPresented: Binding(get: { playError != nil }, set: { if !$0 { playError = nil } })) {} message: { Text(playError ?? "") }
    }

    private func load() async {
        do {
            if let fresh = try await SportsESPNClient.shared.summary(for: game) {
                detail = fresh
                await SportsLiveActivities.shared.update(fresh.game)
            }
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            if (error as? URLError)?.code == .cancelled { return }
            failure = error.localizedDescription
        }
        loaded = true
    }

    // MARK: Actions

    private func play(_ source: SportsWatchSource) {
        guard starting == nil else { return }
        starting = source.id
        Task {
            do { try await source.play() } catch { playError = error.localizedDescription }
            starting = nil
        }
    }

    @ViewBuilder
    private func actions(_ g: SportsGame) -> some View {
        let remind = g.state == .pre && g.start != nil && g.timeSet
        let lockScreen = SportsLiveActivities.shared.offers(g)
        if Studio.on { studioActions(g, remind: remind, lockScreen: lockScreen) } else { classicActions(g, remind: remind, lockScreen: lockScreen) }
    }

    /// One white Watch pill that starts the best source, the other sources behind its arrow, the rest as dark pills.
    @ViewBuilder
    private func studioActions(_ g: SportsGame, remind: Bool, lockScreen: Bool) -> some View {
        if remind || lockScreen || sources?.isEmpty == false {
            VStack(spacing: 10) {
                if let sources, let first = sources.first {
                    let title = starting == nil ? "Watch" : "Starting…"
                    if sources.count == 1 {
                        StudioSplitButton(title: title, fill: true) { play(first) }
                    } else {
                        StudioSplitButton(title: title, fill: true, action: { play(first) }) {
                            ForEach(sources.prefix(12)) { s in
                                Button { play(s) } label: { Text(s.title); Text(s.detail) }
                            }
                        }
                    }
                    Text([first.title, first.detail].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                }
                if remind || lockScreen {
                    HStack(spacing: 10) {
                        if remind { SportsReminderButton(game: g) }
                        if lockScreen { lockScreenButton(g).buttonStyle(.studio(.secondary)) }
                    }
                }
                if let failure = SportsLiveActivities.shared.failure {
                    Text(failure).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
                }
                if SportsReminders.shared.denied {
                    Text("Notifications are off for Harbor. You can allow them in the Settings app.").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    private func lockScreenButton(_ g: SportsGame) -> some View {
        let on = SportsLiveActivities.shared.isOn(g)
        return Button { Task { await SportsLiveActivities.shared.toggle(g) } } label: {
            Label(on ? "On Lock Screen" : "Lock Screen", systemImage: on ? "lock.iphone" : "iphone.badge.play")
        }
        .accessibilityHint(on ? "Takes the score off the Lock Screen" : "Shows the score on the Lock Screen and in the Dynamic Island")
    }

    @ViewBuilder
    private func classicActions(_ g: SportsGame, remind: Bool, lockScreen: Bool) -> some View {
        if remind || lockScreen || sources?.isEmpty == false {
            HStack(spacing: 10) {
                if let sources, let first = sources.first {
                    if sources.count == 1 {
                        Button { play(first) } label: { Label(starting == nil ? "Watch" : "Starting…", systemImage: "play.fill") }.buttonStyle(PrimaryPillStyle())
                    } else {
                        Menu {
                            ForEach(sources.prefix(12)) { s in
                                Button { play(s) } label: { Text(s.title); Text(s.detail) }
                            }
                        } label: { Label(starting == nil ? "Watch" : "Starting…", systemImage: "play.fill") }
                            .buttonStyle(PrimaryPillStyle())
                    }
                }
                if remind {
                    SportsReminderButton(game: g)
                }
                if lockScreen {
                    let on = SportsLiveActivities.shared.isOn(g)
                    Button { Task { await SportsLiveActivities.shared.toggle(g) } } label: {
                        Label(on ? "On Lock Screen" : "Lock Screen", systemImage: on ? "lock.iphone" : "iphone.badge.play")
                    }
                    .buttonStyle(GlassPillStyle())
                    .accessibilityHint(on ? "Takes the score off the Lock Screen" : "Shows the score on the Lock Screen and in the Dynamic Island")
                }
            }
            if let failure = SportsLiveActivities.shared.failure {
                Text(failure).font(.system(size: 13)).foregroundStyle(Color.inkMuted)
            }
            if SportsReminders.shared.denied {
                Text("Notifications are off for Harbor. You can allow them in the Settings app.").font(.system(size: 13)).foregroundStyle(Color.inkMuted)
            }
        }
    }

    // MARK: Tabs

    @ViewBuilder
    private func content(_ g: SportsGame) -> some View {
        if let d = detail {
            switch tabs.contains(tab) ? tab : .overview {
            case .overview: SportsMatchOverview(game: g, detail: d, form: form, sources: sources)
            case .plays:
                SportsLeagueFeedSection(game: g)
                SportsPlaysSection(game: g, detail: d)
            case .stats: SportsStatsTab(game: g, detail: d)
            case .lineups: SportsLineupsTab(game: g, detail: d)
            case .players: SportsPlayersTab(game: g, detail: d)
            case .injuries: SportsInjuriesBlock(game: g, extras: d.extras)
            case .meetings: SportsMeetingsTab(game: g)
            case .table: if let standings { SportsTableView(table: standings, marked: [g.home.id, g.away.id], onlyMarked: true) }
            case .news:
                if Studio.on { SportsNewsList(articles: d.extras.news).padding(.horizontal, Spacing.page) } else { SportsBlock(title: "News") { SportsNewsList(articles: d.extras.news) } }
            }
        } else if !loaded {
            ForEach(0..<3, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 150).padding(.horizontal, Spacing.page) }
        } else {
            if tab == .table, let standings {
                SportsTableView(table: standings, marked: [g.home.id, g.away.id], onlyMarked: true)
            } else if tab == .meetings {
                SportsMeetingsTab(game: g)
            } else if g.isFieldEvent, !g.field.isEmpty {
                SportsFieldBoard(game: g)
            } else if failure == nil, g.leagueDef?.isScheduleOnly == true {
                SportsScheduleOnlyInfo(game: g)
            } else {
                EmptyStateView(symbol: failure == nil ? "sportscourt" : "wifi.exclamationmark", title: failure == nil ? "Nothing more yet" : "Couldn't load this game",
                               message: failure ?? "Line-ups, form and numbers appear closer to the start.", actionTitle: failure == nil ? nil : "Try again",
                               action: failure == nil ? nil : { Task { await load() } })
                    .frame(minHeight: 260)
            }
        }
    }
}

// MARK: - Header

struct SportsMatchHeader: View {
    let game: SportsGame
    let detail: SportsMatchDetail?

    private var open: Bool { SportsSettings.shared.shows(game) }

    var body: some View {
        if Studio.on { studio } else { classic(SportsTint(game)) }
    }

    // MARK: Studio

    private var studio: some View {
        VStack(spacing: 16) {
            if let stage = SportsFormat.stage(game) { Text(stage).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).multilineTextAlignment(.center) }
            if game.isFieldEvent || game.away.name.isEmpty {
                Text(game.title).font(.studio(Studio.titleSize, .semibold)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                SportsStatusText(game: game, size: 14)
            } else {
                HStack(alignment: .top, spacing: 6) {
                    side(game.home)
                    studioScore.frame(minWidth: 120).padding(.top, 8)
                    side(game.away)
                }
                if open { scorers; SportsScoreBreakdown(game: game) }
                if open, game.isLive, let moment = game.moment { Text(moment).font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center) }
            }
        }
        .padding(.horizontal, Spacing.page).padding(.top, 16)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var studioScore: some View {
        VStack(spacing: 8) {
            if game.state == .pre {
                Text(!game.timeSet ? "TBD" : game.start.map { $0.formatted(date: .omitted, time: .shortened) } ?? "vs").font(.studio(22, .semibold)).monospacedDigit().foregroundStyle(Color.ink)
                if let start = game.start { Text(SportsFormat.day(start)).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted) }
            } else {
                Text(open ? "\(SportsCricket.short(game.home.score))–\(SportsCricket.short(game.away.score))" : "•–•")
                    .font(.studio(40, .semibold)).monospacedDigit().foregroundStyle(Color.ink)
                    .lineLimit(1).minimumScaleFactor(0.45)
                    .contentTransition(.numericText())
                    .animation(.studioBase, value: game.home.score + game.away.score)
                SportsStatusText(game: game, size: 13)
            }
        }
    }

    // MARK: Classic

    private func classic(_ tint: SportsTint) -> some View {
        VStack(spacing: 14) {
            if let stage = SportsFormat.stage(game) { Text(stage).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.inkMuted) }
            if game.isFieldEvent || game.away.name.isEmpty {
                Text(game.title).font(.display(27)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                SportsStatusText(game: game, size: 14)
            } else {
                HStack(alignment: .top, spacing: 6) {
                    side(game.home)
                    VStack(spacing: 6) {
                        if game.state == .pre {
                            Text(!game.timeSet ? "TBD" : game.start.map { $0.formatted(date: .omitted, time: .shortened) } ?? "vs").font(.system(size: 24, weight: .sportsBold)).foregroundStyle(Color.ink)
                            if let start = game.start { Text(SportsFormat.day(start)).font(.system(size: 13)).foregroundStyle(Color.inkMuted) }
                        } else {
                            Text(open ? "\(SportsCricket.short(game.home.score))–\(SportsCricket.short(game.away.score))" : "•–•")
                                .font(.system(size: 44, weight: .sportsHeavy)).monospacedDigit().foregroundStyle(Color.ink)
                                .lineLimit(1).minimumScaleFactor(0.45)
                                .contentTransition(.numericText())
                                .animation(.default, value: game.home.score + game.away.score)
                            SportsStatusText(game: game, size: 13)
                        }
                    }
                    .frame(minWidth: 120).padding(.top, 12)
                    side(game.away)
                }
                if open { scorers; SportsScoreBreakdown(game: game) }
                if open, game.isLive, let moment = game.moment { Text(moment).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink).multilineTextAlignment(.center) }
            }
        }
        .padding(.horizontal, Spacing.page).padding(.top, 14).padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            LinearGradient(colors: [tint.home.color.opacity(0.42), tint.home.color.opacity(0.06), tint.away.color.opacity(0.06), tint.away.color.opacity(0.42)], startPoint: .leading, endPoint: .trailing)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .padding(.top, -200)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func side(_ side: SportsSide) -> some View {
        let label = VStack(spacing: 7) {
            SportsLogo(url: side.logoURL, name: side.name, size: Studio.on ? 60 : 66, portrait: side.isAthlete)
            Text(side.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).multilineTextAlignment(.center).lineLimit(2)
            let line = [side.rank.map { "#\($0)" }, side.record].compactMap { $0 }.joined(separator: " · ")
            if !line.isEmpty { Text(line).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.inkMuted) }
        }
        .frame(maxWidth: .infinity)
        if let team = SportsFavoritesStore.team(from: side, in: game) {
            NavigationLink(value: SportsRoute.team(team)) { label }.buttonStyle(.pressScale)
        } else { label }
    }

    @ViewBuilder
    private var scorers: some View {
        let goals = game.group == "soccer" || game.group == "hockey" ? detail?.extras.plays.filter { $0.kind == .goal } ?? [] : []
        if !goals.isEmpty {
            HStack(alignment: .top, spacing: 18) {
                list(goals.filter { $0.side == .home }, .trailing)
                Image(systemName: game.group == "hockey" ? "hockey.puck.fill" : "soccerball").font(.system(size: 11)).foregroundStyle(Color.inkSubtle).padding(.top, 2)
                list(goals.filter { $0.side == .away }, .leading)
            }
        }
    }

    private func list(_ goals: [SportsPlay], _ edge: HorizontalAlignment) -> some View {
        var order: [String] = [], times: [String: [String]] = [:]
        for goal in goals {
            let name = goal.person?.split(separator: " ").last.map(String.init) ?? "Goal"
            if times[name] == nil { order.append(name) }
            times[name, default: []].append(goal.time)
        }
        return VStack(alignment: edge, spacing: 3) {
            ForEach(order, id: \.self) { name in
                Text("\(name) \(times[name]!.joined(separator: ", "))").font(.system(size: 12.5)).foregroundStyle(Color.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
    }
}

// MARK: - Overview

struct SportsMatchOverview: View {
    let game: SportsGame
    let detail: SportsMatchDetail
    let form: (home: [SportsFormGame], away: [SportsFormGame])
    let sources: [SportsWatchSource]?

    private var x: SportsMatchExtras { detail.extras }
    private var style: SportsDrawStyle { .app(game) }

    var body: some View {
        if game.isFieldEvent, !game.field.isEmpty { SportsFieldBoard(game: game) }
        if let diamond = x.diamond { SportsDiamondBlock(diamond: diamond, style: style) }
        if game.group == "football", detail.football != nil || !x.drives.isEmpty { SportsFootballBlock(game: game, detail: detail) }
        if x.winChance.count > 10 { SportsWinBlock(game: game, extras: x) }
        if game.group == "soccer" { soccer }
        let places = game.group == "baseball" || game.group == "softball" ? x.hits : x.shots
        if let kind = SportsGroundKind(group: game.group), kind != .gridiron, places.count > 1 { SportsShotsBlock(game: game, kind: kind, shots: places) }
        if !x.homeLeaders.isEmpty || !x.awayLeaders.isEmpty { SportsLeadersBlock(game: game, extras: x) }
        if detail.homeProfile != nil || detail.awayProfile != nil { SportsTaleBlock(game: game, detail: detail) }
        SportsResultsGate(game: game, title: "Form") { formBlock }
        if let series = x.series, !series.games.isEmpty, !SportsSettings.shared.hidesScores || SportsSettings.shared.revealed.contains(game.uid) {
            SportsBlock(title: series.title.isEmpty ? "Past meetings" : series.title, note: series.summary.isEmpty ? nil : series.summary, padded: false) {
                VStack(spacing: 0) { ForEach(series.games.prefix(6), id: \.uid) { SportsGameRow(game: $0) } }
            }
        }
        if let odds = x.odds, SportsSettings.shared.oddsVisible { SportsOddsBlock(game: game, odds: odds) }
        if SportsSettings.shared.marketOddsVisible, game.state != .post, !game.isFieldEvent { SportsMarketOddsBlock(game: game) }
        SportsWhereToWatchBlock(game: game)
        SportsInfoBlock(game: game, extras: x, sources: sources)
    }

    @ViewBuilder
    private var soccer: some View {
        if let possession = x.possession {
            SportsBlock(title: "Possession") {
                SportsCompareBar(row: possession, style: style)
                let bars = SportsPressureBar.bars(x.plays)
                if bars.count > 1 {
                    Text("Pressure").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkMuted).padding(.top, 4)
                    SportsPressureChart(bars: bars, goals: x.plays.filter { $0.kind == .goal }, style: style)
                    Text("\(game.home.shortName) above the line, \(game.away.shortName) below. Worked out from shots, corners and goals every five minutes.")
                        .font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
                }
            }
        }
    }

    @ViewBuilder
    private var formBlock: some View {
        let home = x.homeForm.isEmpty ? form.home : x.homeForm, away = x.awayForm.isEmpty ? form.away : x.awayForm
        if !home.isEmpty || !away.isEmpty {
            SportsBlock(title: "Form", note: "Last five before this game, newest on the right.") {
                ForEach([(game.home, home), (game.away, away)], id: \.0.id) { side, games in
                    if !games.isEmpty {
                        DisclosureGroup {
                            VStack(spacing: 8) {
                                ForEach(games.reversed()) { g in
                                    HStack(spacing: 8) {
                                        SportsFormStrip(games: [g], size: 20)
                                        Text(g.atHome ? "vs" : "at").foregroundStyle(Color.inkSubtle)
                                        SportsLogo(url: URL(string: g.opponentLogo), name: g.opponent, size: 18)
                                        Text(g.opponent).lineLimit(1)
                                        Spacer()
                                        Text(g.score).monospacedDigit().fontWeight(.semibold)
                                    }
                                    .font(.system(size: 13)).foregroundStyle(Color.ink)
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            HStack {
                                Text(side.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                Spacer()
                                SportsFormStrip(games: games)
                            }
                        }
                        .tint(Color.inkSubtle)
                    }
                }
            }
        }
    }
}

struct SportsDiamondBlock: View {
    let diamond: SportsDiamond
    let style: SportsDrawStyle
    var body: some View {
        SportsBlock(title: "At bat") {
            HStack(spacing: 20) {
                SportsDiamondView(diamond: diamond, style: style)
                VStack(alignment: .leading, spacing: 8) {
                    if let b = diamond.batter { pair("Batting", b) }
                    if let p = diamond.pitcher { pair("Pitching", p) }
                }
            }
        }
    }
    private func pair(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(a).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
            Text(b).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
        }
    }
}

struct SportsFootballBlock: View {
    let game: SportsGame
    let detail: SportsMatchDetail
    @State private var open: String?

    private var drives: [SportsDrive] { detail.extras.drives }

    var body: some View {
        let style = SportsDrawStyle.app(game)
        let current = drives.first(where: \.isCurrent)
        if game.isLive, detail.football != nil || current != nil {
            SportsBlock(title: "On the field", note: detail.football?.text) {
                SportsGridironView(game: game, situation: detail.football, drive: current, style: style)
                if let current, !current.summary.isEmpty { Text("This drive: \(current.summary)").font(.system(size: 13)).foregroundStyle(Color.inkMuted) }
                if let f = detail.football, let h = f.homeTimeouts, let a = f.awayTimeouts {
                    HStack { Text("\(game.home.shortName) time-outs: \(h)"); Spacer(); Text("\(game.away.shortName) time-outs: \(a)") }
                        .font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                }
            }
        }
        if !drives.isEmpty {
            SportsBlock(title: "Drives", note: "\(game.home.shortName) moves right, \(game.away.shortName) moves left. Tap one for its plays.") {
                VStack(spacing: 12) {
                    ForEach(drives.reversed()) { drive in
                        Button { withAnimation(.harbor()) { open = open == drive.id ? nil : drive.id } } label: {
                            VStack(spacing: 5) {
                                HStack(spacing: 6) {
                                    Circle().fill(style.color(drive.side)).frame(width: 8, height: 8)
                                    Text(drive.side == .home ? game.home.shortName : game.away.shortName).fontWeight(.semibold)
                                    Text(drive.isCurrent && drive.result.isEmpty ? "Now" : drive.result).foregroundStyle(drive.isScore ? Color.success : Color.inkMuted)
                                    Spacer()
                                    Text(drive.summary).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                                }
                                .font(.system(size: 13)).foregroundStyle(Color.ink)
                                SportsDriveBar(drive: drive, style: style)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if open == drive.id {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(drive.plays) { p in
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(p.time).font(.system(size: 11)).foregroundStyle(Color.inkSubtle)
                                        Text(p.text).font(.system(size: 13)).foregroundStyle(p.isScoring ? Color.ink : Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
                        }
                    }
                }
            }
        }
    }
}

struct SportsWinBlock: View {
    let game: SportsGame
    let extras: SportsMatchExtras
    @State private var marker: Int?

    var body: some View {
        let points = extras.winChance
        let index = min(points.count - 1, marker ?? points.count - 1)
        let home = Int((points[index].home * 100).rounded())
        let style = SportsDrawStyle.app(game)
        SportsBlock(title: "Win chance", note: marker == nil ? "Drag along the line to replay the game." : nil) {
            HStack {
                percent(game.home, home, style.color(.home)); Spacer(); percent(game.away, 100 - home, style.color(.away))
            }
            SportsWinChart(points: points, style: style, marker: marker)
                .frame(height: 130)
                .contentShape(Rectangle())
                .overlay {
                    GeometryReader { geo in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 8).onChanged { value in
                                // A mostly vertical drag is the page scrolling.
                                guard marker != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
                                let next = Int((value.location.x / geo.size.width * CGFloat(points.count - 1)).rounded())
                                marker = min(points.count - 1, max(0, next))
                            })
                            .onTapGesture { marker = nil }
                    }
                }
            if marker != nil, let play = extras.play(id: points[index].playID) ?? extras.drives.flatMap(\.plays).first(where: { $0.id == points[index].playID }) {
                HStack(alignment: .top, spacing: 8) {
                    Text(play.time).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                    Text(play.text).font(.system(size: 13)).foregroundStyle(Color.ink).lineLimit(3)
                    Spacer(minLength: 0)
                    if let h = play.homeScore, let a = play.awayScore { Text("\(h)–\(a)").font(.system(size: 13, weight: .sportsBold)).monospacedDigit().foregroundStyle(Color.ink) }
                }
                .frame(minHeight: 50, alignment: .top)
            }
            SportsSwingList(game: game, swings: extras.swings(limit: 5), marker: $marker)
        }
    }

    private func percent(_ side: SportsSide, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(side.shortName).foregroundStyle(Color.inkMuted)
            Text("\(value)%").fontWeight(.sportsBold).monospacedDigit().foregroundStyle(Color.ink)
        }
        .font(.system(size: 14))
    }
}

struct SportsShotsBlock: View {
    let game: SportsGame
    let kind: SportsGroundKind
    let shots: [SportsPlay]
    @State private var side: SportsTeamSide?
    @State private var person: String?
    @State private var picked: String?

    private var shown: [SportsPlay] {
        shots.filter { (side == nil || $0.side == side) && (person == nil || $0.person == person) }
    }

    var body: some View {
        let style = SportsDrawStyle.app(game)
        let list = shown
        SportsBlock(title: kind == .ballpark ? "Balls in play" : "Shot map", note: legend) {
            HStack(spacing: 8) {
                HarborSegments("Team", selection: $side, options: [(nil, "Both"), (.home, game.home.shortName), (.away, game.away.shortName)])
                let people = Set(shots.filter { side == nil || $0.side == side }.compactMap(\.person)).sorted()
                if people.count > 1 {
                    Menu {
                        Button("Everyone") { person = nil }
                        ForEach(people, id: \.self) { name in Button(name) { person = name; picked = nil } }
                    } label: {
                        if Studio.on { StudioIcon(symbol: person == nil ? "person" : "person.fill", size: 34, isOn: person != nil).accessibilityLabel("Player") } else {
                            Label("Player", systemImage: person == nil ? "person" : "person.fill").labelStyle(.iconOnly)
                                .frame(width: 40, height: 32).background(Color.elevated, in: Capsule())
                        }
                    }
                    .foregroundStyle(person == nil ? Color.ink : Color.accent)
                }
            }
            .onChange(of: side) { person = nil; picked = nil }
            SportsShotMap(kind: kind, shots: list, style: style, selected: picked) { picked = picked == $0.id ? nil : $0.id; Haptics.select() }
            if kind != .ballpark {
                HStack { Label(game.away.shortName, systemImage: "arrow.left"); Spacer(); Label(game.home.shortName, systemImage: "arrow.right").labelStyle(SportsTrailingIcon()) }
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.inkSubtle)
            }
            if let person { Text(summary(person, list)).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink) }
            if let shot = list.first(where: { $0.id == picked }) {
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(style.color(shot.side)).frame(width: 9, height: 9).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 3) {
                        Text([shot.time, shot.title, shot.distance.map { "\(Int($0.rounded())) ft" }].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkMuted)
                        Text(shot.text).font(.system(size: 13.5)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    stepper(list)
                }
            } else {
                Text("Tap a dot to see what happened.").font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
            }
        }
    }

    @ViewBuilder
    private func stepIcon(_ symbol: String) -> some View {
        if Studio.on { Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle()) } else { Image(systemName: symbol).frame(width: 34, height: 34) }
    }

    private func stepper(_ list: [SportsPlay]) -> some View {
        let i = list.firstIndex { $0.id == picked } ?? 0
        return HStack(spacing: Studio.on ? 0 : 4) {
            Button { picked = list[max(0, i - 1)].id } label: { stepIcon("chevron.left") }.disabled(i == 0).accessibilityLabel("Earlier")
            Button { picked = list[min(list.count - 1, i + 1)].id } label: { stepIcon("chevron.right") }.disabled(i == list.count - 1).accessibilityLabel("Later")
        }
        .foregroundStyle(Color.ink)
    }

    private var legend: String {
        switch kind {
        case .ballpark: "Filled: hit. Ring: out."
        case .court: "Filled: scored. Ring: missed."
        default: "White edge: goal. Shaded: on target. Ring: off target or blocked."
        }
    }

    private func summary(_ name: String, _ list: [SportsPlay]) -> String {
        let scored = list.filter { $0.kind.isScore || $0.kind == .hit }.count
        return kind == .ballpark ? "\(name): \(scored) hits from \(list.count) balls in play" : "\(name): \(scored) scored from \(list.count) shots"
    }
}

struct SportsTrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.title; configuration.icon } }
}

struct SportsLeadersBlock: View {
    let game: SportsGame
    let extras: SportsMatchExtras

    var body: some View {
        SportsBlock(title: game.state == .pre ? "Ones to watch" : "Top performers") {
            VStack(spacing: 14) {
                let names = extras.homeLeaders.map(\.category) + extras.awayLeaders.map(\.category).filter { c in !extras.homeLeaders.contains { $0.category == c } }
                ForEach(names.prefix(6), id: \.self) { name in
                    VStack(spacing: 6) {
                        Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                        HStack(alignment: .top) {
                            cell(extras.homeLeaders.first { $0.category == name }, .leading)
                            cell(extras.awayLeaders.first { $0.category == name }, .trailing)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ leader: SportsLeader?, _ edge: HorizontalAlignment) -> some View {
        if let leader {
            NavigationLink(value: SportsRoute.player(id: leader.athleteID, name: leader.name, leagueKey: game.leagueDef?.key ?? "")) {
                HStack(spacing: 8) {
                    if edge == .leading { photo(leader) }
                    VStack(alignment: edge, spacing: 1) {
                        Text(leader.value).font(.system(size: 17, weight: .sportsBold)).monospacedDigit().foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.6)
                        Text(leader.name).font(.system(size: 12.5)).foregroundStyle(Color.inkMuted).lineLimit(1)
                    }
                    if edge == .trailing { photo(leader) }
                }
                .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
            }
            .buttonStyle(.plain)
        } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
    }

    private func photo(_ l: SportsLeader) -> some View { SportsLogo(url: URL(string: l.image), name: l.name, size: 38, portrait: true) }
}

struct SportsInjuriesBlock: View {
    let game: SportsGame
    let extras: SportsMatchExtras
    var body: some View {
        SportsBlock(title: "Injuries") {
            ForEach([(game.home, extras.homeInjuries), (game.away, extras.awayInjuries)], id: \.0.id) { side, rows in
                if !rows.isEmpty {
                    DisclosureGroup {
                        SportsInjuryRows(rows: rows).padding(.top, 8)
                    } label: {
                        HStack {
                            Text(side.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
                            Spacer()
                            Text("\(rows.count)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkMuted)
                        }
                    }
                    .tint(Color.inkSubtle)
                }
            }
        }
    }
}

struct SportsInjuryRows: View {
    let rows: [SportsInjury]
    var body: some View {
        VStack(spacing: 12) {
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 10) {
                    SportsLogo(url: URL(string: row.image), name: row.name, size: 32, portrait: true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(row.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                            if !row.position.isEmpty { Text(row.position).font(.system(size: 12)).foregroundStyle(Color.inkSubtle) }
                        }
                        if !row.detail.isEmpty { Text(row.detail).font(.system(size: 12.5)).foregroundStyle(Color.inkMuted).lineLimit(3) }
                    }
                    Spacer(minLength: 4)
                    Text(row.status).font(.system(size: 11.5, weight: .sportsBold)).foregroundStyle(row.status.lowercased().contains("out") || row.status.lowercased().contains("reserve") ? Color.danger : Color.accent)
                }
            }
        }
    }
}

struct SportsTaleBlock: View {
    let game: SportsGame
    let detail: SportsMatchDetail
    var body: some View {
        let h = detail.homeProfile, a = detail.awayProfile
        let rows: [(String, String, String)] = [
            ("Age", h?.age ?? "", a?.age ?? ""), ("Height", h?.height ?? "", a?.height ?? ""), ("Weight", h?.weight ?? "", a?.weight ?? ""),
            ("Reach", h?.reach ?? "", a?.reach ?? ""), ("Stance", h?.stance ?? "", a?.stance ?? ""), ("Record", game.home.record ?? "", game.away.record ?? ""),
        ].filter { !$0.1.isEmpty || !$0.2.isEmpty }
        SportsBlock(title: "Side by side") {
            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(row.1.isEmpty ? "–" : row.1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.0).foregroundStyle(Color.inkSubtle)
                    Text(row.2.isEmpty ? "–" : row.2).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
            }
        }
    }
}

struct SportsOddsBlock: View {
    let game: SportsGame
    let odds: SportsOdds
    var body: some View {
        SportsBlock(title: "Odds", note: odds.provider.isEmpty ? nil : "From \(odds.provider), before the game.") {
            let rows = [("Line", odds.line), ("Total", odds.total), (game.home.shortName, odds.homeMoney), ("Draw", odds.drawMoney), (game.away.shortName, odds.awayMoney)].filter { !$0.1.isEmpty }
            ForEach(rows, id: \.0) { row in
                HStack { Text(row.0).foregroundStyle(Color.inkMuted); Spacer(); Text(row.1).monospacedDigit().foregroundStyle(Color.ink) }.font(.system(size: 14))
            }
        }
    }
}

struct SportsInfoBlock: View {
    let game: SportsGame
    let extras: SportsMatchExtras
    let sources: [SportsWatchSource]?
    var body: some View {
        let rows: [(String, String)] = [
            ("Starts", !game.timeSet ? SportsFormat.status(game) : game.start.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""),
            ("Ground", [game.context?.venue, extras.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")),
            ("Crowd", extras.attendance.map { $0.formatted() } ?? ""), ("Referee", extras.referee ?? ""), ("Weather", extras.weather ?? ""),
            ("TV", SportsFormat.broadcasts(game, limit: 6) ?? ""),
        ].filter { !$0.1.isEmpty }
        if !rows.isEmpty {
            SportsBlock(title: "Match facts") {
                ForEach(rows, id: \.0) { row in
                    HStack(alignment: .top) {
                        Text(row.0).foregroundStyle(Color.inkMuted); Spacer(minLength: 16)
                        Text(row.1).foregroundStyle(Color.ink).multilineTextAlignment(.trailing)
                    }
                    .font(.system(size: 14))
                }
                if let sources, sources.isEmpty, game.state != .post {
                    Text("None of your Live TV channels or addons list this game.").font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle)
                }
            }
        }
    }
}

/// Races and leaderboards: the whole field in order.
struct SportsFieldBoard: View {
    let game: SportsGame
    @State private var all = false
    var body: some View {
        SportsBlock(title: "Leaderboard", padded: false) {
            VStack(spacing: 0) {
                ForEach(Array(game.field.prefix(all ? 400 : 20).enumerated()), id: \.offset) { i, side in
                    HStack(spacing: 10) {
                        Text("\(i + 1)").font(.system(size: 13, weight: .sportsBold)).monospacedDigit().foregroundStyle(i < 3 ? Color.accent : Color.inkSubtle).frame(width: 28)
                        SportsLogo(url: side.logoURL, name: side.name, size: 22)
                        Text(side.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                        Spacer()
                        Text(side.score).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Color.ink)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 38)
                }
                if game.field.count > 20, !all { Button("Show all \(game.field.count)") { all = true }.font(.system(size: 14, weight: .semibold)).frame(minHeight: 44) }
            }
        }
    }
}
