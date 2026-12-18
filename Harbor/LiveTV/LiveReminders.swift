import Foundation
import Observation
import SwiftUI
import UserNotifications

/// "Tell me when this programme starts." Local notifications only.
struct LiveReminder: Codable, Hashable, Identifiable, Sendable {
    var channelID: String
    var channelName: String
    var title: String
    var start: Int
    var end: Int
    var id: String { Self.key(channelID, start) }
    static func key(_ channelID: String, _ start: Int) -> String { "\(channelID)|\(start)" }
}

@MainActor
@Observable
final class LiveReminders {
    static let shared = LiveReminders()
    private static let prefix = "harbor.live."
    private static let file = "livetv-reminders.json"
    /// Minutes ahead; 0 only when it starts.
    static let leads = [0, 5, 10, 15, 30]
    /// iOS keeps 64 pending alerts per app; episodes and sports use most of them.
    private static let limit = 12

    private(set) var reminders: [LiveReminder]
    private(set) var denied = false
    var lead: Int { didSet { UserDefaults.standard.set(lead, forKey: "live.reminderLead"); Task { await schedule() } } }
    @ObservationIgnored private var center: UNUserNotificationCenter { .current() }

    private init() {
        let now = Int(Date().timeIntervalSince1970)
        reminders = (Storage.load([LiveReminder].self, from: Self.file) ?? []).filter { $0.end > now }
        lead = UserDefaults.standard.object(forKey: "live.reminderLead") as? Int ?? 5
    }

    var upcoming: [LiveReminder] {
        let now = Int(Date().timeIntervalSince1970)
        return reminders.filter { $0.end > now }.sorted { $0.start < $1.start }
    }

    func has(_ programme: EPGProgramme, on channel: LiveChannel) -> Bool {
        let id = LiveReminder.key(channel.id, programme.start)
        return reminders.contains { $0.id == id }
    }

    func toggle(_ programme: EPGProgramme, on channel: LiveChannel) async {
        let reminder = LiveReminder(channelID: channel.id, channelName: channel.name, title: programme.title, start: programme.start, end: programme.end)
        if has(programme, on: channel) { return remove(reminder.id) }
        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        denied = !allowed
        guard allowed else { return }
        reminders.append(reminder)
        Haptics.success()
        await save()
    }

    func remove(_ id: String) {
        reminders.removeAll { $0.id == id }
        Task { await save() }
    }

    func forget(playlistID: String) {
        guard reminders.contains(where: { $0.channelID.hasPrefix(playlistID + "::") }) else { return }
        reminders.removeAll { $0.channelID.hasPrefix(playlistID + "::") }
        Task { await save() }
    }

    private func save() async {
        Storage.save(reminders, to: Self.file)
        await schedule()
    }

    /// The next few, soonest first. Called again at launch and after every change.
    func schedule() async {
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        let now = Date()
        for reminder in upcoming.filter({ Double($0.start) > now.timeIntervalSince1970 }).prefix(Self.limit) {
            let start = Date(timeIntervalSince1970: TimeInterval(reminder.start))
            let ahead = start.addingTimeInterval(Double(-lead) * 60)
            let moment = ahead > now ? ahead : start
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = moment == start ? "Starting now on \(reminder.channelName)."
                : "Starts at \(start.formatted(date: .omitted, time: .shortened)) on \(reminder.channelName)."
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: moment)
            try? await center.add(UNNotificationRequest(identifier: Self.prefix + reminder.id, content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }
}

/// The reminders that are set, and how early they come.
struct LiveRemindersView: View {
    @State private var store = LiveReminders.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Picker("Tell me", selection: $store.lead) {
                    ForEach(LiveReminders.leads, id: \.self) { Text($0 == 0 ? "When it starts" : "\($0) minutes before").tag($0) }
                }
                .harborRows()
            }
            Section {
                ForEach(store.upcoming) { reminder in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reminder.title).font(Studio.on ? .studio(Studio.bodySize, .medium) : .body).foregroundStyle(Color.ink)
                        Text("\(Date(timeIntervalSince1970: TimeInterval(reminder.start)).formatted(.dateTime.weekday(.wide).hour().minute())) \u{00B7} \(reminder.channelName)")
                            .font(Studio.on ? .studio(Studio.metaSize) : .footnote).foregroundStyle(Color.inkMuted)
                    }
                    .harborRows()
                    .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { store.remove(reminder.id) } }
                }
            } footer: {
                Text(store.upcoming.isEmpty ? "Open a programme in the TV guide and tap Remind me." : "Swipe left to remove one.")
            }
        }
        .scrollContentBackground(.hidden)
        .harborBackground()
        .navigationTitle("Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .tint(Color.accent)
    }
}
