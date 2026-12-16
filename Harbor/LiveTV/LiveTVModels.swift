import Foundation

// Live TV data model. Foundation-only so the parsers can be unit-tested from the command line.

/// One channel from an M3U playlist or an Xtream Codes account.
struct LiveChannel: Identifiable, Hashable, Sendable, Codable {
    var id: String
    /// Owning playlist. Not written to the cache; the store fills it in on load.
    var playlistID: String
    var name: String
    var tvgID: String?
    var logo: String?
    var group: String
    /// Stream address. Empty for Xtream channels: their URL is built at play time so the password never reaches disk.
    var url: String
    var number: Int?
    /// Xtream `stream_id`.
    var streamID: Int?
    var userAgent: String?
    var referrer: String?
    var cookie: String?
    /// Catch-up template or type (`catchup-source`, a templated `catchup`, or "xtream").
    var catchup: String?
    var catchupDays: Int?
    /// How the provider replays past programmes when `catchup` isn't an address: "shift", "append", "flussonic", "xc"…
    var catchupMode: String?
    /// `tvg-shift`: hours this channel's guide is off by.
    var guideShift: Double?
    /// `tvg-type`: "movie" or "series" for entries that are not live.
    var type: String?
    /// `tvg-country`.
    var country: String?
    /// Seconds, for films and episodes in an M3U playlist.
    var duration: Int?
    /// Lower-cased, diacritic-free name for search. Derived, never stored.
    var searchKey: String

    static let uncategorized = "Uncategorized"

    init(id: String, playlistID: String, name: String, tvgID: String? = nil, logo: String? = nil,
         group: String? = nil, url: String, number: Int? = nil, streamID: Int? = nil,
         userAgent: String? = nil, referrer: String? = nil, cookie: String? = nil,
         catchup: String? = nil, catchupDays: Int? = nil, catchupMode: String? = nil, guideShift: Double? = nil,
         type: String? = nil, country: String? = nil, duration: Int? = nil) {
        self.id = id
        self.playlistID = playlistID
        self.name = name
        self.tvgID = tvgID
        self.logo = logo
        self.group = group?.isEmpty == false ? group! : Self.uncategorized
        self.url = url
        self.number = number
        self.streamID = streamID
        self.userAgent = userAgent
        self.referrer = referrer
        self.cookie = cookie
        self.catchup = catchup
        self.catchupDays = catchupDays
        self.catchupMode = catchupMode
        self.guideShift = guideShift
        self.type = type
        self.country = country
        self.duration = duration
        self.searchKey = LiveTVText.fold(name)
    }

    enum CodingKeys: String, CodingKey {
        case id = "i", name = "n", tvgID = "t", logo = "l", group = "g", url = "u", number = "c"
        case streamID = "s", userAgent = "a", referrer = "r", cookie = "k", catchup = "x", catchupDays = "d"
        case catchupMode = "m", guideShift = "h", type = "y", country = "o", duration = "z"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        playlistID = ""
        name = try c.decode(String.self, forKey: .name)
        tvgID = try c.decodeIfPresent(String.self, forKey: .tvgID)
        logo = try c.decodeIfPresent(String.self, forKey: .logo)
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? Self.uncategorized
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        number = try c.decodeIfPresent(Int.self, forKey: .number)
        streamID = try c.decodeIfPresent(Int.self, forKey: .streamID)
        userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent)
        referrer = try c.decodeIfPresent(String.self, forKey: .referrer)
        cookie = try c.decodeIfPresent(String.self, forKey: .cookie)
        catchup = try c.decodeIfPresent(String.self, forKey: .catchup)
        catchupDays = try c.decodeIfPresent(Int.self, forKey: .catchupDays)
        catchupMode = try c.decodeIfPresent(String.self, forKey: .catchupMode)
        guideShift = try c.decodeIfPresent(Double.self, forKey: .guideShift)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        country = try c.decodeIfPresent(String.self, forKey: .country)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
        searchKey = LiveTVText.fold(name)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(tvgID, forKey: .tvgID)
        try c.encodeIfPresent(logo, forKey: .logo)
        if group != Self.uncategorized { try c.encode(group, forKey: .group) }
        if !url.isEmpty { try c.encode(url, forKey: .url) }
        try c.encodeIfPresent(number, forKey: .number)
        try c.encodeIfPresent(streamID, forKey: .streamID)
        try c.encodeIfPresent(userAgent, forKey: .userAgent)
        try c.encodeIfPresent(referrer, forKey: .referrer)
        try c.encodeIfPresent(cookie, forKey: .cookie)
        try c.encodeIfPresent(catchup, forKey: .catchup)
        try c.encodeIfPresent(catchupDays, forKey: .catchupDays)
        try c.encodeIfPresent(catchupMode, forKey: .catchupMode)
        try c.encodeIfPresent(guideShift, forKey: .guideShift)
        try c.encodeIfPresent(type, forKey: .type)
        try c.encodeIfPresent(country, forKey: .country)
        try c.encodeIfPresent(duration, forKey: .duration)
    }

    /// Request headers the stream needs (`#EXTVLCOPT` and `|User-Agent=` options).
    var headers: [String: String] {
        var out: [String: String] = [:]
        if let userAgent { out["User-Agent"] = userAgent }
        if let referrer { out["Referer"] = referrer }
        if let cookie { out["Cookie"] = cookie }
        return out
    }

    var logoURL: URL? {
        guard let logo, logo.hasPrefix("http") else { return nil }
        return URL(string: logo) ?? logo.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
    }
}

enum LivePlaylistKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case m3uURL, m3uFile, xtream
    /// A guide address without channels of its own. It fills in channels the other sources have no guide for.
    case guide
    var id: String { rawValue }
    var title: String {
        switch self {
        case .m3uURL: "M3U link"
        case .xtream: "Xtream Codes"
        case .m3uFile: "File"
        case .guide: "Guide only"
        }
    }
    var symbol: String {
        switch self {
        case .m3uURL: "link"
        case .xtream: "server.rack"
        case .m3uFile: "doc.text"
        case .guide: "calendar"
        }
    }
}

/// A playlist source. Secrets (Xtream password, full M3U URL) live in the Keychain, never in here.
struct LivePlaylist: Identifiable, Hashable, Sendable, Codable {
    var id: String
    var name: String
    var kind: LivePlaylistKind
    /// M3U link: host only, for display. The full URL (which often embeds credentials) is in the Keychain.
    var host: String?
    /// Xtream: "http://host:port".
    var server: String?
    var username: String?
    /// Xtream: where streams are served from (may differ from `server` when the panel reports https).
    var streamBase: String?
    /// Xtream: "m3u8" or "ts".
    var container: String?
    /// File: original file name, for display.
    var fileName: String?
    /// Guide address typed by the user. Overrides anything the playlist advertises.
    var epgURL: String?
    /// Guide addresses found in the playlist header (`url-tvg`, `x-tvg-url`).
    var detectedEPGURLs: [String] = []
    var channelCount: Int = 0
    var fetchedAt: Date?
    var epgFetchedAt: Date?
    var epgProgrammeCount: Int = 0

    // Newer fields. Optional, so playlists saved before them still load.

    /// Switched off: kept with everything that belongs to it, but not shown or refreshed.
    var isOff: Bool?
    /// Sent instead of Harbor's own when loading and playing this source. A channel's own value wins.
    var userAgent: String?
    var referrer: String?
    /// The stream format the user asked for. Nil follows the provider.
    var format: LiveStreamFormat?
    /// Formats the provider allows, when it says.
    var allowedFormats: [String]?
    /// Hours to move this source's guide by.
    var guideOffset: Double?
    var account: LiveAccountInfo?
    /// Films and episodes found among the channels of an M3U playlist.
    var titleCount: Int?

    var isOn: Bool { isOff != true }
    var hasChannels: Bool { kind != .guide }
    /// Xtream: the container to ask for.
    var streamContainer: String {
        if let format, allowedFormats?.isEmpty != false || allowedFormats?.contains(format.rawValue) == true { return format.rawValue }
        return container ?? LiveStreamFormat.hls.rawValue
    }
}

enum LiveStreamFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case hls = "m3u8", ts
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hls: "HLS (m3u8)"
        case .ts: "MPEG-TS (ts)"
        }
    }
}

/// What an Xtream provider says about the account.
struct LiveAccountInfo: Hashable, Sendable, Codable {
    var status: String?
    var expires: Date?
    var isTrial: Bool?
    var maxConnections: Int?
    var activeConnections: Int?
}

/// What the user typed into the add / edit form.
struct LivePlaylistDraft: Sendable {
    var kind: LivePlaylistKind = .m3uURL
    var name: String = ""
    var url: String = ""
    var server: String = ""
    var username: String = ""
    var password: String = ""
    var fileName: String?
    var fileData: Data?
    var epgURL: String = ""
    var userAgent: String = ""
    var referrer: String = ""
    var format: LiveStreamFormat?
    var guideOffset: Double = 0
    var isOn = true
}

struct LiveGroup: Identifiable, Hashable, Sendable {
    var name: String
    var count: Int
    var id: String { name }
}

enum LiveFilter: Hashable, Sendable {
    case all, favourites, recents, mostWatched, networks
    case group(String)

    var title: String {
        switch self {
        case .all: "All"
        case .favourites: "Favorites"
        case .recents: "Recent"
        case .mostWatched: "Most watched"
        case .networks: "Top networks"
        case .group(let name): name
        }
    }
}

/// One guide entry. Times are Unix seconds.
struct EPGProgramme: Hashable, Sendable, Codable, Identifiable {
    var start: Int
    var end: Int
    var title: String
    var desc: String?
    var category: String?

    var id: Int { start }
    var startDate: Date { Date(timeIntervalSince1970: TimeInterval(start)) }
    var endDate: Date { Date(timeIntervalSince1970: TimeInterval(end)) }

    enum CodingKeys: String, CodingKey { case start = "s", end = "e", title = "t", desc = "d", category = "c" }

    func isLive(at date: Date) -> Bool {
        let t = Int(date.timeIntervalSince1970)
        return t >= start && t < end
    }

    func progress(at date: Date) -> Double {
        let span = Double(end - start)
        guard span > 0 else { return 0 }
        return min(max((date.timeIntervalSince1970 - Double(start)) / span, 0), 1)
    }
}

/// Parsed guide for one playlist: programmes per XMLTV channel id, plus a name → id lookup.
final class EPGIndex: Sendable, Codable {
    let byChannel: [String: [EPGProgramme]]
    /// `LiveTVText.nameKey` / `looseKey` of every display name → XMLTV channel id.
    let nameIndex: [String: String]
    let fetchedAt: Date
    /// Every channel the guide lists with its name, also those no channel of ours uses. Nil in guides saved by older versions.
    let channelNames: [String: String]?

    init(byChannel: [String: [EPGProgramme]], nameIndex: [String: String], fetchedAt: Date, channelNames: [String: String]? = nil) {
        self.byChannel = byChannel
        self.nameIndex = nameIndex
        self.fetchedAt = fetchedAt
        self.channelNames = channelNames
    }

    var programmeCount: Int { byChannel.reduce(0) { $0 + $1.value.count } }

    /// tvg-id first, then the normalised channel name.
    func key(for channel: LiveChannel) -> String? {
        if let id = channel.tvgID, !id.isEmpty, let list = byChannel[id], !list.isEmpty { return id }
        let strict = LiveTVText.nameKey(channel.name)
        if strict.count >= 3, let id = nameIndex[strict], byChannel[id] != nil { return id }
        let loose = LiveTVText.looseKey(channel.name)
        if loose.count >= 3, loose != strict, let id = nameIndex[loose], byChannel[id] != nil { return id }
        return nil
    }

    /// Builds the index from parser output: sorts, collapses overlaps, indexes names.
    static func build(programmes: [String: [EPGProgramme]], displayNames: [String: [String]], fetchedAt: Date) -> EPGIndex {
        var by: [String: [EPGProgramme]] = [:]
        by.reserveCapacity(programmes.count)
        for (id, list) in programmes where !list.isEmpty { by[id] = sanitize(list) }
        var names: [String: String] = [:]
        // Strict keys win over loose ones, display names win over raw ids.
        for id in by.keys.sorted() {
            for name in displayNames[id] ?? [] {
                let k = LiveTVText.nameKey(name)
                if k.count >= 3, names[k] == nil { names[k] = id }
            }
        }
        for id in by.keys.sorted() {
            let k = LiveTVText.nameKey(id)
            if k.count >= 3, names[k] == nil { names[k] = id }
        }
        for id in by.keys.sorted() {
            for name in displayNames[id] ?? [] {
                let k = LiveTVText.looseKey(name)
                if k.count >= 3, names[k] == nil { names[k] = id }
            }
        }
        var channelNames = displayNames.compactMapValues(\.first)
        for id in by.keys where channelNames[id] == nil { channelNames[id] = id }
        return EPGIndex(byChannel: by, nameIndex: names, fetchedAt: fetchedAt, channelNames: channelNames)
    }

    /// Merged guide sources often list a programme twice or with slightly different times.
    /// Overlapping entries would stack in the guide, so keep one run.
    static func sanitize(_ programmes: [EPGProgramme]) -> [EPGProgramme] {
        let sorted = programmes.filter { $0.end > $0.start }
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end }
        var out: [EPGProgramme] = []
        out.reserveCapacity(sorted.count)
        for p in sorted {
            guard let last = out.last else { out.append(p); continue }
            if p.start >= last.end { out.append(p); continue }
            if p.end - p.start > last.end - last.start { out[out.count - 1] = p }
        }
        return out
    }

    /// Index of the programme airing at `time`, or the insertion point of the next one.
    static func locate(_ list: [EPGProgramme], at time: Int) -> (current: Int?, next: Int?) {
        var lo = 0, hi = list.count - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let p = list[mid]
            if time < p.start { hi = mid - 1 }
            else if time >= p.end { lo = mid + 1 }
            else { return (mid, mid + 1 < list.count ? mid + 1 : nil) }
        }
        return (nil, lo < list.count ? lo : nil)
    }
}

/// Everything that can go wrong, phrased for the person holding the phone.
enum LiveTVError: LocalizedError, Hashable, Sendable {
    case invalidURL
    case offline
    case timedOut
    case cannotReach(String)
    case insecureBlocked
    case http(Int)
    case notAPlaylist
    case noChannels
    case xtreamRejected
    case xtreamAccount(String)
    case xtreamNotServer
    case fileUnreadable
    case missingCredentials
    case guideUnavailable
    case other(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "That address isn't valid."
        case .offline: "You're offline."
        case .timedOut: "The server took too long to answer."
        case .cannotReach(let host): host.isEmpty ? "The server can't be reached." : "\(host) can't be reached."
        case .insecureBlocked: "The connection wasn't allowed."
        case .http(let code):
            switch code {
            case 401, 403: "The server refused access (\(code))."
            case 404: "Nothing was found at that address (404)."
            case 500...599: "The provider's server has a problem (\(code))."
            default: "The server answered with an error (\(code))."
            }
        case .notAPlaylist: "That address returned a web page, not a playlist."
        case .noChannels: "The playlist has no channels."
        case .xtreamRejected: "The server rejected that username or password."
        case .xtreamAccount(let status): "This account is \(status)."
        case .xtreamNotServer: "That doesn't look like an Xtream Codes server."
        case .fileUnreadable: "The file couldn't be read."
        case .missingCredentials: "The saved sign-in details for this playlist are missing."
        case .guideUnavailable: "No guide data was found."
        case .other(let message): message
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .invalidURL: "It should start with http:// or https://. Copy it again from your provider."
        case .offline: "Check your connection, then try again."
        case .timedOut: "Providers are sometimes slow. Try again in a moment."
        case .cannotReach: "Check the address for typos. Some providers only work on certain networks or need a VPN turned off."
        case .insecureBlocked: "The server's security certificate was not accepted. Try the http:// or https:// form of the address."
        case .http(let code):
            switch code {
            case 401, 403: "The link may have expired or your subscription may have ended. Ask your provider for a new one."
            case 404: "Check the address. Playlist links usually end in .m3u, .m3u8 or get.php."
            default: "Try again later."
            }
        case .notAPlaylist: "Paste the direct playlist link, not the page that shows it. If the link needs a sign-in, your account may have expired."
        case .noChannels: "Make sure this is a live TV playlist with #EXTINF entries."
        case .xtreamRejected: "Check for typos and extra spaces. Usernames and passwords are case sensitive."
        case .xtreamAccount: "Contact your provider to renew or re-enable it."
        case .xtreamNotServer: "Enter the server address your provider gave you, including the port, for example http://example.com:8080."
        case .fileUnreadable: "Pick an .m3u or .m3u8 text file."
        case .missingCredentials: "Edit the playlist and enter them again."
        case .guideUnavailable: "Check the guide (XMLTV) address in the playlist settings."
        case .other: "Try again."
        }
    }

    static func wrap(_ error: Error, host: String = "") -> LiveTVError {
        if let e = error as? LiveTVError { return e }
        if error is CancellationError { return .other("The request was cancelled.") }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: return .offline
            case .timedOut: return .timedOut
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return .cannotReach(e.failingURL?.host ?? host)
            case .badURL, .unsupportedURL: return .invalidURL
            case .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                return .insecureBlocked
            case .cancelled: return .other("The request was cancelled.")
            default: return .other(e.localizedDescription)
            }
        }
        return .other(error.localizedDescription)
    }
}

/// Name normalisation shared by search and guide matching.
enum LiveTVText {
    /// Lower-case, no diacritics.
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Letters and digits only, folded. "BBC One HD" → "bbconehd".
    static func nameKey(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in fold(s).unicodeScalars where CharacterSet.alphanumerics.contains(u) { out.append(u) }
        return String(out)
    }

    private static let qualityTokens: Set<String> = [
        "hd", "fhd", "uhd", "4k", "8k", "sd", "hevc", "h265", "h264", "1080p", "720p", "1080", "720",
        "raw", "backup", "alt", "vip", "hq", "lq", "50fps", "60fps",
    ]

    /// `nameKey` without a country prefix ("US: ", "UK | ") or quality suffixes. "US: CNN FHD" → "cnn".
    static func looseKey(_ s: String) -> String {
        var rest = Substring(fold(s))
        // Country / region prefix: 2-5 letters followed by ':' '|' or '-'.
        var letters = 0
        var idx = rest.startIndex
        while idx < rest.endIndex, rest[idx].isLetter, letters < 6 { letters += 1; idx = rest.index(after: idx) }
        if (2...5).contains(letters) {
            var j = idx
            while j < rest.endIndex, rest[j] == " " { j = rest.index(after: j) }
            if j < rest.endIndex, rest[j] == ":" || rest[j] == "|" || rest[j] == "-" || rest[j] == "]" {
                rest = rest[rest.index(after: j)...]
            }
        }
        let tokens = rest.split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map(String.init)
            .filter { !qualityTokens.contains($0) }
        return tokens.joined()
    }

    /// Up to two initials for the logo placeholder.
    static func monogram(_ name: String) -> String {
        let words = name.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).prefix(2)
        if words.count >= 2 { return words.compactMap { $0.first }.map { String($0).uppercased() }.joined() }
        return String(words.first?.prefix(2) ?? "TV").uppercased()
    }

    private static let decorativeScalars: Set<Unicode.Scalar> = Set("#=─━▓█▀▄░♦◆■▼▲★☆-_*+~|·•:. \t".unicodeScalars)
    private static let dividerEdge: Set<Character> = ["#", "=", "-", "~", "*", "_", "+"]
    private static let dividerArrows: Set<Character> = ["<", ">", "▶", "◀", "▸", "◂", "►", "◄", "─", "━", "═", "."]

    /// Rows that providers use as visual separators ("##### SPORTS #####", "──────"), not real channels.
    static func isDecorative(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return true }
        var alnum = 0, symbols = 0, total = 0, allDecorative = true
        for u in trimmed.unicodeScalars {
            total += 1
            if !decorativeScalars.contains(u) { allDecorative = false }
            if CharacterSet.alphanumerics.contains(u) { alnum += 1 }
            else if !CharacterSet.whitespaces.contains(u), !CharacterSet.nonBaseCharacters.contains(u) { symbols += 1 }
        }
        if allDecorative || alnum == 0 { return true }
        // "=== NEWS ===", ">>> MOVIES <<<", "...KIDS..."
        let chars = Array(trimmed)
        func run(_ set: Set<Character>, fromStart: Bool) -> Int {
            var n = 0
            for c in (fromStart ? chars : chars.reversed()) { if set.contains(c) { n += 1 } else { break } }
            return n
        }
        if run(dividerEdge, fromStart: true) >= 3, run(dividerEdge, fromStart: false) >= 3 { return true }
        if run(dividerArrows, fromStart: true) >= 2, run(dividerArrows, fromStart: false) >= 2 { return true }
        if total >= 5, Double(symbols) / Double(total) > 0.55 { return true }
        return false
    }
}
