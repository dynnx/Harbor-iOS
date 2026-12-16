import Foundation

struct LiveNetworkDefinition: Sendable {
    let id: String
    let displayName: String
    let match: LiveRegex
    let exclude: LiveRegex?
    /// Bloom bits (see `LiveNameBloom`) of a literal every match must contain, one per alternative of the pattern.
    /// Nil when some alternative has no usable literal, in which case every channel is tested.
    let anchors: [Int]?

    init(_ id: String, _ displayName: String, _ match: String, exclude: String? = nil) {
        self.id = id; self.displayName = displayName
        self.match = LiveRegex(match, caseInsensitive: true)
        self.exclude = exclude.map { LiveRegex($0, caseInsensitive: true) }
        anchors = LiveNameBloom.anchors(forPattern: match)
    }
}

/// A 1024-bit fingerprint of the letter/digit bigrams and trigrams in a channel name.
///
/// Matching ~150 network patterns against every channel is the most expensive step of building a lineup. Each
/// pattern needs some literal ("espn", "nat", "geo") to be present, so a channel whose fingerprint lacks the
/// literal's leading n-gram cannot match and never reaches the regex engine. False positives only cost a regex test.
enum LiveNameBloom {
    static let words = 16

    private static func bit(_ a: UInt8, _ b: UInt8) -> Int { (Int(a) &* 131 &+ Int(b) &* 31 &+ 7) & 1023 }
    private static func bit(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> Int { (((Int(a) &* 961 &+ Int(b) &* 31 &+ Int(c)) &* 2_654_435_761) >> 7) & 1023 }

    /// Appends the fingerprint of `text` (16 words) to `out`.
    static func append(_ text: String, to out: inout [UInt64]) {
        let base = out.count
        out.append(contentsOf: repeatElement(0, count: words))
        var previous: UInt8 = 0, beforePrevious: UInt8 = 0
        for var byte in text.utf8 {
            if byte >= 65 && byte <= 90 { byte |= 0x20 }
            guard (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) else { previous = 0; beforePrevious = 0; continue }
            if previous != 0 {
                let two = bit(previous, byte)
                out[base + two >> 6] |= 1 << UInt64(two & 63)
                if beforePrevious != 0 {
                    let three = bit(beforePrevious, previous, byte)
                    out[base + three >> 6] |= 1 << UInt64(three & 63)
                }
            }
            beforePrevious = previous
            previous = byte
        }
    }

    static func contains(_ bit: Int, in blooms: [UInt64], at index: Int) -> Bool {
        blooms[index * words + bit >> 6] & (1 << UInt64(bit & 63)) != 0
    }

    /// For each top-level alternative of a (case-insensitive) pattern, the bit of the leading n-gram of its longest
    /// literal run. Groups, classes and escapes are skipped; a quantified character is not counted as literal.
    static func anchors(forPattern pattern: String) -> [Int]? {
        var alternatives: [[Character]] = [[]]
        var depth = 0, inClass = false, escaped = false
        for character in pattern {
            if escaped { alternatives[alternatives.count - 1] += ["\\", character]; escaped = false; continue }
            if character == "\\" { escaped = true; continue }
            if inClass { if character == "]" { inClass = false } }
            else if character == "[" { inClass = true }
            else if character == "(" { depth += 1 }
            else if character == ")" { depth -= 1 }
            else if character == "|", depth == 0 { alternatives.append([]); continue }
            alternatives[alternatives.count - 1].append(character)
        }
        var bits: [Int] = []
        for alternative in alternatives {
            var best: [UInt8] = [], run: [UInt8] = []
            func commit() { if run.count > best.count { best = run }; run = [] }
            depth = 0; inClass = false
            var index = 0
            while index < alternative.count {
                let character = alternative[index]
                index += 1
                if character == "\\" { index += 1; commit(); continue }
                if inClass { if character == "]" { inClass = false }; continue }
                if character == "[" { inClass = true; commit(); continue }
                if character == "(" { depth += 1; commit(); continue }
                if character == ")" { depth -= 1; continue }
                if depth > 0 { continue }
                if let ascii = character.asciiValue, (ascii >= 97 && ascii <= 122) || (ascii >= 65 && ascii <= 90) || (ascii >= 48 && ascii <= 57) {
                    run.append(ascii >= 65 && ascii <= 90 ? ascii | 0x20 : ascii)
                } else {
                    if character == "?" || character == "*" || character == "{", !run.isEmpty { run.removeLast() }
                    commit()
                }
            }
            commit()
            guard best.count >= 2 else { return nil }
            bits.append(best.count >= 3 ? bit(best[0], best[1], best[2]) : bit(best[0], best[1]))
        }
        return bits
    }
}

struct LiveNetworkRowDefinition: Sendable {
    let id: String
    let title: String
    let networks: [LiveNetworkDefinition]
}

/// A well-known network matched to the best channel that carries it.
struct LiveNetwork: Identifiable, Sendable {
    /// Network id ("espn", "bbc-one").
    var id: String
    var displayName: String
    var channel: LiveChannel
}

/// One "Broadcast networks" / "News" / "Sports" section.
struct LiveNetworkRow: Identifiable, Sendable {
    var id: String
    var title: String
    var networks: [LiveNetwork]
}

/// Finds the major networks of the viewer's region inside a playlist, preferring the clean national HD feed
/// over backups, regional affiliates and "24/7" loops.
enum LiveTopNetworks {
    static func definitions(region: String) -> [LiveNetworkRowDefinition] {
        switch region.uppercased() {
        case "US", "USA": return LiveNetworkTable.us
        case "BR", "BRA": return LiveNetworkTable.br
        case "GB", "UK": return LiveNetworkTable.gb
        default: return []
        }
    }

    private static let regionGroupTokens: [String: [String]] = [
        "US": ["US", "USA", "AMERICAN"], "USA": ["US", "USA", "AMERICAN"],
        "BR": ["BR", "BRA", "BRASIL", "BRAZIL"], "BRA": ["BR", "BRA", "BRASIL", "BRAZIL"],
        "GB": ["UK", "GB", "BRITAIN", "BRITISH", "ENGLAND"], "UK": ["UK", "GB", "BRITAIN", "BRITISH", "ENGLAND"],
    ]

    /// Channels whose group names the region ("US | News"). Regions without a token list pass everything through.
    static func channels(_ channels: [LiveChannel], inRegion region: String) -> [LiveChannel] {
        guard let tokens = regionGroupTokens[region.uppercased()] else { return channels }
        let patterns = tokens.map { LiveRegex("\\b\($0)\\b") }
        var verdicts: [String: Bool] = [:]
        return channels.filter { channel in
            let group = channel.group
            if let known = verdicts[group] { return known }
            let upper = group.uppercased()
            let verdict = patterns.contains { $0.matches(upper) }
            verdicts[group] = verdict
            return verdict
        }
    }

    /// For each definition in order, the best-scoring unclaimed channel that matches it.
    static func resolve(_ channels: [LiveChannel], _ definitions: [LiveNetworkDefinition]) -> [LiveNetwork] {
        let candidates = channels[...]
        let haystacks = candidates.map { "\($0.name) \($0.group)" }
        var blooms: [UInt64] = []
        blooms.reserveCapacity(haystacks.count * LiveNameBloom.words)
        for haystack in haystacks { LiveNameBloom.append(haystack, to: &blooms) }
        var claimed = Set<Int>()
        var baseScores: [Int: Double] = [:]
        var out: [LiveNetwork] = []
        for definition in definitions {
            var best: Int?
            var bestScore = -Double.infinity
            for (index, haystack) in haystacks.enumerated() {
                if let anchors = definition.anchors, !anchors.contains(where: { LiveNameBloom.contains($0, in: blooms, at: index) }) { continue }
                guard !claimed.contains(index), definition.match.matches(haystack) else { continue }
                if let exclude = definition.exclude, exclude.matches(haystack) { continue }
                let name = candidates[candidates.startIndex + index].name
                let base = baseScores[index] ?? {
                    let value = baseScore(name)
                    baseScores[index] = value
                    return value
                }()
                let score = base + (definition.match.matches(name) ? 30 : 0)
                if score > bestScore { bestScore = score; best = index }
            }
            guard let best else { continue }
            claimed.insert(best)
            out.append(LiveNetwork(id: definition.id, displayName: definition.displayName, channel: candidates[candidates.startIndex + best]))
        }
        return out
    }

    /// The rows for a region, each resolved independently; rows with no match are dropped.
    /// Lists whose groups never name a country (the free ones, mostly) are searched whole.
    static func rows(_ channels: [LiveChannel], region: String) -> [LiveNetworkRow] {
        let definitions = definitions(region: region)
        guard !definitions.isEmpty else { return [] }
        let named = self.channels(channels, inRegion: region)
        let regional = named.isEmpty ? channels : named
        return definitions.compactMap { row in
            let networks = resolve(regional, row.networks)
            return networks.isEmpty ? nil : LiveNetworkRow(id: row.id, title: row.title, networks: networks)
        }
    }

    // MARK: Scoring

    private static let rules: [(LiveRegex, Double)] = [
        (LiveRegex(#"\("#), -25),
        (LiveRegex(#"\s[A-Z]{2}\s"#), -12),
        (LiveRegex(#"\b(HD|FHD|UHD|4K)\b"#, caseInsensitive: true), 5),
        (LiveRegex(#"east\s+coast|west\s+coast|east|west"#, caseInsensitive: true), 3),
        (LiveRegex(#"24/7"#, caseInsensitive: true), -8),
        (LiveRegex(#"\b(NEW YORK|NYC)\b"#, caseInsensitive: true), 22),
        (LiveRegex(#"\bNATIONAL\b"#, caseInsensitive: true), 30),
        (LiveRegex(#"\b(LOS ANGELES|LA)\b"#, caseInsensitive: true), 12),
        (LiveRegex(#"\blive\s+now\b"#, caseInsensitive: true), -30),
        (LiveRegex(#"\b(raw|backup|feed|mirror|secondary)\b"#, caseInsensitive: true), -25),
        (LiveRegex(#"\balt\b|\baltern"#, caseInsensitive: true), -20),
        (LiveRegex(#"\bstream\s*\d+\b|\bs\d+\b"#, caseInsensitive: true), -15),
        (LiveRegex(#"\b(test|tmp|temp)\b"#, caseInsensitive: true), -30),
    ]

    /// The definition-independent part of the channel score: HD and national feeds up, backups,
    /// parenthesised variants and long names down. A name that itself matches the network adds 30 on top.
    private static func baseScore(_ name: String) -> Double {
        var score = 100.0
        for (pattern, delta) in rules where pattern.matches(name) { score += delta }
        return score - Double(name.utf16.count) * 0.05
    }
}
