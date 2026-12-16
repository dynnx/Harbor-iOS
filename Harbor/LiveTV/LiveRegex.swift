import Foundation

/// A compiled pattern. The matching rules are shared with Harbor on the Apple TV and the Mac, where they are regular expressions too.
struct LiveRegex: @unchecked Sendable {
    let regex: NSRegularExpression

    init(_ pattern: String, caseInsensitive: Bool = false) {
        // Patterns are compile-time constants; an invalid one is a programming error caught on first use.
        regex = try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    func matches(_ string: String) -> Bool {
        regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil
    }

    /// Capture groups of the first match (index 0 is the whole match); nil entries are groups that did not participate.
    func groups(_ string: String) -> [String?]? {
        guard let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: string).map { String(string[$0]) }
        }
    }

    func firstRange(_ string: String) -> Range<String.Index>? {
        guard let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) else { return nil }
        return Range(match.range, in: string)
    }

    func replacing(_ string: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: string, range: NSRange(string.startIndex..., in: string), withTemplate: template)
    }

    /// Replace only the first match (JavaScript `replace` with a non-global pattern).
    func replacingFirst(_ string: String, with replacement: String) -> String {
        guard let range = firstRange(string) else { return string }
        return string.replacingCharacters(in: range, with: replacement)
    }

    func replacing(_ string: String, _ transform: ([String?]) -> String) -> String {
        let ns = string as NSString
        let all = regex.matches(in: string, range: NSRange(location: 0, length: ns.length))
        guard !all.isEmpty else { return string }
        var out = "", cursor = 0
        for match in all {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let groups: [String?] = (0..<match.numberOfRanges).map {
                let r = match.range(at: $0)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            out += transform(groups)
            cursor = match.range.location + match.range.length
        }
        return out + ns.substring(from: cursor)
    }
}
