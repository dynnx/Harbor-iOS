import Foundation

struct XMLTVResult: Sendable {
    /// Programmes per XMLTV channel id, unsorted.
    var programmes: [String: [EPGProgramme]] = [:]
    /// `<display-name>` values per XMLTV channel id.
    var displayNames: [String: [String]] = [:]
    var programmeCount = 0

    mutating func merge(_ other: XMLTVResult) {
        for (id, list) in other.programmes { programmes[id, default: []].append(contentsOf: list) }
        for (id, names) in other.displayNames {
            for n in names where !(displayNames[id]?.contains(n) ?? false) { displayNames[id, default: []].append(n) }
        }
        programmeCount += other.programmeCount
    }
}

/// Which guide channels to keep. A provider guide can cover 20k channels; only the ones in the playlist matter.
struct XMLTVChannelFilter: Sendable {
    var ids: Set<String>
    var nameKeys: Set<String>
    /// Seconds of past programmes to keep, for channels that can replay them. By guide id or name key.
    var archive: [String: Int] = [:]
    let channelCount: Int

    /// Past programmes kept at most, however deep the provider's archive is.
    static let maxArchive = 7 * 86_400
    /// For channels with an archive of unknown depth.
    static let defaultArchive = 3 * 86_400

    /// `matched` maps channel ids to the guide channel picked for them by hand.
    init(channels: [LiveChannel], matched: [String: String] = [:]) {
        var ids = Set<String>(), keys = Set<String>(), kept: [String: Int] = [:]
        for ch in channels {
            let behind = LiveCatchup.isAvailable(for: ch)
                ? ch.catchupDays.map { min($0 * 86_400, Self.maxArchive) } ?? Self.defaultArchive : 0
            func note(_ key: String) { if behind > 0 { kept[key] = max(kept[key] ?? 0, behind) } }
            if let id = matched[ch.id] { ids.insert(id); note(id) }
            if let id = ch.tvgID, !id.isEmpty { ids.insert(id); note(id) }
            let strict = LiveTVText.nameKey(ch.name)
            if strict.count >= 3 { keys.insert(strict); note(strict) }
            let loose = LiveTVText.looseKey(ch.name)
            if loose.count >= 3 { keys.insert(loose); note(loose) }
        }
        channelCount = channels.count
        self.ids = ids
        self.nameKeys = keys
        self.archive = kept
    }
}

/// Streaming XMLTV reader on `XMLParser` (SAX). Keeps only programmes inside the time window.
final class XMLTVParser: NSObject, XMLParserDelegate {
    /// Guide window relative to now: two hours back (more for channels with catch-up), at least a day and a half ahead.
    static let lookBehind = 2 * 3600
    static let lookAhead = 36 * 3600
    /// A short channel list gets up to a week, a long one less, so a guide stays near 60,000 programmes in memory and on disk
    /// (about 40 a day for each channel).
    static func lookAhead(channels: Int) -> Int { min(max(60_000 / (max(channels, 1) * 40) * 86_400, lookAhead), 7 * 86_400) }
    private static let maxDescriptionLength = 600

    private let now: Int
    private let windowEnd: Int
    private let filter: XMLTVChannelFilter?
    private var result = XMLTVResult()

    /// Seconds of past programmes to keep per guide channel; -1 leaves the channel out.
    private var keepDecision: [String: Int] = [:]
    private var sawChannelElements = false

    // Element state
    private var channelID: String?
    private var programmeChannel: String?
    private var programmeStart = 0
    private var programmeEnd = 0
    private var title: String?
    private var desc: String?
    private var category: String?
    private var capturing = false
    private var text = ""

    init(now: Date = Date(), filter: XMLTVChannelFilter? = nil) {
        let t = Int(now.timeIntervalSince1970)
        self.now = t
        windowEnd = t + (filter.map { Self.lookAhead(channels: $0.channelCount) } ?? Self.lookAhead)
        self.filter = filter
    }

    static func parse(data: Data, now: Date = Date(), filter: XMLTVChannelFilter? = nil) throws -> XMLTVResult {
        let payload = Gzip.isGzipped(data) ? try Gzip.inflate(data) : data
        return try run(XMLParser(data: payload), now: now, filter: filter)
    }

    /// Parses a file from disk through an input stream; gzip'd files are inflated to a sibling temp file first.
    static func parse(fileAt url: URL, now: Date = Date(), filter: XMLTVChannelFilter? = nil) throws -> XMLTVResult {
        var source = url
        var temp: URL?
        if Gzip.isGzippedFile(at: url) {
            let inflated = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".xml")
            try Gzip.inflateFile(at: url, to: inflated)
            source = inflated
            temp = inflated
        }
        defer { if let temp { try? FileManager.default.removeItem(at: temp) } }
        guard let stream = InputStream(url: source) else { throw LiveTVError.guideUnavailable }
        return try run(XMLParser(stream: stream), now: now, filter: filter)
    }

    private static func run(_ parser: XMLParser, now: Date, filter: XMLTVChannelFilter?) throws -> XMLTVResult {
        let delegate = XMLTVParser(now: now, filter: filter)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        let ok = parser.parse()
        // A truncated download still yields everything up to the cut; only fail when nothing was read.
        if !ok, delegate.result.programmeCount == 0, delegate.result.displayNames.isEmpty {
            throw parser.parserError ?? LiveTVError.guideUnavailable
        }
        return delegate.result
    }

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        switch name {
        case "programme":
            programmeChannel = nil
            guard let channel = attributes["channel"], !channel.isEmpty,
                  let start = attributes["start"].flatMap(Self.parseTime),
                  let stop = attributes["stop"].flatMap(Self.parseTime),
                  stop > start, start < windowEnd, stop > now - XMLTVChannelFilter.maxArchive else { return }
            let behind = lookBehind(channel)
            guard behind >= 0, stop > now - behind else { return }
            programmeChannel = channel
            programmeStart = start
            programmeEnd = stop
            title = nil; desc = nil; category = nil
        case "channel":
            sawChannelElements = true
            channelID = attributes["id"]
        case "title":
            if programmeChannel != nil, title == nil { beginCapture() }
        case "desc":
            if programmeChannel != nil, desc == nil { beginCapture() }
        case "category":
            if programmeChannel != nil, category == nil { beginCapture() }
        case "display-name":
            if channelID != nil { beginCapture() }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if capturing, let s = String(data: CDATABlock, encoding: .utf8) { text += s }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "programme":
            if let channel = programmeChannel {
                result.programmes[channel, default: []].append(EPGProgramme(
                    start: programmeStart, end: programmeEnd, title: title ?? "Untitled", desc: desc, category: category))
                result.programmeCount += 1
            }
            programmeChannel = nil
            capturing = false
        case "channel":
            channelID = nil
            capturing = false
        case "title":
            if capturing { title = endCapture() }
        case "desc":
            if capturing {
                if let d = endCapture() {
                    desc = d.count > Self.maxDescriptionLength ? String(d.prefix(Self.maxDescriptionLength)) + "…" : d
                }
            }
        case "category":
            if capturing { category = endCapture() }
        case "display-name":
            if capturing, let id = channelID, let n = endCapture() {
                if !(result.displayNames[id]?.contains(n) ?? false) { result.displayNames[id, default: []].append(n) }
                keepDecision[id] = nil
            }
        default:
            break
        }
    }

    private func beginCapture() {
        capturing = true
        text.removeAll(keepingCapacity: true)
    }

    private func endCapture() -> String? {
        capturing = false
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func lookBehind(_ channel: String) -> Int {
        guard let filter else { return Self.lookBehind }
        if let known = keepDecision[channel] { return known }
        var keep = filter.ids.contains(channel)
        var behind = filter.archive[channel] ?? 0
        if !keep {
            // Files that list programmes before (or without) their <channel> blocks can't be matched by
            // display name yet, so keep everything rather than drop a channel that would have matched.
            if !sawChannelElements { return Self.lookBehind }
            for name in (result.displayNames[channel] ?? []) + [channel] {
                for key in [LiveTVText.nameKey(name), LiveTVText.looseKey(name)] where key.count >= 3 && filter.nameKeys.contains(key) {
                    keep = true
                    behind = max(behind, filter.archive[key] ?? 0)
                }
            }
        }
        let decision = keep ? max(behind, Self.lookBehind) : -1
        keepDecision[channel] = decision
        return decision
    }

    // MARK: Time

    /// "20261212183000 +0100" → Unix seconds. Seconds and offset are optional; no offset means UTC.
    static func parseTime(_ s: String) -> Int? {
        var digits = [Int]()
        digits.reserveCapacity(14)
        var sign = 0
        var offsetDigits = [Int]()
        for u in s.utf8 {
            if sign == 0 {
                if u >= 48, u <= 57 {
                    if digits.count < 14 { digits.append(Int(u) - 48) } else { return nil }
                } else if u == UInt8(ascii: "+") { sign = 1 }
                else if u == UInt8(ascii: "-") { sign = -1 }
                else if u == 32 || u == 9 { continue }
                else { break }
            } else {
                if u >= 48, u <= 57 { if offsetDigits.count < 4 { offsetDigits.append(Int(u) - 48) } }
                else if u == UInt8(ascii: ":") { continue }
                else { break }
            }
        }
        guard digits.count == 12 || digits.count == 14 else { return nil }
        func num(_ from: Int, _ len: Int) -> Int { digits[from..<(from + len)].reduce(0) { $0 * 10 + $1 } }
        let year = num(0, 4), month = num(4, 2), day = num(6, 2)
        let hour = num(8, 2), minute = num(10, 2), second = digits.count == 14 ? num(12, 2) : 0
        guard (1...12).contains(month), (1...31).contains(day), hour < 25, minute < 60, second < 62 else { return nil }
        var offset = 0
        if sign != 0, offsetDigits.count == 4 {
            offset = sign * ((offsetDigits[0] * 10 + offsetDigits[1]) * 3600 + (offsetDigits[2] * 10 + offsetDigits[3]) * 60)
        }
        // Days from civil (Howard Hinnant), no Calendar needed.
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        return days * 86_400 + hour * 3600 + minute * 60 + second - offset
    }
}
