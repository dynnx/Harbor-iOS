import SwiftUI

/// MLB pitch by pitch and NHL play by play from the leagues' own feeds (Core/Sports/SportsLeagueFeeds.swift).
/// Shows nothing at all when the feed has no answer, so the ESPN page above stays as it was.
struct SportsLeagueFeedSection: View {
    let game: SportsGame
    @State private var feed: SportsLeagueFeedDetail?

    var body: some View {
        // A stack, not a Group: a task on a Group with nothing in it never runs, so the feed would never be asked for.
        VStack(alignment: .leading, spacing: 0) {
            if let feed {
                if !feed.atBats.isEmpty { SportsPitchBlock(game: game, atBats: feed.atBats, source: feed.source) }
                if !feed.hockey.isEmpty { SportsHockeyBlock(game: game, events: feed.hockey, feed: feed) }
            }
        }
        .task(id: "\(game.uid)|\(game.state)") {
            guard SportsLeagueFeeds.offers(game) else { return }
            while !Task.isCancelled {
                if let fresh = await SportsLeagueFeeds.detail(for: game) { feed = fresh }
                guard game.isLive else { return }
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }
}

// MARK: - Baseball

private struct SportsPitchBlock: View {
    let game: SportsGame
    let atBats: [SportsAtBat]
    let source: String
    @State private var open: Int?
    @State private var all = false

    var body: some View {
        let ordered = Array(atBats.reversed())
        let shown = all ? ordered : Array(ordered.prefix(12))
        SportsBlock(title: "Pitch by pitch", note: "From MLB's own feed. Newest first; tap a plate appearance for each pitch.", padded: false) {
            VStack(spacing: 0) {
                ForEach(shown) { bat in
                    Button { withAnimation(.harbor()) { open = open == bat.id ? nil : bat.id } } label: { row(bat) }.buttonStyle(.plain)
                    if open == bat.id { pitches(bat) }
                    Divider().overlay(Color.edgeSoft)
                }
                if !all, ordered.count > shown.count {
                    Button("Show all \(ordered.count)") { all = true }.font(.system(size: 13.5, weight: .semibold)).tint(Color.accent).frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }

    private func row(_ bat: SportsAtBat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(bat.inningLabel).font(.system(size: 11.5, weight: .sportsBold)).foregroundStyle(Color.inkSubtle)
                Text("\(bat.batter) vs \(bat.pitcher)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 6)
                if bat.scoring { Text("\(bat.awayScore)–\(bat.homeScore)").font(.system(size: 12, weight: .sportsBold)).foregroundStyle(Color.accent) }
            }
            Text(bat.event).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(bat.scoring ? Color.accent : Color.ink)
            if !bat.text.isEmpty { Text(bat.text).font(.system(size: 12.5)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, Spacing.page).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    @ViewBuilder
    private func pitches(_ bat: SportsAtBat) -> some View {
        if bat.pitches.isEmpty {
            Text("No pitches recorded.").font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle).padding(.horizontal, Spacing.page).padding(.bottom, 10)
        } else {
            HStack(alignment: .top, spacing: 14) {
                SportsStrikeZone(pitches: bat.pitches).frame(width: 130, height: 150)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(bat.pitches) { p in
                        HStack(spacing: 6) {
                            Text("\(p.number)").font(.system(size: 11, weight: .sportsBold)).foregroundStyle(.white).frame(width: 18, height: 18).background(SportsStrikeZone.color(p), in: Circle())
                            Text([p.speed.map { String(format: "%.0f mph", $0) }, p.type].compactMap { $0 }.joined(separator: " ")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                            Spacer(minLength: 2)
                            Text("\(p.call) \(p.balls)-\(p.strikes)").font(.system(size: 11.5)).foregroundStyle(Color.inkMuted).lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.page).padding(.bottom, 12)
        }
    }
}

/// The plate as the catcher sees it: the strike zone box and where each pitch crossed.
struct SportsStrikeZone: View {
    let pitches: [SportsPitch]

    static func color(_ p: SportsPitch) -> Color { p.inPlay ? Color.accent : p.isStrike ? Color.danger : p.isBall ? Color.inkSubtle : Color.inkMuted }

    var body: some View {
        Canvas { context, size in
            // 5 feet wide, 0.5 to 5 feet up; the plate is 17 inches wide, so the zone box is ±0.708 ft.
            let widthFeet = 3.0, lowFeet = 0.4, highFeet = 4.6
            func point(_ x: Double, _ z: Double) -> CGPoint {
                CGPoint(x: size.width * (x + widthFeet / 2) / widthFeet, y: size.height * (1 - (z - lowFeet) / (highFeet - lowFeet)))
            }
            let top = pitches.first?.zoneTop ?? 3.4, bottom = pitches.first?.zoneBottom ?? 1.6
            let a = point(-0.708, top), b = point(0.708, bottom)
            context.stroke(Path(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)), with: .color(.white.opacity(0.7)), lineWidth: 1.5)
            for p in pitches {
                guard let x = p.x, let z = p.z else { continue }
                let c = point(x, z)
                let dot = Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
                context.fill(dot, with: .color(Self.color(p)))
                context.draw(Text("\(p.number)").font(.system(size: 9, weight: .sportsBold)).foregroundStyle(.white), at: c)
            }
        }
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel("Strike zone with \(pitches.count) pitches")
    }
}

// MARK: - Hockey

private struct SportsHockeyBlock: View {
    let game: SportsGame
    let events: [SportsHockeyEvent]
    let feed: SportsLeagueFeedDetail
    @State private var filter = Filter.key
    @State private var all = false

    enum Filter: String, CaseIterable, Identifiable {
        case key = "Key plays", shots = "Shots", all = "Everything"
        var id: String { rawValue }
        func includes(_ e: SportsHockeyEvent) -> Bool {
            switch self {
            case .key: [.goal, .penalty, .period].contains(e.kind)
            case .shots: [.goal, .shot, .miss, .block].contains(e.kind)
            case .all: true
            }
        }
    }

    var body: some View {
        let list = Array(events.filter(filter.includes).reversed())
        let shown = all ? list : Array(list.prefix(30))
        SportsBlock(title: "Play by play", note: "From the NHL's own feed. Newest first.", padded: false) {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(Filter.allCases) { f in Chip(title: f.rawValue, isSelected: filter == f) { filter = f; all = false } } }
                        .padding(.horizontal, Spacing.page).padding(.bottom, 10)
                }
                ForEach(shown) { e in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(e.periodLabel == "OT" || e.periodLabel == "Shootout" ? e.periodLabel : "P\(e.period)") \(e.clock)")
                            .font(.system(size: 11.5, weight: .sportsBold).monospacedDigit()).foregroundStyle(Color.inkSubtle).frame(width: 64, alignment: .leading)
                        Text(e.text).font(.system(size: 13.5, weight: e.kind == .goal ? .sportsBold : .regular)).foregroundStyle(e.kind == .goal ? Color.accent : Color.ink)
                            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        if let id = e.teamID, id == feed.homeTeamID || id == feed.awayTeamID {
                            Text(id == feed.homeTeamID ? game.home.shortName : game.away.shortName).font(.system(size: 11, weight: .sportsBold)).foregroundStyle(Color.inkMuted)
                        }
                    }
                    .padding(.horizontal, Spacing.page).padding(.vertical, 7)
                    Divider().overlay(Color.edgeSoft)
                }
                if !all, list.count > shown.count {
                    Button("Show all \(list.count)") { all = true }.font(.system(size: 13.5, weight: .semibold)).tint(Color.accent).frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }
}
