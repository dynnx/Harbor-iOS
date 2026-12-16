import ActivityKit
import Foundation
import Security

// Shared by the app and its widgets: the followed teams the Home Screen widget shows, and the lock screen score.

/// A followed team, as the widget needs it to ask ESPN for its schedule.
struct SportsWidgetTeam: Codable, Hashable, Sendable {
    var id: String
    /// ESPN's path for the league: "football/nfl".
    var path: String
    var league: String
    var name: String
    var abbr: String
    var logo: String
}

/// The followed teams, in the keychain group the app and its widgets share. Installs signed without that group
/// (AltStore, Sideloadly) fall back to the app's own, where the widget can't read them and asks to open Harbor.
enum SportsWidgetVault {
    private static let service = "io.github.dynnx.harbor.sportswidget"
    private static let account = "teams"
    private static let sharedGroup = Bundle.main.object(forInfoDictionaryKey: "HarborSharedKeychainGroup") as? String

    private static let group: String? = {
        guard let sharedGroup else { return nil }
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecAttrAccessGroup as String: sharedGroup]
        return SecItemCopyMatching(probe as CFDictionary, nil) == errSecMissingEntitlement ? nil : sharedGroup
    }()

    private static var base: [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    static func load() -> [SportsWidgetTeam]? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode([SportsWidgetTeam].self, from: data)
    }

    static func save(_ teams: [SportsWidgetTeam]) {
        guard let data = try? JSONEncoder().encode(teams) else { return }
        if load() == teams { return }
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        // Widgets refresh while the phone is locked.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// One game on the lock screen and in the Dynamic Island.
struct SportsGameAttributes: ActivityAttributes {
    struct Side: Codable, Hashable {
        var name: String
        var abbr: String
        /// "e20520" style, or empty.
        var color: String
    }

    struct ContentState: Codable, Hashable {
        var homeScore: String
        var awayScore: String
        /// The feed's status line: "Q3 4:12", "Final".
        var detail: String
        /// "pre", "in" or "post".
        var state: String
        var start: Date?
    }

    /// `SportsGame.uid`: league tag and event id.
    var gameUID: String
    var eventID: String
    var path: String
    var league: String
    var home: Side
    var away: Side
}

/// Reads the score out of ESPN's summary for one event, for both the app and a background refresh.
enum SportsActivityFeed {
    static func state(path: String, eventID: String) async -> SportsGameAttributes.ContentState? {
        guard let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(path)/summary?event=\(eventID)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let header = root["header"] as? [String: Any],
              let competition = (header["competitions"] as? [[String: Any]])?.first else { return nil }
        let status = (competition["status"] as? [String: Any])?["type"] as? [String: Any]
        var home = "", away = ""
        for side in competition["competitors"] as? [[String: Any]] ?? [] {
            let score = side["score"] as? String ?? ""
            if side["homeAway"] as? String == "home" { home = score } else { away = score }
        }
        let start = (competition["date"] as? String).flatMap(SportsWidgetDates.parse)
        return .init(homeScore: home, awayScore: away, detail: status?["shortDetail"] as? String ?? "",
                     state: status?["state"] as? String ?? "pre", start: start)
    }
}

enum SportsWidgetDates {
    /// ESPN writes "2026-12-20T18:00Z", usually without seconds.
    static func parse(_ text: String) -> Date? {
        for format in ["yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = format
            if let date = f.date(from: text) { return date }
        }
        return nil
    }
}
