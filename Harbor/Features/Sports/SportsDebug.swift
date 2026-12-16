#if DEBUG
import Foundation

/// Opens one sports page at launch, for screenshots.
@MainActor
enum SportsDebug {
    /// `sports:watch:https://www.twitch.tv/lck` opens the esports hub with that stream playing.
    static var video: SportsWebVideo?

    static func open(_ parts: [String], push: @escaping (SportsRoute) -> Void) {
        guard parts.count >= 2 else { return }
        if parts[0] == "watch", let url = URL(string: parts[1...].joined(separator: ":")) {
            video = SportsWebVideo(url: url)
            push(.esportsHub)
            return
        }
        if parts[0] == "skating" { push(.skating); return }
        if parts[0] == "playoffs" { push(.playoffs); return }
        if parts[0] == "snow" { push(.snow); return }
        Task {
            // `sports:esports:hub`, `ranking`, `schedule`, `picker`, `team`, `event` or `match`, then a game: `sports:esports:match:lol`.
            if parts[0] == "esports" {
                let store = SportsEsportsStore.shared, title = parts.count > 2 ? SportsEsportsTitle(rawValue: parts[2]) ?? .valorant : .valorant
                switch parts[1] {
                case "ranking": push(.esportsRanking(title))
                case "schedule": push(.esportsSchedule(title))
                case "picker": push(.esportsPicker(title))
                case "team": await store.loadRanking(title); if let row = store.rankings[title]?.rows.first { push(.esportsTeam(store.filled(row.club))) }
                case "event": await store.loadEvents(title); if let event = store.events[title]?.first(where: \.isOver) { push(.esportsEvent(event)) }
                case "match": await SportsBoardStore.shared.refreshEsports(); await store.loadSeason(title); if let m = store.recent(title).first { push(.esports(m)) }
                case "next": await SportsBoardStore.shared.refreshEsports(); await store.loadSeason(title); if let m = store.live(title).first ?? store.upcoming(title).first { push(.esports(m)) }
                default: push(.esportsHub)
                }
                return
            }
            if parts.count >= 3, let league = SportsLeagueCatalog.league(tag: parts[1]) {
                if parts[0] == "team" { push(.team(SportsTeam(id: parts[2], leagueKey: league.key, group: league.group, name: "Team", abbr: "", logo: ""))) }
                if parts[0] == "player" { push(.player(id: parts[2], name: "Player", leagueKey: league.key)) }
            } else if let league = SportsLeagueCatalog.league(tag: parts[0]) {
                let seed = SportsGame(id: parts[1], league: league.tag, state: .post, detail: "", home: SportsSide(), away: SportsSide())
                if let game = try? await SportsESPNClient.shared.summary(for: seed)?.game { push(.game(game)) }
            }
        }
    }
}
#endif
