import Foundation

/// Compiled-once regular expression. Stands in for the Rust `regex` crate's `Lazy<Regex>` statics.
///
/// Patterns are copied from the Rust source; the only systematic edits are `$` -> `\z` in
/// non-multiline patterns (ICU's `$` also matches before a trailing line break, Rust's does not)
/// and `\u{..}` -> `\x{..}` escapes. Offsets are UTF-16 (NSString) where Rust uses UTF-8 bytes;
/// they are only ever compared with each other or used to slice the same string.
final class Rx: @unchecked Sendable {
    let re: NSRegularExpression

    init(_ pattern: String) {
        do {
            re = try NSRegularExpression(pattern: pattern, options: [])
        } catch {
            fatalError("StreamEngine: bad regex \(pattern): \(error)")
        }
    }

    @inline(__always)
    func test(_ t: Txt) -> Bool {
        re.rangeOfFirstMatch(in: t.s, options: [], range: NSRange(location: 0, length: t.len)).location != NSNotFound
    }

    /// Range of the first match (Rust `find`).
    @inline(__always)
    func find(_ t: Txt) -> NSRange? {
        let r = re.rangeOfFirstMatch(in: t.s, options: [], range: NSRange(location: 0, length: t.len))
        return r.location == NSNotFound ? nil : r
    }

    /// First match with capture groups (Rust `captures`).
    @inline(__always)
    func captures(_ t: Txt) -> NSTextCheckingResult? {
        re.firstMatch(in: t.s, options: [], range: NSRange(location: 0, length: t.len))
    }

    /// All non-overlapping matches (Rust `find_iter` / `captures_iter`).
    func all(_ t: Txt) -> [NSTextCheckingResult] {
        re.matches(in: t.s, options: [], range: NSRange(location: 0, length: t.len))
    }

    func replaceAll(_ s: String, with template: String = "") -> String {
        re.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length),
                                    withTemplate: template)
    }

    func test(_ s: String) -> Bool { test(Txt(s)) }
}

/// A string prepared for repeated regex matching (bridged once, length cached).
struct Txt {
    let s: String
    let ns: NSString
    let len: Int

    init(_ string: String) {
        // Back the text with UTF-16 storage so every regex call reads it without transcoding.
        let units = Array(string.utf16)
        let n = NSString(characters: units, length: units.count)
        ns = n
        s = n as String
        len = units.count
    }

    @inline(__always) func sub(_ r: NSRange) -> String { ns.substring(with: r) }
    @inline(__always) func from(_ i: Int) -> String { i >= len ? "" : ns.substring(from: i) }
    /// Capture group `i` of `m`, or nil when the group did not participate.
    @inline(__always) func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
        let r = m.range(at: i)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }
    var isEmpty: Bool { len == 0 }
}
