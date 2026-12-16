import BackgroundTasks
import Foundation
import Observation
import UserNotifications

/// "Tell me when it goes live" for Twitch channels. Checked when Harbor opens and whenever iOS gives it background
/// time, so an alert can come some minutes after the stream starts. Local notifications only.
@MainActor
@Observable
final class SportsLiveAlerts {
    static let shared = SportsLiveAlerts()
    /// Also listed under BGTaskSchedulerPermittedIdentifiers.
    nonisolated static let taskId = "io.github.dynnx.harbor.sports-live"

    private(set) var followed: Set<String>
    /// Followed channels that were on air at the last check, so each stream alerts once.
    @ObservationIgnored private var seen: Set<String>
    @ObservationIgnored private let d = UserDefaults.standard

    private init() {
        followed = Set(d.stringArray(forKey: "sports.liveAlerts") ?? [])
        seen = Set(d.stringArray(forKey: "sports.liveAlerts.seen") ?? [])
    }

    func follows(_ login: String) -> Bool { followed.contains(login) }

    func toggle(_ login: String) async {
        if followed.remove(login) == nil {
            let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            guard ok else { return }
            followed.insert(login)
            // A channel already on air doesn't alert for the stream it is in.
            if SportsEsportsStore.shared.liveChannels?.contains(login) == true { seen.insert(login) }
            Haptics.success()
            scheduleBackground()
        } else {
            seen.remove(login)
        }
        save()
    }

    /// Followed or let go on a linked device. Whether this phone may show alerts was asked here or not at all.
    func adopt(_ login: String, _ on: Bool) {
        guard followed.contains(login) != on else { return }
        if on { followed.insert(login); seen.insert(login) } else { followed.remove(login); seen.remove(login) }
        save()
    }

    private func save() {
        d.set(Array(followed), forKey: "sports.liveAlerts")
        d.set(Array(seen), forKey: "sports.liveAlerts.seen")
    }

    private func channels() -> [SportsTwitchChannel] {
        followed.sorted().map { login in SportsTwitch.channels.first { $0.login == login } ?? SportsTwitchChannel(login: login, name: login, titles: []) }
    }

    /// Alerts for each followed channel that has come on air since the last check.
    func check() async {
        guard !followed.isEmpty, let live = await SportsTwitch.live(channels()) else { return }
        for channel in channels() where live.contains(channel.login) && !seen.contains(channel.login) {
            let content = UNMutableNotificationContent()
            content.title = "\(channel.name) is live"
            content.body = "Tap to watch in Harbor."
            content.sound = .default
            content.threadIdentifier = "harbor.sports.live"
            content.userInfo = ["twitch": channel.login]
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "harbor.sports.live.\(channel.login)", content: content, trigger: nil))
        }
        seen = live.intersection(followed)
        save()
    }

    /// iOS decides when; fifteen minutes is the soonest it is asked for.
    func scheduleBackground() {
        // Also keeps a lock screen score moving.
        guard !followed.isEmpty || SportsLiveActivities.shared.hasRunning else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskId)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
