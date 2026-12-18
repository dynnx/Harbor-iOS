import SwiftUI

/// Past results stay behind a tap while scores are hidden.
struct SportsResultsGate<Content: View>: View {
    let key: String
    let title: String
    @ViewBuilder var content: () -> Content

    init(game: SportsGame, title: String, @ViewBuilder content: @escaping () -> Content) { self.init(key: game.uid, title: title, content: content) }
    init(key: String, title: String, @ViewBuilder content: @escaping () -> Content) { self.key = key; self.title = title; self.content = content }

    var body: some View {
        let settings = SportsSettings.shared
        if !settings.hidesScores || settings.revealed.contains(key) {
            content()
        } else {
            SportsBlock(title: title, note: "Past results are hidden along with scores.") {
                Button("Show results") { _ = withAnimation { settings.revealed.insert(key) } }.buttonStyle(GlassPillStyle())
            }
        }
    }
}

/// Scores by set, quarter, inning or innings under the main score.
struct SportsScoreBreakdown: View {
    let game: SportsGame

    private static let drawn: Set<String> = ["tennis", "volleyball", "badminton", "tabletennis", "pickleball", "baseball", "softball", "basketball", "football", "hockey", "lacrosse", "aussie", "netball", "fieldhockey"]
    private var sides: [SportsSide] { [game.home, game.away] }
    private var isSets: Bool { SportsLeagueCatalog.setSports.contains(game.group) }
    private var count: Int { max(game.home.periods.map(\.period).max() ?? 0, game.away.periods.map(\.period).max() ?? 0) }
    private var isBaseball: Bool { game.group == "baseball" || game.group == "softball" }
    /// Runs, hits, errors.
    private var showsHits: Bool { isBaseball && sides.allSatisfy { $0.periods.contains { $0.hits != nil } } }
    private var showsPoints: Bool { game.isLive && sides.contains { $0.currentPoint != nil } }

    var body: some View {
        if game.state == .pre { EmptyView() }
        else if game.group == "cricket" { cricket }
        else if Self.drawn.contains(game.group), count > (isSets ? 0 : 1) {
            VStack(spacing: 6) {
                if isSets { Text(SportsLeagueCatalog.scoreMetric(game.group)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.inkSubtle) }
                ViewThatFits(in: .horizontal) { grid; ScrollView(.horizontal, showsIndicators: false) { grid } }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
        }
    }

    private var grid: some View {
        Grid(horizontalSpacing: count > 7 ? 9 : 14, verticalSpacing: 6) {
            GridRow {
                Text("")
                ForEach(1...count, id: \.self) { Text(SportsLeagueCatalog.periodLabel(game.group, $0)) }
                if showsPoints { Text("Now") }
                Text(isBaseball ? "R" : "T")
                if showsHits { Text("H"); Text("E") }
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.inkSubtle)
            ForEach(Array(sides.enumerated()), id: \.offset) { _, side in
                GridRow {
                    HStack(spacing: 5) {
                        Text(side.shortName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        if game.isLive, side.serving == true { Circle().fill(Color.accent).frame(width: 6, height: 6) }
                    }
                    .gridColumnAlignment(.leading)
                    ForEach(1...count, id: \.self) { i in cell(side.periods.first { $0.period == i }) }
                    if showsPoints { Text(side.currentPoint ?? "–").fontWeight(.semibold).foregroundStyle(Color.accent) }
                    Text(side.score).fontWeight(.sportsBold)
                    if showsHits {
                        Text("\(side.periods.compactMap(\.hits).reduce(0, +))").foregroundStyle(Color.inkMuted)
                        Text("\(side.periods.compactMap(\.errors).reduce(0, +))").foregroundStyle(Color.inkMuted)
                    }
                }
                .font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.ink)
            }
        }
    }

    private func cell(_ period: SportsPeriodScore?) -> some View {
        HStack(alignment: .top, spacing: 1) {
            Text(period?.value ?? "–").fontWeight(isSets && period?.winner == true ? .sportsBold : .regular)
                .foregroundStyle(isSets && period?.winner == false ? Color.inkMuted : Color.ink)
            if let tiebreak = period?.tiebreak { Text(tiebreak).font(.system(size: 9)).foregroundStyle(Color.inkMuted) }
        }
    }

    @ViewBuilder
    private var cricket: some View {
        let lines = sides.flatMap { side in side.periods.filter { $0.value != "0" }.map { (side: side, period: $0) } }.sorted { $0.period.period < $1.period.period }
        if !lines.isEmpty {
            VStack(spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack {
                        Text(line.side.name).lineLimit(1)
                        if lines.count > 2 { Text("Innings \(line.period.period)").foregroundStyle(Color.inkSubtle) }
                        Spacer(minLength: 12)
                        Text(line.period.value).fontWeight(.semibold).monospacedDigit().multilineTextAlignment(.trailing)
                    }
                    .font(.system(size: 13)).foregroundStyle(Color.ink)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }

    private var spoken: String {
        sides.map { side in
            let parts = side.periods.map { p in "\(SportsLeagueCatalog.periodLabel(game.group, p.period)) \(p.value)\(p.tiebreak.map { ", tie-break \($0)" } ?? "")" }
            let now = showsPoints ? ", now \(side.currentPoint ?? "0")\(side.serving == true ? ", serving" : "")" : ""
            return "\(side.name): \(parts.joined(separator: ", "))\(now), total \(side.score)"
        }
        .joined(separator: ". ")
    }
}

/// The plays that changed the win chance most. A tap moves the line's marker there.
struct SportsSwingList: View {
    let game: SportsGame
    let swings: [SportsSwing]
    @Binding var marker: Int?

    var body: some View {
        if !swings.isEmpty {
            let style = SportsDrawStyle.app(game)
            Text("Biggest swings").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkMuted).padding(.top, 2).accessibilityAddTraits(.isHeader)
            ForEach(swings) { swing in
                let side: SportsTeamSide = swing.change > 0 ? .home : .away
                let on = marker == swing.index
                Button { Haptics.select(); marker = on ? nil : swing.index } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text("+\(Int((abs(swing.change) * 100).rounded()))%").font(.system(size: 13, weight: .sportsBold)).monospacedDigit().foregroundStyle(style.color(side)).frame(width: 44, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(side == .home ? game.home.shortName : game.away.shortName) · \(swing.play.time)").font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
                            Text(swing.play.text).font(.system(size: 13)).foregroundStyle(on ? Color.ink : Color.inkMuted).lineLimit(on ? nil : 2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows this moment on the line")
            }
        }
    }
}

/// How these two have done against each other. Read only when the tab opens.
struct SportsMeetingsTab: View {
    let game: SportsGame
    @State private var meetings: SportsMeetings?
    @State private var failed = false

    var body: some View {
        SportsResultsGate(game: game, title: "Meetings") {
            if let m = meetings, !m.games.isEmpty {
                let style = SportsDrawStyle.app(game)
                SportsBlock(title: "Meetings", note: "The \(m.games.count == 1 ? "last meeting" : "last \(m.games.count) meetings"), from this season and the two before.") {
                    HStack(alignment: .top) {
                        tally("\(m.homeWins)", game.home.shortName, style.color(.home))
                        if m.draws > 0 { tally("\(m.draws)", m.draws == 1 ? "Draw" : "Draws", Color.inkMuted) }
                        tally("\(m.awayWins)", game.away.shortName, style.color(.away))
                    }
                    GeometryReader { geo in
                        let total = CGFloat(max(1, m.games.count))
                        HStack(spacing: 2) {
                            if m.homeWins > 0 { style.color(.home).frame(width: max(0, geo.size.width * CGFloat(m.homeWins) / total - 2)) }
                            if m.draws > 0 { Color.inkSubtle.frame(width: max(0, geo.size.width * CGFloat(m.draws) / total - 2)) }
                            if m.awayWins > 0 { style.color(.away) }
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 7).accessibilityHidden(true)
                    HStack { Text("\(m.homeScored)"); Spacer(); Text(SportsLeagueCatalog.scoreMetric(game.group)).foregroundStyle(Color.inkSubtle); Spacer(); Text("\(m.awayScored)") }
                        .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Color.ink)
                        .accessibilityElement(children: .combine)
                }
                SportsGameList(games: Array(m.games.prefix(10)))
            } else if meetings != nil {
                EmptyStateView(symbol: "person.2", title: "No recent meetings", message: "They haven't played each other this season or in the two before.").frame(minHeight: 240)
            } else if failed {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load the meetings", message: "Check your connection and try again.", actionTitle: "Try again") { Task { await load() } }.frame(minHeight: 240)
            } else {
                ForEach(0..<2, id: \.self) { _ in Skeleton().frame(height: 130).padding(.horizontal, Spacing.page) }
            }
        }
        .task { if meetings == nil { await load() } }
    }

    private func load() async {
        failed = false
        do { meetings = try await SportsESPNClient.shared.meetings(for: game) } catch { if !Task.isCancelled { failed = true } }
    }

    private func tally(_ value: String, _ name: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 28, weight: .sportsHeavy)).monospacedDigit().foregroundStyle(Color.ink)
            HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(name).lineLimit(1) }.font(.system(size: 12.5)).foregroundStyle(Color.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct SportsPartnershipsBlock: View {
    let pairs: [SportsPartnership]
    var body: some View {
        SportsBlock(title: "Partnerships") {
            ForEach(pairs) { p in
                HStack(alignment: .top, spacing: 10) {
                    Text(p.wicket).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle).frame(width: 34, alignment: .leading)
                    Text("\(p.first), \(p.second)").font(.system(size: 13.5)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(p.runs).font(.system(size: 14, weight: .sportsBold)).monospacedDigit().foregroundStyle(Color.ink)
                        Text("\(p.overs) ov").font(.system(size: 11)).foregroundStyle(Color.inkSubtle)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(p.wicket) wicket, \(p.runs) runs in \(p.overs) overs. \(p.first), \(p.second)")
            }
        }
    }
}

/// Percentages from a public prediction market. Names and numbers only: there is nothing to tap.
struct SportsMarketOddsBlock: View {
    let game: SportsGame
    @State private var markets: [SportsMarketOdds]?

    var body: some View {
        Group {
            if let markets, !markets.isEmpty {
                SportsBlock(title: "Prediction market", note: "What people on Polymarket expect. Not a forecast by Harbor, and for information only.") {
                    ForEach(markets) { market in
                        if markets.count > 1 { Text(market.question).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.inkMuted) }
                        ForEach(market.outcomes, id: \.name) { outcome in
                            VStack(spacing: 5) {
                                HStack { Text(outcome.name); Spacer(); Text("\(Int((outcome.chance * 100).rounded()))%").fontWeight(.sportsBold).monospacedDigit() }.font(.system(size: 14)).foregroundStyle(Color.ink)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) { Capsule().fill(Color.elevated); Capsule().fill(Color.accent).frame(width: geo.size.width * outcome.chance) }
                                }
                                .frame(height: 5).accessibilityHidden(true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else { Color.clear.frame(height: 0) }
        }
        .task {
            while !Task.isCancelled {
                if let fresh = try? await SportsMarketOdds.load(game) { markets = fresh }
                guard game.isLive else { return }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

/// The services that carry a game, each opening its own site.
struct SportsWhereToWatchBlock: View {
    let game: SportsGame

    var body: some View {
        let providers = SportsWatchFinder.providers(for: game).filter { $0.url != nil }
        if !providers.isEmpty, game.state != .post {
            SportsBlock(title: "Where to watch", note: "Opens the service itself. Most need an account, and rights differ by country.") {
                ForEach(providers) { p in
                    Link(destination: p.url!) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Color.ink)
                                Text(p.listed ? "Listed for this game" : "Usually carries \(game.leagueDef?.name ?? "this league"), check first").font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// For leagues that publish a schedule and nothing else.
struct SportsScheduleOnlyInfo: View {
    let game: SportsGame

    var body: some View {
        let boxing = game.league == "BOXING"
        let rows: [(String, String)] = [
            ("Event", game.away.name.isEmpty ? "" : game.context?.name ?? ""),
            ("Starts", game.start.map { game.timeSet ? $0.formatted(date: .abbreviated, time: .shortened) : "\($0.formatted(date: .complete, time: .omitted)), time not published" } ?? ""),
            ("Venue", game.context?.venue ?? ""), (boxing ? "Promoter" : "Round", boxing ? game.context?.draw ?? "" : game.context?.round ?? ""),
        ].filter { !$0.1.isEmpty }
        SportsBlock(title: boxing || game.group == "combat" ? "About this event" : "About this game",
                    note: "This league comes with a schedule and final scores. Live scores, line-ups and numbers aren't published for free.") {
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .top) { Text(row.0).foregroundStyle(Color.inkMuted); Spacer(minLength: 16); Text(row.1).foregroundStyle(Color.ink).multilineTextAlignment(.trailing) }
                    .font(.system(size: 14)).accessibilityElement(children: .combine)
            }
        }
        SportsWhereToWatchBlock(game: game)
    }
}
