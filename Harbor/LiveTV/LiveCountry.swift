import Foundation

/// Country a group belongs to, read from its leading tag ("US | Sports", "🇬🇧 News", "DE: Kino").
struct LiveCountry: Hashable, Identifiable, Sendable {
    /// ISO 3166-1 alpha-2, or a regional bucket: LATINO, EXYU, ARABIC, NORDIC, AFRICA.
    var code: String
    var name: String
    /// Short label for a chip ("UK", "LAT").
    var short: String
    var count: Int = 0
    var id: String { code }

    /// Flag image for real countries (flagcdn, as upstream uses); nil for regional buckets.
    var flagURL: URL? {
        code.count == 2 ? URL(string: "https://flagcdn.com/w40/\(code.lowercased()).png") : nil
    }

    init(code: String, count: Int = 0) {
        self.code = code
        name = LiveCountryTable.names[code] ?? code
        short = LiveCountryTable.shorts[code] ?? code
        self.count = count
    }

    private static let separators = Set("|/:►▶▷»>[]{}()".unicodeScalars)
    private static let restLead = Set(" \t|/:►▶▷»>-–—".unicodeScalars)

    private static func lookup(_ raw: String) -> String? {
        var key = String.UnicodeScalarView()
        for scalar in raw.uppercased().unicodeScalars where (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 48 && scalar.value <= 57) {
            key.append(scalar)
        }
        return key.isEmpty ? nil : LiveCountryTable.aliases[String(key)]
    }

    private static func flagCode(_ value: String) -> String? {
        var letters = ""
        for scalar in value.unicodeScalars.prefix(4) where scalar.value >= 0x1F1E6 && scalar.value <= 0x1F1FF {
            letters.unicodeScalars.append(Unicode.Scalar(65 + scalar.value - 0x1F1E6)!)
        }
        return letters.count >= 2 ? LiveCountryTable.aliases[String(letters.prefix(2))] : nil
    }

    static func detect(group: String?) -> LiveCountry? {
        guard let group, !group.isEmpty else { return nil }
        if let code = flagCode(group) { return LiveCountry(code: code) }
        var candidates: [String] = []
        let segments = group.unicodeScalars.split(whereSeparator: separators.contains)
            .map { String(String.UnicodeScalarView($0)).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = segments.first {
            candidates.append(first)
            if let word = first.split(whereSeparator: \.isWhitespace).first { candidates.append(String(word)) }
        }
        if let word = group.split(whereSeparator: \.isWhitespace).first { candidates.append(String(word)) }
        for candidate in candidates {
            if let code = lookup(candidate) { return LiveCountry(code: code) }
        }
        return nil
    }

    static func detect(_ channel: LiveChannel) -> LiveCountry? {
        if let found = detect(group: channel.group) { return found }
        if let declared = channel.attrs["tvg-country"],
           let first = declared.split(whereSeparator: { $0 == ";" || $0 == "," || $0.isWhitespace }).first,
           let code = lookup(String(first)) {
            return LiveCountry(code: code)
        }
        return nil
    }

    /// "US | Sports" → "Sports". Groups without a recognised country tag come back trimmed.
    static func stripPrefix(_ group: String) -> String {
        let trimmed = group.trimmingCharacters(in: .whitespaces)
        let scalars = group.unicodeScalars
        if let index = scalars.firstIndex(where: separators.contains) {
            let head = String(scalars[..<index])
            if lookup(head) != nil || flagCode(head) != nil {
                let rest = scalars[scalars.index(after: index)...].drop(while: restLead.contains)
                let text = String(String.UnicodeScalarView(rest)).trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? trimmed : text
            }
        }
        if let space = trimmed.firstIndex(where: \.isWhitespace), lookup(String(trimmed[..<space])) != nil {
            let rest = trimmed[space...].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return rest }
        }
        return trimmed
    }

    /// Channels bucketed by country, and the countries by channel count (largest first).
    static func index(_ channels: [LiveChannel]) -> (byCountry: [String: [LiveChannel]], countries: [LiveCountry]) {
        var groupCache: [String: String?] = [:]
        var byCountry: [String: [LiveChannel]] = [:]
        for channel in channels {
            let key = channel.group ?? ""
            var code: String?
            if let cached = groupCache[key] { code = cached } else {
                code = detect(group: channel.group)?.code
                groupCache[key] = code
            }
            if code == nil, channel.attrs["tvg-country"] != nil { code = detect(channel)?.code }
            guard let code else { continue }
            byCountry[code, default: []].append(channel)
        }
        let countries = byCountry.map { LiveCountry(code: $0.key, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.code < $1.code }
        return (byCountry, countries)
    }
}
