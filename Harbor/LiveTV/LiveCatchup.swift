import Foundation

/// Replaying a past programme: whether a channel can, and the address that does it.
enum LiveCatchup {
    enum Method: String, Sendable { case template, shift, flussonic, xtream }

    /// "http://host/[live/]user/pass/123.ts": an Xtream live address, which implies the panel's timeshift endpoint.
    private static let xtreamLive = LiveRegex(#"^(https?://[^/]+)/(?:live/)?([^/]+)/([^/]+)/(\d+)(?:\.(\w+))?(?:\?|$)"#, caseInsensitive: true)
    private static let flussonicFile = LiveRegex(#"^(.*)/([^/]+)\.(m3u8|ts|mpd)$"#, caseInsensitive: true)

    static func method(for channel: LiveChannel) -> Method? {
        if channel.streamID != nil, channel.url.isEmpty { return channel.catchup == nil ? nil : .xtream }
        switch channel.catchupMode ?? "" {
        case "flussonic", "fs", "flussonic-hls", "flussonic-ts": return .flussonic
        case "xc", "xtream": return .xtream
        case "append", "default": return channel.catchup == nil ? .shift : .template
        case "shift", "timeshift": return channel.catchup == nil ? .shift : .template
        case "none", "disabled", "0": return nil
        default: break
        }
        if channel.catchup != nil { return .template }
        guard channel.catchupDays != nil else { return nil }
        return xtreamLive.matches(channel.url) ? .xtream : .shift
    }

    static func isAvailable(for channel: LiveChannel) -> Bool { method(for: channel) != nil }

    /// Whether a programme is over (or under way) and still inside the channel's archive.
    /// Channels that don't say how far back they go are assumed to keep what the guide still lists.
    static func covers(_ channel: LiveChannel, _ programme: EPGProgramme, now: Date = Date()) -> Bool {
        let t = Int(now.timeIntervalSince1970)
        guard programme.start < t, isAvailable(for: channel) else { return false }
        guard let days = channel.catchupDays else { return true }
        return t - programme.start <= days * 86_400
    }

    /// `login` is the Xtream account of the channel's source, needed when the channel itself carries no address.
    static func url(for channel: LiveChannel, start: Int, end: Int, login: XtreamCredentials?, now: Date = Date()) -> URL? {
        let nowSec = Int(now.timeIntervalSince1970)
        let duration = max(60, end - start)
        let address: String?
        switch method(for: channel) {
        case nil:
            address = nil
        case .flussonic:
            address = flussonicURL(channel.url, start: start, duration: duration)
        case .xtream:
            let minutes = Int((Double(duration) / 60).rounded(.up))
            let date = Date(timeIntervalSince1970: TimeInterval(start))
            if let streamID = channel.streamID, let login {
                address = XtreamClient.timeshiftURL(base: login.base, username: login.username, password: login.password,
                                                    streamID: String(streamID), start: date, minutes: minutes)
            } else if let parts = xtreamLive.groups(channel.url), let host = parts[1], let user = parts[2], let pass = parts[3], let id = parts[4] {
                address = "\(host)/timeshift/\(user)/\(pass)/\(minutes)/\(stamp(date))/\(id).ts"
            } else {
                address = nil
            }
        case .shift, .template:
            let separator = channel.url.contains("?") ? "&" : "?"
            if let source = channel.catchup {
                let lower = source.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                    address = fill(source, start: start, end: end, now: nowSec, duration: duration)
                } else {
                    var suffix = source
                    if let first = suffix.first, first == "?" || first == "&" { suffix.removeFirst() }
                    address = channel.url + separator + fill(suffix, start: start, end: end, now: nowSec, duration: duration)
                }
            } else {
                address = "\(channel.url)\(separator)utc=\(start)&lutc=\(nowSec)"
            }
        }
        guard let address else { return nil }
        return URL(string: address) ?? address.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }

    /// The same channel in the other stream format, for M3U links that point at an Xtream server.
    static func live(_ address: String, as format: LiveStreamFormat) -> String {
        guard let parts = xtreamLive.groups(address), let host = parts[1], let user = parts[2], let pass = parts[3], let id = parts[4],
              parts[5] == nil || ["ts", "m3u8"].contains(parts[5]!.lowercased()) else { return address }
        return "\(host)/live/\(user)/\(pass)/\(id).\(format.rawValue)"
    }

    // MARK: Templates

    /// "2026-01-31:20-15" in UTC, the timestamp Xtream's timeshift endpoint expects.
    static func stamp(_ date: Date) -> String { dateParts("Y-m-d:H-M", date) }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// The provider template dialect: bare Y m d H M S letters stand for UTC date parts, everything else is literal.
    private static func dateParts(_ format: String, _ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        var out = ""
        for character in format {
            switch character {
            case "Y": out += String(c.year ?? 0)
            case "m": out += pad(c.month)
            case "d": out += pad(c.day)
            case "H": out += pad(c.hour)
            case "M": out += pad(c.minute)
            case "S": out += pad(c.second)
            default: out.append(character)
            }
        }
        return out
    }

    private static let dollarFormat = LiveRegex(#"\$\{(start|utc):([^}]+)\}"#, caseInsensitive: true)
    private static let braceFormat = LiveRegex(#"\{(?:utc|start):([^}]+)\}"#, caseInsensitive: true)
    private static let dollarToken = LiveRegex(#"\$\{(\w[\w-]*)\}"#)
    private static let braceToken = LiveRegex(#"\{(\w[\w-]*)\}"#)

    private static func fill(_ template: String, start: Int, end: Int, now: Int, duration: Int) -> String {
        let startDate = Date(timeIntervalSince1970: TimeInterval(start))
        let values: [String: String] = [
            "start": String(start), "utc": String(start), "timestamp": String(start),
            "end": String(end), "utcend": String(end),
            "now": String(now), "lutc": String(now), "timenow": String(now),
            "duration": String(duration), "dur": String(duration),
            "offset": String(max(0, now - start)),
            "duration-minutes": String(Int((Double(duration) / 60).rounded(.up))),
        ]
        var out = dollarFormat.replacing(template) { dateParts($0[2] ?? "", startDate) }
        out = braceFormat.replacing(out) { dateParts($0[1] ?? "", startDate) }
        out = dollarToken.replacing(out) { values[($0[1] ?? "").lowercased()] ?? ($0[0] ?? "") }
        return braceToken.replacing(out) { values[($0[1] ?? "").lowercased()] ?? ($0[0] ?? "") }
    }

    private static func flussonicURL(_ base: String, start: Int, duration: Int) -> String {
        let question = base.firstIndex(of: "?")
        let path = question.map { String(base[..<$0]) } ?? base
        let query = question.map { String(base[$0...]) } ?? ""
        if let parts = flussonicFile.groups(path), let dir = parts[1], let file = parts[2], let ext = parts[3] {
            let stem = file == "mpegts" || file == "mono" ? "index" : file
            return "\(dir)/\(stem)-\(start)-\(duration).\(ext)\(query)"
        }
        var trimmed = path
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return "\(trimmed)/archive-\(start)-\(duration).ts\(query)"
    }
}
