import SwiftUI

/// Starters drawn where they line up, one team at a time. Soccer has its own drawing with both teams.
struct SportsFieldLineupBlock: View {
    let game: SportsGame
    let detail: SportsMatchDetail
    @State private var side = SportsTeamSide.home

    private func spots(_ side: SportsTeamSide) -> [SportsLineupSpot] {
        let roster = side == .home ? detail.homeRoster : detail.awayRoster
        return game.group == "baseball" ? SportsLineupSpots.defense(roster) : SportsLineupSpots.spots(game.group, roster: roster)
    }

    var body: some View {
        let home = spots(.home), away = spots(.away)
        if !home.isEmpty || !away.isEmpty {
            let shown = home.isEmpty ? SportsTeamSide.away : away.isEmpty ? .home : side
            let roster = shown == .home ? detail.homeRoster : detail.awayRoster
            SportsBlock(title: game.group == "baseball" ? "In the field" : "Starting line-up", note: "Where they line up, not live tracking.") {
                if !home.isEmpty, !away.isEmpty { SportsSidePicker(game: game, side: $side) }
                SportsSpotDrawing(group: game.group, spots: shown == .home ? home : away, tint: SportsTint(game)[shown], leagueKey: game.leagueDef?.key ?? "")
            }
            let order = SportsLineupSpots.batting(roster)
            if order.count == 9 {
                SportsBlock(title: "Batting order", note: shown == .home ? game.home.name : game.away.name) {
                    ForEach(Array(order.enumerated()), id: \.offset) { i, p in
                        NavigationLink(value: SportsRoute.player(id: p.id, name: p.name, leagueKey: game.leagueDef?.key ?? "")) {
                            HStack(spacing: 12) {
                                Text("\(i + 1)").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(Color.inkSubtle).frame(width: 18)
                                SportsLogo(url: URL(string: p.image), name: p.name, size: 28, portrait: true)
                                Text(p.name).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                Spacer()
                                Text(p.position).font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle)
                            }
                            .frame(minHeight: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct SportsSidePicker: View {
    let game: SportsGame
    @Binding var side: SportsTeamSide
    var body: some View {
        Picker("Team", selection: $side) { Text(game.home.shortName).tag(SportsTeamSide.home); Text(game.away.shortName).tag(SportsTeamSide.away) }.pickerStyle(.segmented)
    }
}

/// American football's offence and defence from the team's depth chart, read when the tab opens.
struct SportsDepthBlock: View {
    let game: SportsGame
    @State private var side = SportsTeamSide.home
    @State private var defense = false
    @State private var charts: [SportsTeamSide: (offense: [SportsLineupSpot], defense: [SportsLineupSpot], season: Int?)] = [:]
    @State private var failed: Set<SportsTeamSide> = []

    static func offers(_ game: SportsGame) -> Bool { game.leagueDef?.path == "football/nfl" && !game.home.id.isEmpty }

    var body: some View {
        SportsBlock(title: defense ? "Defence" : "Offence", note: "From the team's current depth chart. The line-up on the day can differ.") {
            SportsSidePicker(game: game, side: $side)
            Picker("Unit", selection: $defense) { Text("Offence").tag(false); Text("Defence").tag(true) }.pickerStyle(.segmented)
            let chart = charts[side], spots = defense ? chart?.defense : chart?.offense
            if let spots, !spots.isEmpty {
                SportsSpotDrawing(group: "football", spots: spots, tint: SportsTint(game)[side], leagueKey: game.leagueDef?.key ?? "")
            } else if chart != nil || failed.contains(side) {
                Text(failed.contains(side) ? "The depth chart didn't load." : "This team has no depth chart right now.").font(.system(size: 13.5)).foregroundStyle(Color.inkMuted)
                if failed.contains(side) { Button("Try again") { failed.remove(side) }.buttonStyle(GlassPillStyle()) }
            } else { Skeleton().aspectRatio(0.95, contentMode: .fit) }
        }
        .task(id: "\(side)|\(failed.contains(side))") {
            guard charts[side] == nil, !failed.contains(side), let league = game.leagueDef else { return }
            let id = side == .home ? game.home.id : game.away.id
            do { charts[side] = try await SportsESPNClient.shared.depthChart(teamID: id, league: league) } catch { if !Task.isCancelled { failed.insert(side) } }
        }
    }
}

/// A ground with players on it. Tapping one opens their page.
struct SportsSpotDrawing: View {
    let group: String
    let spots: [SportsLineupSpot]
    let tint: SportsRGB
    let leagueKey: String

    private var aspect: CGFloat { switch group { case "football": 0.95; case "baseball": 1.02; case "rugby": 0.86; default: 0.98 } }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                SportsHalfGround(group: group)
                ForEach(spots) { spot in
                    marker(spot, width: geo.size.width * (group == "football" || group == "rugby" ? 0.15 : 0.22))
                        .position(x: spot.x * geo.size.width, y: spot.y * geo.size.height)
                }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .dynamicTypeSize(.large)
    }

    @ViewBuilder
    private func marker(_ spot: SportsLineupSpot, width: CGFloat) -> some View {
        let name = spot.player.map { $0.name.split(separator: " ").last.map(String.init) ?? $0.name } ?? ""
        let cell = VStack(spacing: 2) {
            Text(spot.label).font(.system(size: 10, weight: .bold)).foregroundStyle(tint.ink).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 27, height: 27).background(tint.color, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.55)))
            Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75).shadow(color: .black.opacity(0.8), radius: 2)
        }
        .frame(width: width).frame(minHeight: 44).contentShape(Rectangle())
        if let player = spot.player, !player.id.isEmpty {
            NavigationLink(value: SportsRoute.player(id: player.id, name: player.name, leagueKey: leagueKey)) { cell }
                .buttonStyle(.plain).accessibilityLabel("\(spot.label), \(player.name)")
        } else { cell.opacity(0.5).accessibilityLabel("\(spot.label), not listed") }
    }
}

/// The team's own half with its end at the bottom; for baseball the whole field with home plate at the bottom.
private struct SportsHalfGround: View {
    let group: String

    private var base: Color {
        switch group {
        case "basketball": Color(.sRGB, red: 0.20, green: 0.145, blue: 0.10)
        case "hockey": Color(.sRGB, red: 0.10, green: 0.145, blue: 0.195)
        default: Color(.sRGB, red: 0.085, green: 0.175, blue: 0.125)
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
            let line = GraphicsContext.Shading.color(.white.opacity(0.26))
            func across(_ y: CGFloat, _ width: CGFloat = 1, _ shade: GraphicsContext.Shading? = nil) {
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y * h)); $0.addLine(to: CGPoint(x: w, y: y * h)) }, with: shade ?? line, lineWidth: width)
            }
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                ctx.stroke(Path(ellipseIn: CGRect(x: x * w - r * w, y: y * h - r * w, width: 2 * r * w, height: 2 * r * w)), with: line, lineWidth: 1)
            }
            switch group {
            case "basketball":
                ctx.stroke(Path(CGRect(x: 0.34 * w, y: 0.62 * h, width: 0.32 * w, height: 0.38 * h)), with: line, lineWidth: 1)
                circle(0.5, 0.62, 0.12); circle(0.5, 0, 0.12); circle(0.5, 0.92, 0.018)
                ctx.stroke(Path { p in
                    p.move(to: CGPoint(x: 0.06 * w, y: h)); p.addLine(to: CGPoint(x: 0.06 * w, y: 0.72 * h))
                    p.addQuadCurve(to: CGPoint(x: 0.94 * w, y: 0.72 * h), control: CGPoint(x: 0.5 * w, y: 0.14 * h)); p.addLine(to: CGPoint(x: 0.94 * w, y: h))
                }, with: line, lineWidth: 1)
            case "hockey":
                across(0.004, 3, .color(.red.opacity(0.55))); across(0.26, 3, .color(.blue.opacity(0.6))); across(0.90, 1.5, .color(.red.opacity(0.45)))
                circle(0.5, 0, 0.17); circle(0.24, 0.70, 0.15); circle(0.76, 0.70, 0.15)
                ctx.fill(Path { $0.addArc(center: CGPoint(x: 0.5 * w, y: 0.90 * h), radius: 0.08 * w, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false) }, with: .color(.blue.opacity(0.28)))
            case "football":
                for i in 0...10 { across(CGFloat(i) / 10) }
                across(0.47, 2.5, .color(.yellow.opacity(0.55)))
                for i in 0..<40 { for x in [0.38, 0.62] as [CGFloat] {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x * w - 3, y: CGFloat(i) / 40 * h)); $0.addLine(to: CGPoint(x: x * w + 3, y: CGFloat(i) / 40 * h)) }, with: line, lineWidth: 0.8)
                } }
            case "rugby":
                across(0.004, 2); across(0.20); across(0.56); across(0.95, 2)
            case "lacrosse":
                across(0.004, 2); across(0.36); circle(0.5, 0.86, 0.09)
            case "baseball":
                let home = CGPoint(x: 0.5 * w, y: 0.86 * h), reach = 0.25 * w
                let bases = [home, CGPoint(x: home.x + reach, y: home.y - reach), CGPoint(x: home.x, y: home.y - 2 * reach), CGPoint(x: home.x - reach, y: home.y - reach)]
                func wedge(_ r: CGFloat) -> Path {
                    Path { p in p.move(to: home); p.addArc(center: home, radius: r, startAngle: .degrees(-135), endAngle: .degrees(-45), clockwise: false); p.closeSubpath() }
                }
                ctx.fill(wedge(0.74 * w), with: .color(.white.opacity(0.05)))
                ctx.stroke(wedge(0.74 * w), with: line, lineWidth: 1)
                ctx.fill(wedge(0.50 * w), with: .color(Color(.sRGB, red: 0.42, green: 0.28, blue: 0.18).opacity(0.5)))
                let infield = Path { $0.addLines(bases); $0.closeSubpath() }
                ctx.fill(infield, with: .color(Color(.sRGB, red: 0.085, green: 0.2, blue: 0.14)))
                ctx.stroke(infield, with: line, lineWidth: 1)
                for b in bases { ctx.fill(Path(CGRect(x: b.x - 3, y: b.y - 3, width: 6, height: 6)), with: .color(.white.opacity(0.85))) }
            default: across(0.004, 2)
            }
        }
        .accessibilityHidden(true)
    }
}
