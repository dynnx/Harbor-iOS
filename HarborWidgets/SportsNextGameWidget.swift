import SwiftUI
import UIKit
import WidgetKit

// "Next game": the soonest game of any team followed in Harbor, with a countdown, or the score while it's on.

struct NextGameEntry: TimelineEntry {
    struct Side {
        var name: String
        var abbr: String
        var color: String
        var logo: UIImage?
        var score: String
    }

    let date: Date
    var start: Date?
    var league: String = ""
    /// "pre", "in" or "post".
    var state: String = "pre"
    var detail: String = ""
    var home: Side?
    var away: Side?
    /// The followed team's side: true when it plays at home.
    var followedIsHome = true
    var problem: Problem?

    enum Problem { case noTeams, noGames, offline }

    var followed: Side? { followedIsHome ? home : away }
    var opponent: Side? { followedIsHome ? away : home }

    static let sample = NextGameEntry(date: .now, start: .now.addingTimeInterval(2 * 86400 + 3 * 3600), league: "NFL",
                                      home: .init(name: "Green Bay Packers", abbr: "GB", color: "204e32", logo: nil, score: ""),
                                      away: .init(name: "Miami Dolphins", abbr: "MIA", color: "008e97", logo: nil, score: ""))
}

struct NextGameProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextGameEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (NextGameEntry) -> Void) {
        if context.isPreview { completion(.sample); return }
        Task { completion(await Self.load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextGameEntry>) -> Void) {
        Task {
            let entry = await Self.load()
            // Every few minutes while it's on, at kick-off when it's close, else twice an hour; iOS may stretch these.
            let next: Date
            if entry.state == "in" { next = .now.addingTimeInterval(5 * 60) }
            else if let start = entry.start, start.timeIntervalSinceNow < 30 * 60, start > .now { next = start.addingTimeInterval(60) }
            else { next = .now.addingTimeInterval(30 * 60) }
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    /// The followed teams' schedules, soonest unfinished game first.
    static func load() async -> NextGameEntry {
        guard let teams = SportsWidgetVault.load(), !teams.isEmpty else { return NextGameEntry(date: .now, problem: .noTeams) }
        var best: (team: SportsWidgetTeam, event: [String: Any], start: Date)?
        var reached = false
        await withTaskGroup(of: (SportsWidgetTeam, [[String: Any]]?).self) { group in
            for team in teams.prefix(8) {
                group.addTask { (team, await schedule(team)) }
            }
            for await (team, events) in group {
                guard let events else { continue }
                reached = true
                for event in events {
                    guard let start = (event["date"] as? String).flatMap(SportsWidgetDates.parse) else { continue }
                    let state = status(event)["state"] as? String ?? "pre"
                    // A finished game drops off; one under way stays until it ends.
                    guard state == "in" || (state == "pre" && start > .now.addingTimeInterval(-6 * 3600)) else { continue }
                    if best == nil || start < best!.start || (state == "in" && status(best!.event)["state"] as? String != "in") {
                        best = (team, event, start)
                    }
                }
            }
        }
        guard reached else { return NextGameEntry(date: .now, problem: .offline) }
        guard let best else { return NextGameEntry(date: .now, problem: .noGames) }
        let competition = (best.event["competitions"] as? [[String: Any]])?.first ?? [:]
        var entry = NextGameEntry(date: .now, start: best.start, league: best.team.league)
        let st = status(best.event)
        entry.state = st["state"] as? String ?? "pre"
        entry.detail = st["shortDetail"] as? String ?? ""
        for side in competition["competitors"] as? [[String: Any]] ?? [] {
            let team = side["team"] as? [String: Any] ?? [:]
            let logo = ((team["logos"] as? [[String: Any]])?.first?["href"] as? String) ?? (team["logo"] as? String) ?? ""
            let score = (side["score"] as? [String: Any])?["displayValue"] as? String ?? (side["score"] as? String) ?? ""
            let made = NextGameEntry.Side(name: team["displayName"] as? String ?? "", abbr: team["abbreviation"] as? String ?? "",
                                          color: team["color"] as? String ?? "", logo: await image(logo), score: score)
            if side["homeAway"] as? String == "home" {
                entry.home = made
                entry.followedIsHome = (team["id"] as? String) == best.team.id
            } else {
                entry.away = made
            }
        }
        return entry
    }

    private static func status(_ event: [String: Any]) -> [String: Any] {
        let competition = (event["competitions"] as? [[String: Any]])?.first
        return ((competition?["status"] as? [String: Any])?["type"] as? [String: Any]) ?? [:]
    }

    private static func schedule(_ team: SportsWidgetTeam) async -> [[String: Any]]? {
        guard let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(team.path)/teams/\(team.id)/schedule"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["events"] as? [[String: Any]] ?? []
    }

    /// Small logos, since a widget has little memory to spare: ESPN's resizer, else the full-size file.
    private static func image(_ address: String) async -> UIImage? {
        guard !address.isEmpty, let full = URL(string: address) else { return nil }
        var candidates = [full]
        if let path = full.path.removingPercentEncoding, full.host?.hasSuffix("espncdn.com") == true,
           let small = URL(string: "https://a.espncdn.com/combiner/i?img=\(path)&w=120&h=120") {
            candidates.insert(small, at: 0)
        }
        for url in candidates {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else { continue }
            return image.preparingThumbnail(of: CGSize(width: 120, height: 120)) ?? image
        }
        return nil
    }
}

struct SportsNextGameWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HarborNextGame", provider: NextGameProvider()) { entry in
            NextGameView(entry: entry)
        }
        .configurationDisplayName("Next game")
        .description("The next game of the teams you follow in Harbor, with a countdown and the live score.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct NextGameView: View {
    let entry: NextGameEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let problem = entry.problem {
                message(problem)
            } else {
                switch family {
                case .accessoryInline: inline
                case .accessoryRectangular: rectangular
                case .systemMedium: medium
                default: small
                }
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [WidgetPalette.team(entry.followed?.color ?? "").opacity(0.35), WidgetPalette.canvas],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .widgetURL(URL(string: "harbor://sports"))
    }

    private func message(_ problem: NextGameEntry.Problem) -> some View {
        let text = switch problem {
        case .noTeams: "Follow a team in Harbor's Sports tab to see its next game here."
        case .noGames: "No games coming up for the teams you follow."
        case .offline: "Can't reach the scores service right now."
        }
        return VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "sportscourt.fill").foregroundStyle(WidgetPalette.gold)
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(WidgetPalette.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var isLive: Bool { entry.state == "in" }

    @ViewBuilder
    private func logo(_ side: NextGameEntry.Side?, size: CGFloat) -> some View {
        if let image = side?.logo {
            Image(uiImage: image).resizable().scaledToFit().frame(width: size, height: size)
        } else {
            TeamBadge(abbr: side?.abbr ?? "?", color: side?.color ?? "", size: size)
        }
    }

    /// "Sat 1:00 PM" for this week, "Dec 28" after.
    private func when(_ date: Date) -> String {
        date.timeIntervalSinceNow < 6 * 86400
            ? date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private var status: some View {
        Group {
            if isLive {
                HStack(spacing: 4) {
                    Circle().fill(WidgetPalette.live).frame(width: 6, height: 6)
                    Text(entry.detail).lineLimit(1)
                }
                .foregroundStyle(WidgetPalette.live)
            } else if let start = entry.start {
                if start > .now {
                    Text(start, style: .relative).foregroundStyle(WidgetPalette.gold)
                } else {
                    Text("Starting").foregroundStyle(WidgetPalette.gold)
                }
            }
        }
        .font(.system(size: 13, weight: .semibold))
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: -8) {
                logo(entry.followed, size: 40)
                logo(entry.opponent, size: 40)
            }
            Spacer(minLength: 0)
            Text(entry.followedIsHome ? "vs \(entry.opponent?.abbr ?? "")" : "@ \(entry.opponent?.abbr ?? "")")
                .font(.system(size: 17, weight: .bold)).foregroundStyle(WidgetPalette.ink)
            if isLive {
                Text("\(entry.followed?.score ?? "")–\(entry.opponent?.score ?? "")").font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(WidgetPalette.ink)
            } else if let start = entry.start {
                Text(when(start)).font(.system(size: 12.5)).foregroundStyle(WidgetPalette.muted)
            }
            status
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(spacing: 12) {
            side(entry.away)
            VStack(spacing: 4) {
                Text(entry.league).font(.system(size: 11, weight: .bold)).foregroundStyle(WidgetPalette.muted)
                if isLive {
                    Text("\(entry.away?.score ?? "") – \(entry.home?.score ?? "")").font(.system(size: 28, weight: .heavy, design: .rounded)).foregroundStyle(WidgetPalette.ink)
                } else if let start = entry.start {
                    Text(when(start)).font(.system(size: 14, weight: .semibold)).foregroundStyle(WidgetPalette.ink).multilineTextAlignment(.center)
                }
                status.multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            side(entry.home)
        }
    }

    private func side(_ s: NextGameEntry.Side?) -> some View {
        VStack(spacing: 6) {
            logo(s, size: 52)
            Text(s?.abbr ?? "").font(.system(size: 14, weight: .bold)).foregroundStyle(WidgetPalette.ink)
        }
        .frame(width: 80)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(entry.away?.abbr ?? "") @ \(entry.home?.abbr ?? "")").font(.system(size: 15, weight: .bold))
            if isLive {
                Text("\(entry.away?.score ?? "")–\(entry.home?.score ?? "") · \(entry.detail)").font(.system(size: 13))
            } else if let start = entry.start {
                Text(when(start)).font(.system(size: 13))
                if start > .now { Text(start, style: .relative).font(.system(size: 13)) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Group {
            if isLive {
                Text("\(entry.away?.abbr ?? "") \(entry.away?.score ?? "")–\(entry.home?.score ?? "") \(entry.home?.abbr ?? "")")
            } else if let start = entry.start {
                Text("\(entry.followed?.abbr ?? "") \(entry.followedIsHome ? "vs" : "@") \(entry.opponent?.abbr ?? "") · \(when(start))")
            }
        }
    }
}
