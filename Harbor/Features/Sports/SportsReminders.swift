import Foundation
import Observation
import UserNotifications

/// Kick-off alerts: for single games, and for every game of the teams being followed. Local notifications only.
@MainActor
@Observable
final class SportsReminders {
    static let shared = SportsReminders()
    private static let prefix = "harbor.sports."
    /// iOS allows 64 pending alerts per app and episodes may use 48 of them.
    private static let limit = 14

    /// Games picked one by one, by `SportsGame.uid`.
    private(set) var picked: Set<String>
    /// An alert for every game of a followed team.
    private(set) var followsTeams: Bool
    private(set) var denied = false
    /// How long before the start alerts come, unless a game has its own choice.
    private(set) var defaultLead: SportsReminderLead
    /// When each alert was set to come, by id. Kept three days past that moment.
    private var queued: [String: Double] { didSet { d.set(queued, forKey: "sports.reminderTimes") } }
    /// Own choices by `SportsGame.uid`, in minutes.
    private(set) var leads: [String: Int]
    @ObservationIgnored private let d = UserDefaults.standard
    @ObservationIgnored private var center: UNUserNotificationCenter { .current() }

    private init() {
        picked = Set(d.stringArray(forKey: "sports.reminders") ?? [])
        followsTeams = d.bool(forKey: "sports.teamReminders")
        defaultLead = SportsReminderLead(rawValue: d.integer(forKey: "sports.reminderLead")) ?? .ten
        leads = d.dictionary(forKey: "sports.reminderLeads") as? [String: Int] ?? [:]
        let recent = Date().addingTimeInterval(-3 * 86400).timeIntervalSince1970
        queued = (d.dictionary(forKey: "sports.reminderTimes") as? [String: Double] ?? [:]).filter { $0.value > recent }
    }

    func lead(for uid: String) -> SportsReminderLead { leads[uid].flatMap(SportsReminderLead.init) ?? defaultLead }

    func setDefaultLead(_ lead: SportsReminderLead) async {
        defaultLead = lead
        d.set(lead.rawValue, forKey: "sports.reminderLead")
        await sync(SportsBoardStore.shared.all)
    }

    /// Sets a reminder with its own lead time, or moves the one there is.
    func set(_ game: SportsGame, lead: SportsReminderLead) async {
        guard await allowed() else { return }
        picked.insert(game.uid)
        leads[game.uid] = lead.rawValue
        saveLeads()
        d.set(Array(picked), forKey: "sports.reminders")
        if let alert = alert(game) { await schedule(alert) }
        Haptics.success()
    }

    private func saveLeads() {
        leads = leads.filter { picked.contains($0.key) }
        d.set(leads, forKey: "sports.reminderLeads")
    }

    func isSet(_ game: SportsGame) -> Bool { picked.contains(game.uid) }

    private func allowed() async -> Bool {
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        denied = !ok
        return ok
    }

    func isSet(_ match: SportsEsportsMatch) -> Bool { picked.contains(match.id) }

    /// What an alert needs, from a game or an esports match.
    private struct Alert {
        var id: String; var title: String; var start: Date; var place: String
        /// Set for whole-day events: the alert comes at `start` with this text instead of ahead of it.
        var note: String? = nil
    }
    private func alert(_ game: SportsGame) -> Alert? {
        guard let start = game.start else { return nil }
        guard game.timeSet else {
            // No time published: an alert in the morning, for games picked by hand only.
            guard picked.contains(game.uid), let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: start) else { return nil }
            return Alert(id: game.uid, title: game.title, start: morning, place: "", note: "This is today. The start time wasn't published.")
        }
        return Alert(id: game.uid, title: game.title, start: start, place: [game.leagueDef?.name, SportsFormat.broadcasts(game, limit: 2)].compactMap { $0 }.joined(separator: " · "))
    }
    private func alert(_ match: SportsEsportsMatch) -> Alert {
        Alert(id: match.id, title: match.teams.map(\.name).joined(separator: " vs "), start: match.start, place: [match.title.name, match.eventName].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    func isSet(_ event: SportsSkatingEvent) -> Bool { picked.contains(event.id) }
    /// Skating sessions have no published times here, so the alert comes at 9 in the morning of the first day.
    private func alert(_ event: SportsSkatingEvent) -> Alert {
        let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: event.startDate()) ?? event.startDate()
        return Alert(id: event.id, title: "\(event.fullName) \(event.flag)", start: morning, place: "",
                     note: "\(event.discipline.name) starts today in \(event.city).")
    }
    func toggle(_ event: SportsSkatingEvent) async { await toggle(event.id) { alert(event) } }

    func toggle(_ game: SportsGame) async { await toggle(game.uid) { alert(game) } }
    func toggle(_ match: SportsEsportsMatch) async { await toggle(match.id) { alert(match) } }
    private func toggle(_ uid: String, _ alert: () -> Alert?) async {
        if picked.remove(uid) != nil {
            let id = Self.prefix + uid
            center.removePendingNotificationRequests(withIdentifiers: [id])
            saveLeads()
        } else {
            guard await allowed() else { return }
            picked.insert(uid)
            if let alert = alert() { await schedule(alert) }
            Haptics.success()
        }
        d.set(Array(picked), forKey: "sports.reminders")
    }

    func setFollowsTeams(_ on: Bool) async {
        if on { guard await allowed() else { return } }
        followsTeams = on
        d.set(on, forKey: "sports.teamReminders")
        await sync(SportsBoardStore.shared.all)
    }

    /// Brings the queue in line with the board: moved kick-offs move, unfollowed teams go quiet.
    func sync(_ games: [SportsGame]) async {
        guard followsTeams || !picked.isEmpty else { return }
        let favorites = SportsFavoritesStore.shared
        let esports = SportsEsportsStore.shared
        let wanted = (games.filter { $0.state == .pre && (picked.contains($0.uid) || (followsTeams && favorites.involvesFollowedTeam($0))) }.compactMap(alert)
            + esports.matches(nil).filter { $0.state == .upcoming && (picked.contains($0.id) || (followsTeams && esports.follows($0))) }.map(alert))
            .filter { $0.start > Date() }.sorted { $0.start < $1.start }
        let keep = Set(wanted.prefix(Self.limit).map { Self.prefix + $0.id } + picked.map { Self.prefix + $0 })
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) && !keep.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for alert in wanted.prefix(Self.limit) {
            // Once its alert has come, a game gets no second, later one, unless it moved.
            let lead = lead(for: alert.id)
            if alert.note == nil, let fired = queued[alert.id], fired <= Date().timeIntervalSince1970, SportsReminderLead.fitting(lead, start: alert.start) != lead { continue }
            await schedule(alert)
        }
    }

    private func schedule(_ alert: Alert) async {
        let start = alert.start, place = alert.place
        guard start > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        let lead = alert.note == nil ? SportsReminderLead.fitting(lead(for: alert.id), start: start) : nil
        content.body = alert.note ?? ((lead?.text(start) ?? "Starting now.") + (place.isEmpty ? "" : " \(place)"))
        content.sound = .default
        content.threadIdentifier = "harbor.sports"
        let fire = start.addingTimeInterval(-(lead?.seconds ?? 0))
        queued[alert.id] = fire.timeIntervalSince1970
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        try? await center.add(UNNotificationRequest(identifier: Self.prefix + alert.id, content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }
}
