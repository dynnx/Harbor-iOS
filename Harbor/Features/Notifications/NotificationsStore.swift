import Foundation
import Observation
import UIKit
import UserNotifications

/// New-episode reminders: local notifications scheduled from the library calendar (`CalendarModel`).
/// Nothing leaves the device; the schedule is rebuilt every time the calendar refreshes.
@MainActor
@Observable
final class NotificationsStore {
    static let shared = NotificationsStore()

    enum LeadTime: Int, CaseIterable, Identifiable {
        case atAirTime = 0, fifteenMinutes = 15, oneHour = 60, threeHours = 180, oneDay = 1440
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .atAirTime: "When it airs"
            case .fifteenMinutes: "15 minutes before"
            case .oneHour: "1 hour before"
            case .threeHours: "3 hours before"
            case .oneDay: "The day before"
            }
        }
        var seconds: TimeInterval { TimeInterval(rawValue * 60) }
    }

    enum Permission { case unknown, allowed, denied }

    /// iOS keeps at most 64 pending local notifications per app; leave headroom for anything else.
    static let maxScheduled = 48
    private static let idPrefix = "harbor.episode."
    private static let category = "harbor.newEpisode"

    @ObservationIgnored private let d = UserDefaults.standard
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private let presenter = ForegroundPresenter()
    @ObservationIgnored private var generation = 0

    /// Whether reminders are wanted. Use `setEnabled` to switch on (it asks for permission).
    private(set) var isEnabled: Bool { didSet { d.set(isEnabled, forKey: "notifications.enabled") } }
    var leadTime: LeadTime {
        didSet {
            d.set(leadTime.rawValue, forKey: "notifications.leadMinutes")
            if oldValue != leadTime { reschedule() }
        }
    }
    /// A notification when a manga being read has a new chapter.
    private(set) var mangaEnabled: Bool { didSet { d.set(mangaEnabled, forKey: "notifications.manga") } }
    /// The title of a tapped manga notification, until the app has opened it.
    var openedManga: MangaSummary?
    /// The Twitch channel of a tapped "is live" alert, until the app has opened it.
    var openedStream: String?
    private(set) var permission: Permission = .unknown
    /// Reminders currently queued with the system.
    private(set) var scheduledCount = 0
    /// The next few reminders, soonest first (for the settings page).
    private(set) var upcoming: [Reminder] = []

    struct Reminder: Identifiable, Hashable {
        let id: String
        let showId: String
        let showType: String
        let title: String
        let body: String
        let fireDate: Date
    }

    private init() {
        isEnabled = d.bool(forKey: "notifications.enabled")
        mangaEnabled = d.bool(forKey: "notifications.manga")
        leadTime = LeadTime(rawValue: d.object(forKey: "notifications.leadMinutes") as? Int ?? 0) ?? .atAirTime
        // Banners are suppressed while the app is open unless a delegate asks for them.
        if center.delegate == nil { center.delegate = presenter }
    }

    // MARK: Switching on and off

    /// Switches reminders on or off. Switching on asks for permission; returns false if it was refused.
    @discardableResult
    func setEnabled(_ on: Bool) async -> Bool {
        guard on else {
            isEnabled = false
            reschedule()
            return true
        }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        await refreshPermission()
        guard granted else {
            isEnabled = false
            return false
        }
        isEnabled = true
        // The calendar may never have been opened: load it, which reschedules when it finishes.
        await CalendarModel.shared.load()
        reschedule()
        return true
    }

    @discardableResult
    func setMangaEnabled(_ on: Bool) async -> Bool {
        guard on else { mangaEnabled = false; return true }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        await refreshPermission()
        mangaEnabled = granted
        return granted
    }

    /// One notification per title with chapters that just came out.
    func announce(_ updates: [MangaUpdates.Update]) {
        guard mangaEnabled else { return }
        for u in updates.prefix(8) {
            let numbers = u.chapters.compactMap { $0.chapter.flatMap(Double.init) }.sorted()
            let content = UNMutableNotificationContent()
            content.title = u.manga.title
            let last = numbers.last.map { MangaFormat.number(String($0)) ?? "" } ?? ""
            content.body = u.chapters.count == 1 ? "\(u.chapters[0].label) is out." : "\(u.chapters.count) new chapters, up to \(last)."
            content.sound = .default
            content.threadIdentifier = u.manga.id
            if let data = try? JSONEncoder().encode(u.manga) { content.userInfo = ["manga": data] }
            center.add(UNNotificationRequest(identifier: "harbor.manga." + u.manga.id, content: content, trigger: nil))
        }
    }

    func refreshPermission() async {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: permission = .allowed
        case .denied: permission = .denied
        default: permission = .unknown
        }
    }

    /// Refreshes the calendar (if stale) and the schedule. Call on launch / return to foreground.
    func refreshInBackground() {
        guard isEnabled else { return }
        Task {
            await CalendarModel.shared.load()
            reschedule()
        }
    }

    // MARK: Scheduling

    /// Rebuilds the queue from the calendar's current data. Called after every calendar refresh.
    func reschedule() {
        generation += 1
        let run = generation
        let reminders = isEnabled ? Self.reminders(from: CalendarModel.shared.days, lead: leadTime) : []
        let calendarLoaded = CalendarModel.shared.state == .loaded
        Task {
            await refreshPermission()
            guard run == generation else { return }
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.idPrefix) }
            guard run == generation else { return }
            // If the calendar hasn't loaded (offline, first launch) keep what's already queued.
            if isEnabled, !calendarLoaded, reminders.isEmpty {
                scheduledCount = pending.count
                return
            }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            guard isEnabled, permission == .allowed else {
                scheduledCount = 0
                upcoming = []
                return
            }
            var added = 0
            for r in reminders {
                let content = UNMutableNotificationContent()
                content.title = r.title
                content.body = r.body
                content.sound = .default
                content.threadIdentifier = r.showId
                content.categoryIdentifier = Self.category
                content.userInfo = ["showId": r.showId, "showType": r.showType]
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: r.fireDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                do {
                    try await center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: trigger))
                    added += 1
                } catch {}
                guard run == generation else { return }
            }
            scheduledCount = added
            upcoming = Array(reminders.prefix(8))
        }
    }

    /// One reminder per show per air time. Several episodes landing together (a season drop) share one.
    static func reminders(from days: [CalendarModel.Day], lead: LeadTime, now: Date = Date()) -> [Reminder] {
        struct Slot: Hashable { let show: String; let date: Date }
        var groups: [Slot: [CalendarModel.Episode]] = [:]
        var order: [Slot] = []
        for day in days {
            for episode in day.episodes where episode.date > now {
                let slot = Slot(show: episode.show.id, date: episode.date)
                if groups[slot] == nil { order.append(slot) }
                groups[slot, default: []].append(episode)
            }
        }
        var out: [Reminder] = []
        for slot in order {
            guard let episodes = groups[slot], let firstEpisode = episodes.first else { continue }
            var fire = slot.date.addingTimeInterval(-lead.seconds)
            // Already inside the lead window: remind at air time instead of dropping it.
            if fire <= now.addingTimeInterval(5) { fire = slot.date }
            guard fire > now.addingTimeInterval(5) else { continue }
            let early = fire < slot.date
            let showName = firstEpisode.show.name.isEmpty ? "New episode" : firstEpisode.show.name
            let body: String
            if episodes.count > 1 {
                let range = [episodes.first?.tag, episodes.last?.tag].compactMap { $0 }
                let span = range.count == 2 && range[0] != range[1] ? " (\(range[0]) to \(range[1]))" : ""
                body = "\(episodes.count) new episodes\(span) " + (early ? "air \(when(slot.date, from: fire))." : "are out now.")
            } else {
                body = firstEpisode.label + (early ? " airs \(when(slot.date, from: fire))." : " is out now.")
            }
            let stamp = Int(slot.date.timeIntervalSince1970)
            out.append(Reminder(id: idPrefix + slot.show + "." + String(stamp), showId: slot.show,
                                showType: firstEpisode.show.type, title: showName, body: body, fireDate: fire))
        }
        return Array(out.sorted { ($0.fireDate, $0.title) < ($1.fireDate, $1.title) }.prefix(maxScheduled))
    }

    /// "in 1 hour", "tomorrow at 9:00 PM"…
    private static func when(_ air: Date, from fire: Date) -> String {
        let gap = air.timeIntervalSince(fire)
        if gap < 23 * 3600 {
            let f = DateComponentsFormatter()
            f.unitsStyle = .full
            f.allowedUnits = gap < 3600 ? [.minute] : [.hour, .minute]
            f.maximumUnitCount = 1
            return "in " + (f.string(from: gap) ?? "a while")
        }
        return "tomorrow at " + air.formatted(date: .omitted, time: .shortened)
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// Lets reminders show as banners while Harbor is in the foreground.
private final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Not the async form: that one reports back off the main thread, which UIKit doesn't allow.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let manga = (response.notification.request.content.userInfo["manga"] as? Data)
            .flatMap { try? JSONDecoder().decode(MangaSummary.self, from: $0) }
        let stream = response.notification.request.content.userInfo["twitch"] as? String
        DispatchQueue.main.async {
            if let manga { NotificationsStore.shared.openedManga = manga }
            if let stream { NotificationsStore.shared.openedStream = stream }
            completionHandler()
        }
    }
}
