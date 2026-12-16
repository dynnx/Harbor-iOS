import Foundation

/// Network access for Live TV. Separate from the app's `HTTP` helper because playlists and guides are
/// large (downloaded to disk, long resource timeout) and providers expect a player-like User-Agent.
enum LiveTVNet {
    static let playerUserAgent = "VLC/3.0.20 LibVLC/3.0.20"
    static let xtreamUserAgent = "IPTVSmartersPro/3.1.5"

    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    private static func request(_ url: URL, userAgent: String, referrer: String?, accept: String) -> URLRequest {
        var req = URLRequest(url: url)
        if let referrer { req.setValue(referrer, forHTTPHeaderField: "Referer") }
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        return req
    }

    private static func check(_ response: URLResponse) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LiveTVError.http(http.statusCode)
        }
    }

    static func data(_ url: URL, userAgent: String = playerUserAgent, referrer: String? = nil, accept: String = "*/*",
                     timeout: TimeInterval? = nil) async throws -> Data {
        var req = request(url, userAgent: userAgent, referrer: referrer, accept: accept)
        if let timeout { req.timeoutInterval = timeout }
        do {
            let (data, response) = try await session.data(for: req)
            try check(response)
            return data
        } catch {
            throw LiveTVError.wrap(error, host: url.host ?? "")
        }
    }

    /// Downloads to a temporary file the caller owns (and must delete).
    static func download(_ url: URL, userAgent: String = playerUserAgent, referrer: String? = nil, accept: String = "*/*") async throws -> URL {
        do {
            let (temp, response) = try await session.download(for: request(url, userAgent: userAgent, referrer: referrer, accept: accept))
            let owned = FileManager.default.temporaryDirectory.appendingPathComponent("livetv-" + UUID().uuidString)
            try FileManager.default.moveItem(at: temp, to: owned)
            do { try check(response) } catch {
                try? FileManager.default.removeItem(at: owned)
                throw error
            }
            return owned
        } catch {
            throw LiveTVError.wrap(error, host: url.host ?? "")
        }
    }
}

struct XtreamCredentials: Sendable, Hashable {
    /// "http://host:port", no trailing slash.
    var base: String
    var username: String
    var password: String
    /// The source's own User-Agent and Referer, when it has them.
    var userAgent: String?
    var referrer: String?
}

struct XtreamAccount: Sendable {
    var streamBase: String
    /// "m3u8" when the panel allows it, otherwise "ts".
    var container: String
    /// Lower-cased; empty when the panel doesn't say.
    var allowedFormats: [String] = []
    var info = LiveAccountInfo()
}

/// Xtream Codes `player_api.php` client, ported from Harbor desktop's `xtream.ts`.
enum XtreamClient {
    // MARK: Credentials

    /// Accepts "example.com:8080", "http://example.com:8080/", or a full `get.php` link.
    static func credentials(server: String, username: String, password: String) -> XtreamCredentials? {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "http://" + s }
        guard let comps = URLComponents(string: s), let scheme = comps.scheme, let host = comps.host, !host.isEmpty else { return nil }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !pass.isEmpty else { return nil }
        let base = comps.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
        return XtreamCredentials(base: base, username: user, password: pass)
    }

    /// Reads credentials out of a `get.php?username=…&password=…` or `player_api.php` link.
    static func credentials(fromURL url: String) -> XtreamCredentials? {
        guard let comps = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let path = comps.path.lowercased()
        guard path.hasSuffix("get.php") || path.hasSuffix("player_api.php") else { return nil }
        let items = comps.queryItems ?? []
        guard let user = items.first(where: { $0.name == "username" })?.value,
              let pass = items.first(where: { $0.name == "password" })?.value, let scheme = comps.scheme, let host = comps.host else { return nil }
        return credentials(server: comps.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)", username: user, password: pass)
    }

    static func apiURL(_ creds: XtreamCredentials, action: String? = nil, extra: [String: String] = [:]) -> URL? {
        guard var comps = URLComponents(string: creds.base + "/player_api.php") else { return nil }
        var items = [URLQueryItem(name: "username", value: creds.username), URLQueryItem(name: "password", value: creds.password)]
        if let action { items.append(URLQueryItem(name: "action", value: action)) }
        for (k, v) in extra.sorted(by: { $0.key < $1.key }) { items.append(URLQueryItem(name: k, value: v)) }
        comps.queryItems = items
        return comps.url
    }

    static func xmltvURL(_ creds: XtreamCredentials) -> String? {
        guard var comps = URLComponents(string: creds.base + "/xmltv.php") else { return nil }
        comps.queryItems = [URLQueryItem(name: "username", value: creds.username), URLQueryItem(name: "password", value: creds.password)]
        return comps.string
    }

    /// `…/live/user/pass/1234.m3u8`
    static func streamURL(base: String, username: String, password: String, streamID: Int, container: String) -> URL? {
        URL(string: "\(base)/live/\(pathPart(username))/\(pathPart(password))/\(streamID).\(container)")
    }

    /// Films live under `/movie/`, episodes under `/series/`.
    static func titleURL(_ creds: XtreamCredentials, episode: Bool, id: String, container: String?) -> URL? {
        let ext = container.flatMap { $0.isEmpty ? nil : ".\($0)" } ?? ""
        return URL(string: "\(creds.base)/\(episode ? "series" : "movie")/\(pathPart(creds.username))/\(pathPart(creds.password))/\(pathPart(id))\(ext)")
    }

    /// Replays an archived programme.
    static func timeshiftURL(base: String, username: String, password: String, streamID: String, start: Date, minutes: Int) -> String {
        "\(base)/timeshift/\(pathPart(username))/\(pathPart(password))/\(minutes)/\(LiveCatchup.stamp(start))/\(streamID).ts"
    }

    private static func pathPart(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: Requests

    private static func fetchJSON(_ url: URL?, _ creds: XtreamCredentials) async throws -> Any {
        guard let url else { throw LiveTVError.invalidURL }
        let data = try await LiveTVNet.data(url, userAgent: creds.userAgent ?? LiveTVNet.xtreamUserAgent, referrer: creds.referrer,
                                            accept: "application/json, */*")
        return try parseJSON(data)
    }

    static func parseJSON(_ data: Data) throws -> Any {
        let head = String(decoding: data.prefix(64), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if head.hasPrefix("<!doctype") || head.hasPrefix("<html") || head.hasPrefix("<?xml") { throw LiveTVError.xtreamNotServer }
        guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw LiveTVError.xtreamNotServer
        }
        return json
    }

    /// Signs in and works out where streams are served from and in which container.
    static func login(_ creds: XtreamCredentials) async throws -> XtreamAccount {
        try account(from: try await fetchJSON(apiURL(creds), creds), creds: creds)
    }

    static func account(from json: Any, creds: XtreamCredentials) throws -> XtreamAccount {
        guard let root = json as? [String: Any], let info = root["user_info"] as? [String: Any] else {
            throw LiveTVError.xtreamNotServer
        }
        if let auth = int(info["auth"]), auth == 0 { throw LiveTVError.xtreamRejected }
        switch (string(info["status"]) ?? "").lowercased() {
        case "expired": throw LiveTVError.xtreamAccount("expired")
        case "banned": throw LiveTVError.xtreamAccount("banned by the provider")
        case "disabled": throw LiveTVError.xtreamAccount("disabled by the provider")
        default: break
        }
        let formats = (info["allowed_output_formats"] as? [Any] ?? []).compactMap { string($0)?.lowercased() }
        // Prefer HLS; fall back to MPEG-TS only when the panel doesn't offer it.
        let container = formats.isEmpty || formats.contains("m3u8") ? "m3u8" : (formats.contains("ts") ? "ts" : "m3u8")
        var streamBase = creds.base
        if let server = root["server_info"] as? [String: Any], (string(server["server_protocol"]) ?? "").lowercased() == "https",
           let host = URLComponents(string: creds.base)?.host {
            let port = (string(server["https_port"]) ?? string(server["port"]) ?? "").trimmingCharacters(in: .whitespaces)
            streamBase = port.isEmpty || port == "0" ? "https://\(host)" : "https://\(host):\(port)"
        }
        let details = LiveAccountInfo(
            status: string(info["status"]), expires: int(info["exp_date"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil },
            isTrial: int(info["is_trial"]) == 1, maxConnections: int(info["max_connections"]), activeConnections: int(info["active_cons"]))
        return XtreamAccount(streamBase: streamBase, container: container, allowedFormats: formats, info: details)
    }

    static func liveChannels(_ creds: XtreamCredentials, playlistID: String) async throws -> [LiveChannel] {
        async let categories = fetchJSON(apiURL(creds, action: "get_live_categories"), creds)
        async let streams = fetchJSON(apiURL(creds, action: "get_live_streams"), creds)
        // Some panels answer `false` or an object for categories; that is not fatal.
        let cats = (try? await categories) ?? []
        return channels(categories: cats, streams: try await streams, playlistID: playlistID)
    }

    static func channels(categories: Any, streams: Any, playlistID: String) -> [LiveChannel] {
        var categoryName: [String: String] = [:]
        for row in categories as? [[String: Any]] ?? [] {
            if let id = string(row["category_id"]) { categoryName[id] = string(row["category_name"]) ?? "" }
        }
        let rows = streams as? [[String: Any]] ?? []
        var out: [LiveChannel] = []
        out.reserveCapacity(rows.count)
        for row in rows {
            guard let streamID = int(row["stream_id"]) else { continue }
            let rawName = string(row["name"])?.trimmingCharacters(in: .whitespaces) ?? ""
            // Short plain names ("TVE1") can be valid base64 by accident, so only long ones are tried.
            let name = rawName.isEmpty ? "Stream \(streamID)" : decodeBase64(rawName, minLength: 16)
            if LiveTVText.isDecorative(name) { continue }
            let archive = (int(row["tv_archive"]) ?? 0) > 0
            let days = int(row["tv_archive_duration"])
            out.append(LiveChannel(
                id: "\(playlistID)::xt::\(streamID)",
                playlistID: playlistID,
                name: name,
                tvgID: string(row["epg_channel_id"])?.trimmingCharacters(in: .whitespaces).xtreamNonEmpty,
                logo: string(row["stream_icon"])?.trimmingCharacters(in: .whitespaces).xtreamNonEmpty,
                group: string(row["category_id"]).flatMap { categoryName[$0] },
                url: "",
                number: int(row["num"]),
                streamID: streamID,
                catchup: archive ? "xtream" : nil,
                catchupDays: archive ? days.flatMap { $0 > 0 ? $0 : nil } : nil
            ))
        }
        return out
    }

    /// The next few programmes for one stream. Used when the provider has no XMLTV guide.
    static func shortEPG(_ creds: XtreamCredentials, streamID: Int) async -> [EPGProgramme] {
        guard let url = apiURL(creds, action: "get_short_epg", extra: ["stream_id": String(streamID), "limit": "8"]),
              let data = try? await LiveTVNet.data(url, userAgent: creds.userAgent ?? LiveTVNet.xtreamUserAgent, referrer: creds.referrer,
                                                   accept: "application/json, */*", timeout: 15)
        else { return [] }
        return shortEPG(from: data)
    }

    /// Everything the panel knows about one stream, past days included. Asked for only when a channel with catch-up is opened.
    static func fullEPG(_ creds: XtreamCredentials, streamID: Int) async -> [EPGProgramme] {
        guard let url = apiURL(creds, action: "get_simple_data_table", extra: ["stream_id": String(streamID)]),
              let data = try? await LiveTVNet.data(url, userAgent: creds.userAgent ?? LiveTVNet.xtreamUserAgent, referrer: creds.referrer,
                                                   accept: "application/json, */*", timeout: 25)
        else { return [] }
        return shortEPG(from: data)
    }

    // MARK: Films and series

    /// `get_vod_streams`, `get_series` and the two category lists.
    static func rows(_ creds: XtreamCredentials, _ action: String) async throws -> [[String: Any]] {
        (try await fetchJSON(apiURL(creds, action: action), creds) as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    /// `get_vod_info` and `get_series_info`.
    static func record(_ creds: XtreamCredentials, _ action: String, _ key: String, _ id: String) async throws -> [String: Any] {
        (try await fetchJSON(apiURL(creds, action: action, extra: [key: id]), creds) as? [String: Any]) ?? [:]
    }

    static func shortEPG(from data: Data) -> [EPGProgramme] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let listings = root["epg_listings"] as? [[String: Any]] else { return [] }
        var out: [EPGProgramme] = []
        for row in listings {
            guard let start = int(row["start_timestamp"]), let end = int(row["stop_timestamp"]), end > start else { continue }
            let title = decodeBase64(string(row["title"]) ?? "")
            let desc = decodeBase64(string(row["description"]) ?? "")
            out.append(EPGProgramme(start: start, end: end, title: title.isEmpty ? "Untitled" : title,
                                    desc: desc.isEmpty ? nil : desc, category: nil))
        }
        return EPGIndex.sanitize(out)
    }

    // MARK: Lenient values

    static func string(_ any: Any?) -> String? {
        switch any {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }

    static func int(_ any: Any?) -> Int? {
        switch any {
        case let n as NSNumber: return n.intValue
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespaces)
            return Int(t) ?? Double(t).map { Int($0) }
        default: return nil
        }
    }

    static func double(_ any: Any?) -> Double? {
        switch any {
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    /// First usable string of a field that may be a string or a list of them (`backdrop_path`).
    static func firstString(_ any: Any?) -> String? {
        if let list = any as? [Any] { return list.lazy.compactMap { string($0)?.trimmingCharacters(in: .whitespaces).xtreamNonEmpty }.first }
        return string(any)?.trimmingCharacters(in: .whitespaces).xtreamNonEmpty
    }

    /// Panels base64-encode guide titles (and sometimes names). Plain text passes through untouched.
    static func decodeBase64(_ s: String, minLength: Int = 4) -> String {
        let raw = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count >= minLength, raw.utf8.count % 4 == 0 else { return raw }
        var padding = 0
        for (i, u) in raw.utf8.enumerated() {
            let isAlnum = (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122)
            if isAlnum || u == UInt8(ascii: "+") || u == UInt8(ascii: "/") {
                if padding > 0 { return raw }
            } else if u == UInt8(ascii: "="), i >= raw.utf8.count - 2 {
                padding += 1
            } else {
                return raw
            }
        }
        guard let data = Data(base64Encoded: raw), let decoded = String(data: data, encoding: .utf8) else { return raw }
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return raw }
        for u in trimmed.unicodeScalars where u.value < 0x20 && u.value != 9 && u.value != 10 && u.value != 13 { return raw }
        return trimmed
    }
}

private extension String {
    var xtreamNonEmpty: String? { isEmpty ? nil : self }
}
