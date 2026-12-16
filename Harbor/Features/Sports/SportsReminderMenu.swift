import SwiftUI

/// How long before a start an alert comes.
enum SportsReminderLead: Int, CaseIterable, Identifiable {
    case five = 5, ten = 10, fifteen = 15, hour = 60, day = 1440
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .hour: "1 hour before"
        case .day: "1 day before"
        default: "\(rawValue) minutes before"
        }
    }
    var seconds: TimeInterval { TimeInterval(rawValue * 60) }

    /// The text of an alert that comes this long before `start`.
    func text(_ start: Date) -> String {
        switch self {
        case .hour: "Starts in an hour."
        case .day: "Starts tomorrow at \(start.formatted(date: .omitted, time: .shortened))."
        default: "Starts in \(rawValue) minutes."
        }
    }

    /// The choice itself, or the longest one that still lies ahead. Nil when the start is minutes away.
    static func fitting(_ wanted: SportsReminderLead, start: Date, now: Date = Date()) -> SportsReminderLead? {
        allCases.filter { $0.rawValue <= wanted.rawValue && start.timeIntervalSince(now) > $0.seconds + 60 }.max { $0.rawValue < $1.rawValue }
    }
}

/// The choices for one game, for a menu: how long before, or no reminder.
struct SportsReminderChoices: View {
    let game: SportsGame

    var body: some View {
        let reminders = SportsReminders.shared
        let on = reminders.isSet(game)
        let open = !game.timeSet ? [] : SportsReminderLead.allCases.filter { lead in (game.start?.timeIntervalSinceNow ?? 0) > lead.seconds + 60 }
        ForEach(open) { lead in
            Button { Task { await reminders.set(game, lead: lead) } } label: {
                if on, reminders.lead(for: game.uid) == lead { Label(lead.name, systemImage: "checkmark") } else { Text(lead.name) }
            }
        }
        if open.isEmpty, !on { Button(game.timeSet ? "When it starts" : "On the day, at 9:00") { Task { await reminders.set(game, lead: .five) } } }
        if on { Button("Cancel reminder", systemImage: "bell.slash", role: .destructive) { Task { await reminders.toggle(game) } } }
    }
}

/// "Remind me", with the lead time picked from its menu.
struct SportsReminderButton: View {
    let game: SportsGame

    var body: some View {
        let on = SportsReminders.shared.isSet(game)
        Menu { SportsReminderChoices(game: game) } label: {
            Label(on ? "Reminder on" : "Remind me", systemImage: on ? "bell.fill" : "bell")
        }
        .buttonStyle(GlassPillStyle())
        .accessibilityValue(on && game.timeSet ? SportsReminders.shared.lead(for: game.uid).name : "")
    }
}
