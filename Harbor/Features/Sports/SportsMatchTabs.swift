import SwiftUI

extension SportsPlay {
    /// The moments that decide a game; the rest is the running commentary.
    var isKey: Bool {
        if isScoring || kind == .goal || kind == .yellowCard || kind == .redCard || kind == .penalty { return true }
        return kind == .substitution && points == nil && minute != nil && place == nil && !title.isEmpty
    }
    var symbol: String {
        switch kind {
        case .goal: "soccerball"
        case .yellowCard, .redCard: "rectangle.portrait.fill"
        case .substitution: "arrow.left.arrow.right"
        case .onTarget, .offTarget, .woodwork, .missed: "scope"
        case .blocked: "hand.raised.fill"
        case .made, .freeThrow: "basketball.fill"
        case .hit, .out: "baseball.fill"
        case .corner: "flag.fill"
        case .foul, .penalty: "exclamationmark.triangle.fill"
        case .offside: "flag.slash.fill"
        case .turnover: "arrow.uturn.left"
        case .rebound: "arrow.down.to.line"
        case .faceoff: "circle.grid.cross"
        case .period: "clock"
        case .other: "circle.fill"
        }
    }
}

struct SportsPlaysSection: View {
    let game: SportsGame
    let detail: SportsMatchDetail
    @State private var everything = false
    @State private var limit = 80

    private var plays: [SportsPlay] {
        let source = detail.extras.plays.isEmpty ? detail.extras.drives.flatMap(\.plays) : detail.extras.plays
        // Basketball scores on most trips; only its big swings would be "key", so it starts on everything.
        let rows = everything || game.group == "basketball" ? source : source.filter(\.isKey)
        return game.state == .post && !everything ? rows : rows.reversed()
    }

    var body: some View {
        let style = SportsDrawStyle.app(game)
        if game.group != "basketball" {
            Picker("Show", selection: $everything) { Text("Key moments").tag(false); Text("Every play").tag(true) }
                .pickerStyle(.segmented).padding(.horizontal, Spacing.page)
        }
        let rows = plays
        if rows.isEmpty {
            Text("No key moments yet.").font(.system(size: 14)).foregroundStyle(Color.inkMuted).padding(.top, 30)
        }
        LazyVStack(spacing: 0) {
            ForEach(rows.prefix(limit)) { play in row(play, style) }
            if rows.count > limit { Color.clear.frame(height: 40).onAppear { limit += 80 } }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func row(_ p: SportsPlay, _ style: SportsDrawStyle) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(p.time).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Color.inkSubtle).frame(width: 58, alignment: .trailing)
            Image(systemName: game.group == "hockey" && p.kind == .goal ? "hockey.puck.fill" : game.group == "football" && p.isScoring ? "football.fill" : p.symbol)
                .font(.system(size: p.kind == .other ? 6 : 12))
                .foregroundStyle(p.kind == .yellowCard ? .yellow : p.kind == .redCard ? .red : style.color(p.side))
                .frame(width: 22, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.text).font(.system(size: 14, weight: p.isScoring ? .semibold : .regular)).foregroundStyle(p.isScoring ? Color.ink : Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if p.isScoring, let h = p.homeScore, let a = p.awayScore { Text("\(h)–\(a)").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(Color.ink) }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.edgeSoft).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

struct SportsStatsTab: View {
    let game: SportsGame
    let detail: SportsMatchDetail

    var body: some View {
        let style = SportsDrawStyle.app(game)
        let bars = detail.extras.comparisons
        let used = Set(bars.map { $0.label.lowercased() })
        let rest = detail.stats.filter { !used.contains($0.label.lowercased()) }
        if !bars.isEmpty {
            SportsBlock(title: "Team numbers") {
                HStack { key(game.home, style.color(.home)); Spacer(); key(game.away, style.color(.away)) }
                VStack(spacing: 14) { ForEach(bars) { SportsCompareBar(row: $0, style: style) } }
            }
        }
        if !rest.isEmpty {
            SportsBlock(title: bars.isEmpty ? "Team numbers" : "More numbers") {
                ForEach(rest) { row in
                    HStack {
                        Text(row.home).frame(width: 70, alignment: .leading); Spacer()
                        Text(row.label).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center); Spacer()
                        Text(row.away).frame(width: 70, alignment: .trailing)
                    }
                    .font(.system(size: 13.5)).monospacedDigit().foregroundStyle(Color.ink)
                }
            }
        }
    }

    private func key(_ side: SportsSide, _ color: Color) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 9, height: 9); Text(side.shortName).font(.system(size: 13, weight: .bold)).foregroundStyle(Color.ink) }
    }
}

struct SportsLineupsTab: View {
    let game: SportsGame
    let detail: SportsMatchDetail
    @State private var picked: SportsMatchPlayer?

    var body: some View {
        let home = SportsFormation.spots(detail.homeRoster, formation: detail.homeFormation)
        let away = SportsFormation.spots(detail.awayRoster, formation: detail.awayFormation)
        if !home.isEmpty || !away.isEmpty {
            VStack(spacing: 8) {
                caption(game.away, detail.awayFormation)
                SportsFormationPitch(home: home, away: away, style: .app(game)) { picked = $0 }
                caption(game.home, detail.homeFormation)
                Text("Starting positions from the published line-up, not live tracking.").font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
            }
            .padding(.horizontal, Spacing.page)
            .navigationDestination(item: $picked) { SportsPlayerView(id: $0.id, name: $0.name, leagueKey: game.leagueDef?.key ?? "") }
        }
        SportsFieldLineupBlock(game: game, detail: detail)
        if SportsDepthBlock.offers(game) { SportsDepthBlock(game: game) }
        ForEach([(game.home, detail.homeRoster), (game.away, detail.awayRoster)], id: \.0.id) { side, roster in
            if !roster.isEmpty {
                SportsBlock(title: side.name) {
                    let starters = roster.filter(\.starter), bench = roster.filter { !$0.starter }
                    if !starters.isEmpty { list("Starting", starters) }
                    if !bench.isEmpty { list(starters.isEmpty ? nil : "Bench", bench) }
                }
            }
        }
    }

    private func caption(_ side: SportsSide, _ formation: String?) -> some View {
        HStack(spacing: 8) {
            SportsLogo(url: side.logoURL, name: side.name, size: 20)
            Text(side.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
            Spacer()
            Text(formation ?? "").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(Color.inkMuted)
        }
    }

    @ViewBuilder
    private func list(_ title: String?, _ players: [SportsMatchPlayer]) -> some View {
        if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle) }
        ForEach(players) { p in
            NavigationLink(value: SportsRoute.player(id: p.id, name: p.name, leagueKey: game.leagueDef?.key ?? "")) {
                HStack(spacing: 10) {
                    Text(p.jersey).font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(Color.inkSubtle).frame(width: 26, alignment: .trailing)
                    Text(p.name).font(.system(size: 14.5)).foregroundStyle(Color.ink)
                    if p.goals > 0 { ForEach(0..<min(5, p.goals), id: \.self) { _ in Image(systemName: "soccerball").font(.system(size: 10)).foregroundStyle(Color.ink) } }
                    if p.yellowCards > 0 { card(.yellow) }
                    if p.redCards > 0 { card(.red) }
                    if p.substitutedIn { Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.success) }
                    if p.substitutedOut { Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.danger) }
                    Spacer()
                    Text(p.position).font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle)
                }
                .frame(minHeight: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
    private func card(_ color: Color) -> some View { RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 8, height: 11) }
}

struct SportsPlayersTab: View {
    let game: SportsGame
    let detail: SportsMatchDetail
    @State private var side = SportsTeamSide.home

    var body: some View {
        Picker("Team", selection: $side) { Text(game.home.shortName).tag(SportsTeamSide.home); Text(game.away.shortName).tag(SportsTeamSide.away) }
            .pickerStyle(.segmented).padding(.horizontal, Spacing.page)
        let id = side == .home ? game.home.id : game.away.id
        ForEach(detail.playerStats.filter { $0.teamID == id && !$0.rows.isEmpty }) { table in
            SportsBlock(title: table.name.isEmpty ? "Players" : table.name, note: table.note.nilIfEmpty, padded: false) {
                SportsNumbersTable(labels: table.labels, rows: table.rows.map { line in
                    .init(id: line.id, name: line.player.name, values: line.values,
                          route: .player(id: line.player.id, name: line.player.name, leagueKey: game.leagueDef?.key ?? ""))
                })
            }
        }
        let pairs = detail.partnerships.filter { $0.teamID == id }
        if !pairs.isEmpty { SportsPartnershipsBlock(pairs: pairs) }
    }
}

/// Names stay put on the left while the numbers scroll.
struct SportsNumbersTable: View {
    struct Row: Identifiable { var id: String; var name: String; var values: [String]; var route: SportsRoute? = nil }
    let labels: [String]
    let rows: [Row]
    var nameWidth: CGFloat = 132

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(" ").font(.system(size: 11)).frame(height: 24)
                ForEach(rows) { row in
                    let name = Text(row.name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).frame(width: nameWidth, height: 34, alignment: .leading)
                    if let route = row.route { NavigationLink(value: route) { name }.buttonStyle(.plain) } else { name }
                }
            }
            .padding(.leading, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    line(labels).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.inkSubtle).frame(height: 24)
                    ForEach(rows) { row in line(row.values).font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.inkMuted).frame(height: 34) }
                }
                .padding(.trailing, 14)
            }
        }
    }

    private func line(_ values: [String]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                let wide = rows.contains { i < $0.values.count && $0.values[i].count > 5 }
                Text(v).lineLimit(1).frame(width: wide ? 62 : 46)
            }
        }
    }
}
