import Foundation

struct M3UParseResult: Sendable {
    var channels: [LiveChannel] = []
    /// Guide addresses from the `#EXTM3U` header (`url-tvg`, `x-tvg-url`, `tvg-url`).
    var epgURLs: [String] = []
    var sawHeader = false
    /// The body looked like an HTML page (login wall, error page) rather than a playlist.
    var looksLikeHTML = false
}

/// Extended M3U parser, ported from Harbor desktop's `m3u.ts`.
/// Walks the raw bytes one line at a time so a 50k-channel playlist never becomes an array of lines.
enum M3UParser {
    static func parse(text: String, playlistID: String, baseURL: URL? = nil) -> M3UParseResult {
        parse(Data(text.utf8), playlistID: playlistID, baseURL: baseURL)
    }

    static func parse(_ data: Data, playlistID: String, baseURL: URL? = nil) -> M3UParseResult {
        var state = State(playlistID: playlistID, baseURL: baseURL)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            var i = 0
            if n >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { i = 3 }
            while i < n {
                var j = i
                while j < n, bytes[j] != 10, bytes[j] != 13 { j += 1 }
                // Trim spaces and tabs.
                var a = i, b = j
                while a < b, bytes[a] == 32 || bytes[a] == 9 { a += 1 }
                while b > a, bytes[b - 1] == 32 || bytes[b - 1] == 9 { b -= 1 }
                if b > a { state.handle(Array(bytes[a..<b])) }
                i = j + 1
            }
        }
        return state.result
    }

    // MARK: Line handling

    private struct Pending {
        var title = ""
        var attrs: [String: String] = [:]
        var duration: Int?
    }

    private struct State {
        let playlistID: String
        let baseURL: URL?
        var result = M3UParseResult()
        var pending: Pending?
        var stickyGroup: String?
        var occurrences: [String: Int] = [:]
        var lineCount = 0

        init(playlistID: String, baseURL: URL?) {
            self.playlistID = playlistID
            self.baseURL = baseURL
        }

        mutating func handle(_ line: [UInt8]) {
            lineCount += 1
            if line[0] == UInt8(ascii: "#") {
                if hasPrefix(line, "#EXTINF:") {
                    pending = parseExtinf(line[8...])
                } else if hasPrefix(line, "#EXTM3U") {
                    result.sawHeader = true
                    if lineCount == 1 || result.epgURLs.isEmpty { readHeader(line[7...]) }
                } else if hasPrefix(line, "#EXTGRP:") {
                    let g = string(line[8...]).trimmingCharacters(in: .whitespaces)
                    stickyGroup = g.isEmpty ? nil : g
                    if pending != nil { pending!.attrs["group-title"] = g }
                } else if hasPrefix(line, "#EXTVLCOPT:") {
                    if pending != nil { captureVLCOpt(line[11...], into: &pending!.attrs) }
                }
                return
            }
            if line[0] == UInt8(ascii: "<") {
                if lineCount <= 5 { result.looksLikeHTML = true }
                pending = nil
                return
            }
            let pipe = line.firstIndex(of: UInt8(ascii: "|"))
            let url = string(pipe.map { line[..<$0] } ?? line[...]).trimmingCharacters(in: .whitespaces)
            // A stream address has a scheme, or is a path relative to the playlist.
            guard url.contains("://") || (pending != nil && !url.contains(" ")) else { pending = nil; return }
            var entry = pending ?? Pending(title: fallbackTitle(url))
            pending = nil
            if let pipe { capturePipeOpts(line[(pipe + 1)...], into: &entry.attrs) }

            let tvgName = entry.attrs["tvg-name"]?.m3uTrimmedOrNil
            let name = tvgName ?? entry.title.m3uTrimmedOrNil ?? fallbackTitle(url)
            if LiveTVText.isDecorative(name) { return }

            let tvgID = entry.attrs["tvg-id"]?.m3uTrimmedOrNil ?? entry.attrs["tvg-chno"]?.m3uTrimmedOrNil
            let key = tvgID ?? name
            let seen = occurrences[key, default: 0]
            occurrences[key] = seen + 1

            let catchupSource = entry.attrs["catchup-source"]?.m3uTrimmedOrNil ?? catchupTemplate(entry.attrs["catchup"])
            result.channels.append(LiveChannel(
                id: "\(playlistID)::\(key)::\(seen)",
                playlistID: playlistID,
                name: name,
                tvgID: tvgID,
                logo: entry.attrs["tvg-logo"]?.m3uTrimmedOrNil ?? entry.attrs["logo"]?.m3uTrimmedOrNil,
                group: M3UParser.firstGroup(entry.attrs["group-title"]?.m3uTrimmedOrNil ?? entry.attrs["group"]?.m3uTrimmedOrNil ?? stickyGroup),
                url: resolve(url),
                number: entry.attrs["tvg-chno"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) },
                userAgent: entry.attrs["vlcopt-user-agent"] ?? entry.attrs["http-user-agent"]?.m3uTrimmedOrNil
                    ?? entry.attrs["user-agent"]?.m3uTrimmedOrNil,
                referrer: entry.attrs["vlcopt-referrer"] ?? entry.attrs["http-referrer"]?.m3uTrimmedOrNil,
                cookie: entry.attrs["vlcopt-cookie"],
                catchup: catchupSource,
                catchupDays: M3UParser.archiveDays(entry.attrs),
                catchupMode: M3UParser.catchupMode(entry.attrs),
                guideShift: entry.attrs["tvg-shift"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 == 0 || abs($0) > 24 ? nil : $0 },
                type: (entry.attrs["tvg-type"] ?? entry.attrs["type"])?.m3uTrimmedOrNil?.lowercased(),
                country: entry.attrs["tvg-country"]?.m3uTrimmedOrNil,
                duration: entry.duration
            ))
        }

        private func resolve(_ url: String) -> String {
            guard !url.contains("://"), let baseURL, let abs = URL(string: url, relativeTo: baseURL) else { return url }
            return abs.absoluteString
        }

        private func fallbackTitle(_ url: String) -> String {
            let path = url.split(separator: "?").first.map(String.init) ?? url
            let last = path.split(separator: "/").last.map(String.init) ?? url
            return last.removingPercentEncoding ?? last
        }

        private mutating func readHeader(_ rest: ArraySlice<UInt8>) {
            let attrs = M3UParser.attributes(rest).attrs
            for name in ["url-tvg", "x-tvg-url", "tvg-url"] {
                guard let value = attrs[name] else { continue }
                for raw in value.split(separator: ",") {
                    let trimmed = raw.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty, let u = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL,
                          let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" else { continue }
                    let s = u.absoluteString
                    if !result.epgURLs.contains(s) { result.epgURLs.append(s) }
                }
            }
        }
    }

    /// "Auto;Outdoor;Sports" puts a channel in several groups; the first is the one it is filed under.
    private static func firstGroup(_ value: String?) -> String? {
        guard let value, let cut = value.firstIndex(of: ";") else { return value }
        return String(value[..<cut]).m3uTrimmedOrNil
    }

    // `catchup` usually names a type ("shift", "default"); only a URL or query template is a usable source.
    private static func catchupTemplate(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        let lower = value.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || value.hasPrefix("?") || value.hasPrefix("&")
            || value.contains("{") { return value }
        return nil
    }

    private static func catchupMode(_ attrs: [String: String]) -> String? {
        guard let raw = (attrs["catchup"] ?? attrs["catchup-type"])?.m3uTrimmedOrNil?.lowercased(), catchupTemplate(raw) == nil else { return nil }
        return raw
    }

    /// Days of archive the playlist declares, under any of the names in use.
    private static func archiveDays(_ attrs: [String: String]) -> Int? {
        for key in ["catchup-days", "timeshift", "tvg-rec"] {
            if let days = attrs[key].flatMap({ Double($0) }), days > 0, days < 366 { return Int(days.rounded(.up)) }
        }
        return nil
    }

    private static func hasPrefix(_ line: [UInt8], _ prefix: StaticString) -> Bool {
        let n = prefix.utf8CodeUnitCount
        guard line.count >= n else { return false }
        return prefix.withUTF8Buffer { p in
            for i in 0..<n where line[i] != p[i] { return false }
            return true
        }
    }

    private static func string(_ bytes: ArraySlice<UInt8>) -> String {
        String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? String(decoding: bytes, as: UTF8.self)
    }

    private static func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 9 }

    // MARK: #EXTINF

    private static func parseExtinf(_ rest: ArraySlice<UInt8>) -> Pending {
        let split = attrTitleSplit(rest)
        let attrsPart = split.map { rest[..<$0] } ?? rest
        let title = split.map { string(rest[($0 + 1)...]).trimmingCharacters(in: .whitespaces) } ?? ""
        let parsed = attributes(attrsPart)
        // "#EXTINF:5400 …" gives a film's length; live channels say -1 or 0.
        let duration = parsed.bare.first.flatMap { Double($0) }.flatMap { $0 >= 60 && $0 < 100_000 ? Int($0) : nil }
        return Pending(title: title, attrs: parsed.attrs, duration: duration)
    }

    /// Where the attribute list ends and the display title starts. Commas inside quoted values don't count.
    private static func attrTitleSplit(_ s: ArraySlice<UInt8>) -> Int? {
        if let first = firstUnquotedComma(s, from: s.startIndex) { return first }
        // Unbalanced quotes: fall back to the first comma after the last closing quote.
        var inQuote = false
        var lastClose: Int?
        for i in s.indices where s[i] == UInt8(ascii: "\"") {
            if inQuote { lastClose = i }
            inQuote.toggle()
        }
        return firstUnquotedComma(s, from: lastClose.map { $0 + 1 } ?? s.startIndex)
    }

    private static func firstUnquotedComma(_ s: ArraySlice<UInt8>, from start: Int) -> Int? {
        var inQuote = false
        var i = start
        while i < s.endIndex {
            let c = s[i]
            if c == UInt8(ascii: "\"") { inQuote.toggle() }
            else if c == UInt8(ascii: ","), !inQuote { return i }
            i += 1
        }
        return nil
    }

    /// `key="value with spaces" other=bare` → lower-cased keys. Bare tokens without '=' are returned separately.
    static func attributes(_ s: ArraySlice<UInt8>) -> (attrs: [String: String], bare: [String]) {
        var attrs: [String: String] = [:]
        var bare: [String] = []
        var i = s.startIndex
        let end = s.endIndex
        while i < end {
            while i < end, isSpace(s[i]) { i += 1 }
            guard i < end else { break }
            let tokenStart = i
            while i < end, !isSpace(s[i]), s[i] != UInt8(ascii: "=") { i += 1 }
            if i >= end || s[i] != UInt8(ascii: "=") {
                bare.append(string(s[tokenStart..<i]))
                continue
            }
            let key = string(s[tokenStart..<i]).lowercased()
            i += 1
            while i < end, isSpace(s[i]) { i += 1 }
            guard i < end else { attrs[key] = ""; break }
            let quote = s[i]
            if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                let valueStart = i + 1
                // The closing quote is one followed by the end or by another `key=`; this keeps values
                // with stray inner quotes (tvg-name="The "Best" Channel") intact.
                var close: Int?
                var firstQuote: Int?
                var j = valueStart
                while j < end {
                    if s[j] == quote {
                        if firstQuote == nil { firstQuote = j }
                        if startsNextAttribute(s, after: j) { close = j; break }
                    }
                    j += 1
                }
                let stop = close ?? firstQuote ?? end
                attrs[key] = string(s[valueStart..<stop])
                i = min(stop + 1, end)
            } else {
                let valueStart = i
                while i < end, !isSpace(s[i]) { i += 1 }
                attrs[key] = string(s[valueStart..<i])
            }
        }
        return (attrs, bare)
    }

    /// True when the quote at `index` is followed by nothing, or by whitespace and a `key=` token.
    private static func startsNextAttribute(_ s: ArraySlice<UInt8>, after index: Int) -> Bool {
        var i = index + 1
        let end = s.endIndex
        guard i < end else { return true }
        guard isSpace(s[i]) else { return false }
        while i < end, isSpace(s[i]) { i += 1 }
        guard i < end else { return true }
        let start = i
        while i < end {
            let c = s[i]
            let isWord = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 45 || c == 95 || c == 46
            if !isWord { break }
            i += 1
        }
        return i > start && i < end && s[i] == UInt8(ascii: "=")
    }

    // MARK: Options

    private static func captureVLCOpt(_ rest: ArraySlice<UInt8>, into attrs: inout [String: String]) {
        guard let eq = rest.firstIndex(of: UInt8(ascii: "=")) else { return }
        let key = string(rest[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
        var value = string(rest[(eq + 1)...]).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") { value.removeFirst() }
        if value.hasSuffix("\"") { value.removeLast() }
        guard !value.isEmpty else { return }
        switch key {
        case "http-user-agent": attrs["vlcopt-user-agent"] = value
        case "http-referrer", "http-referer": attrs["vlcopt-referrer"] = value
        case "http-cookie": attrs["vlcopt-cookie"] = value
        default: break
        }
    }

    /// `http://host/stream.m3u8|User-Agent=Foo&Referer=https%3A%2F%2Fbar`
    private static func capturePipeOpts(_ rest: ArraySlice<UInt8>, into attrs: inout [String: String]) {
        for pair in string(rest).split(separator: "&") {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = pair[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let rawValue = pair[pair.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let value = rawValue.removingPercentEncoding ?? rawValue
            guard !value.isEmpty else { continue }
            switch key {
            case "user-agent": if attrs["vlcopt-user-agent"] == nil { attrs["vlcopt-user-agent"] = value }
            case "referer", "referrer": if attrs["vlcopt-referrer"] == nil { attrs["vlcopt-referrer"] = value }
            case "cookie": if attrs["vlcopt-cookie"] == nil { attrs["vlcopt-cookie"] = value }
            default: break
            }
        }
    }

    // MARK: Guide address derivation

    /// For Xtream-style `get.php` links the guide lives at `xmltv.php` with the same credentials.
    static func derivedEPGURLs(fromPlaylistURL playlistURL: String) -> [String] {
        guard let comps = URLComponents(string: playlistURL), let scheme = comps.scheme, let host = comps.host else { return [] }
        let path = comps.path.lowercased()
        guard path.hasSuffix("get.php") || path.hasSuffix("player_api.php") else { return [] }
        let items = comps.queryItems ?? []
        guard let user = items.first(where: { $0.name == "username" })?.value, !user.isEmpty,
              let pass = items.first(where: { $0.name == "password" })?.value, !pass.isEmpty else { return [] }
        var base = URLComponents()
        base.scheme = scheme
        base.host = host
        base.port = comps.port
        var xmltv = base
        xmltv.path = "/xmltv.php"
        xmltv.queryItems = [URLQueryItem(name: "username", value: user), URLQueryItem(name: "password", value: pass)]
        var getPHP = base
        getPHP.path = "/get.php"
        getPHP.queryItems = [URLQueryItem(name: "username", value: user), URLQueryItem(name: "password", value: pass),
                             URLQueryItem(name: "type", value: "epg")]
        return [xmltv.string, getPHP.string].compactMap { $0 }
    }
}

private extension String {
    var m3uTrimmedOrNil: String? {
        let t = trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
}
