import ActivityKit
import Foundation
import Observation
import WidgetKit

/// A followed game's score on the lock screen. With no push server behind Harbor, the score moves while Harbor is
/// open (or playing in the background) and when iOS gives it background time; otherwise it can fall behind, and the
/// lock screen then says so.
@MainActor
@Observable
final class SportsLiveActivities {
    static let shared = SportsLiveActivities()

    private(set) var running: Set<String> = []
    private(set) var failure: String?

    private init() { sync() }

    var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Teams games only, from the day before until it ends.
    func offers(_ game: SportsGame) -> Bool {
        guard !game.isFieldEvent, game.state != .post, game.leagueDef != nil, !game.home.name.isEmpty, !game.away.name.isEmpty else { return false }
        return game.isLive || (game.start.map { $0.timeIntervalSinceNow < 24 * 3600 } ?? false)
    }

    func isOn(_ game: SportsGame) -> Bool { running.contains(game.uid) }

    private func sync() {
        running = Set(Activity<SportsGameAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }.map(\.attributes.gameUID))
    }

    func toggle(_ game: SportsGame) async {
        if let activity = Activity<SportsGameAttributes>.activities.first(where: { $0.attributes.gameUID == game.uid }) {
            await activity.end(nil, dismissalPolicy: .immediate)
            sync()
            return
        }
        guard let def = game.leagueDef else { return }
        let attributes = SportsGameAttributes(
            gameUID: game.uid, eventID: game.id, path: def.path, league: def.name,
            home: .init(name: game.home.name, abbr: game.home.shortName, color: game.home.color),
            away: .init(name: game.away.name, abbr: game.away.shortName, color: game.away.color))
        do {
            _ = try Activity.request(attributes: attributes, content: content(state(of: game)), pushType: nil)
            failure = nil
            Haptics.success()
        } catch {
            failure = enabled ? error.localizedDescription : "Live Activities are off for Harbor. You can allow them in the Settings app."
        }
        sync()
    }

    private func state(of game: SportsGame) -> SportsGameAttributes.ContentState {
        let feed: String = switch game.state { case .live: "in"; case .post: "post"; default: "pre" }
        return .init(homeScore: game.home.score, awayScore: game.away.score, detail: game.detail, state: feed, start: game.start)
    }

    /// Marked stale after a quarter of an hour without news, so an old score never passes for a current one.
    private func content(_ state: SportsGameAttributes.ContentState) -> ActivityContent<SportsGameAttributes.ContentState> {
        ActivityContent(state: state, staleDate: Date().addingTimeInterval(state.state == "in" ? 15 * 60 : 3 * 3600))
    }

    /// From a game page that has just loaded the score.
    func update(_ game: SportsGame) async {
        guard let activity = Activity<SportsGameAttributes>.activities.first(where: { $0.attributes.gameUID == game.uid }) else { return }
        await apply(state(of: game), to: activity)
    }

    /// Asks the feed for every game on the lock screen: while Harbor is open, and in background refreshes.
    func refreshAll() async {
        for activity in Activity<SportsGameAttributes>.activities where activity.activityState == .active || activity.activityState == .stale {
            if let fresh = await SportsActivityFeed.state(path: activity.attributes.path, eventID: activity.attributes.eventID) {
                await apply(fresh, to: activity)
            }
        }
        sync()
    }

    private func apply(_ state: SportsGameAttributes.ContentState, to activity: Activity<SportsGameAttributes>) async {
        if state.state == "post" {
            // The final score stays a while, then goes.
            await activity.end(content(state), dismissalPolicy: .after(Date().addingTimeInterval(45 * 60)))
            sync()
        } else if activity.content.state != state || activity.activityState == .stale {
            await activity.update(content(state))
        }
    }

    var hasRunning: Bool { !Activity<SportsGameAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }.isEmpty }

    /// While Harbor is in front: every half minute during a game, less often before one.
    func keepUpdated() async {
        while !Task.isCancelled {
            guard hasRunning else { return }
            await refreshAll()
            let live = Activity<SportsGameAttributes>.activities.contains { $0.content.state.state == "in" }
            try? await Task.sleep(for: .seconds(live ? 30 : 120))
        }
    }
}

/// Passes the followed teams to the Home Screen widget.
enum SportsWidgetSync {
    @MainActor
    static func push() {
        let teams = SportsFavoritesStore.shared.teams.compactMap { team -> SportsWidgetTeam? in
            guard let def = SportsLeagueCatalog.league(key: team.leagueKey), !def.isScheduleOnly else { return nil }
            return SportsWidgetTeam(id: team.id, path: def.path, league: def.name, name: team.name, abbr: team.abbr, logo: team.logo)
        }
        let before = SportsWidgetVault.load()
        SportsWidgetVault.save(teams)
        if before != teams { WidgetCenter.shared.reloadAllTimelines() }
    }
}
