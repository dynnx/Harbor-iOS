import Foundation

// Swift port of `harbor-core/src/trust.rs` (fake / mismatch rejection). Constants are copied verbatim.

enum StreamTrust {
    static let kib: Int64 = 1024
    static let mib: Int64 = kib * 1024
    static let gib: Int64 = mib * 1024

    static let tinyStubFloor: Int64 = 5 * mib

    private static func pick(_ t: (Int64, Int64, Int64), _ inCinema: Bool, _ older: Bool) -> Int64 {
        older ? t.2 : (inCinema ? t.0 : t.1)
    }

    static func movieMinSize(_ r: Resolution, inCinema: Bool, older: Bool) -> Int64 {
        let t: (Int64, Int64, Int64)
        switch r {
        case .uhd: t = (2560 * mib, 1536 * mib, 600 * mib)
        case .p1080: t = ((gib * 6 + 4) / 5, 700 * mib, 250 * mib)   // Rust `(GIB * 6).div_ceil(5)`
        case .p720: t = (600 * mib, 400 * mib, 120 * mib)
        case .p480: t = (250 * mib, 150 * mib, 50 * mib)
        case .sd: t = (200 * mib, 100 * mib, 25 * mib)
        }
        return pick(t, inCinema, older)
    }

    static func episodeMinSize(_ r: Resolution, inCinema: Bool, older: Bool) -> Int64 {
        let t: (Int64, Int64, Int64)
        switch r {
        case .uhd: t = (1024 * mib, 600 * mib, 200 * mib)
        case .p1080: t = (400 * mib, 250 * mib, 100 * mib)
        case .p720: t = (200 * mib, 120 * mib, 40 * mib)
        case .p480: t = (80 * mib, 50 * mib, 12 * mib)
        case .sd: t = (50 * mib, 30 * mib, 8 * mib)
        }
        return pick(t, inCinema, older)
    }

    static func animeEpisodeMinSize(_ r: Resolution, inCinema: Bool, older: Bool) -> Int64 {
        let t: (Int64, Int64, Int64)
        switch r {
        case .uhd: t = (600 * mib, 400 * mib, 150 * mib)
        case .p1080: t = (220 * mib, 150 * mib, 50 * mib)
        case .p720: t = (100 * mib, 60 * mib, 20 * mib)
        case .p480: t = (40 * mib, 28 * mib, 8 * mib)
        case .sd: t = (25 * mib, 18 * mib, 5 * mib)
        }
        return pick(t, inCinema, older)
    }

    static let filenameBlacklist = [".exe", ".zip", ".rar", ".lnk", ".scr", ".bat", ".iso", ".img"]

    static let shortFormatRx = Rx(#"(?i)\b(short|shorts|mini|mini[\s.\-_]?episode|ova|special|specials|skit|sketch|chibi|micro|webisode|vignette|interlude)\b"#)
    static let placeholderBannerRx = Rx(#"(?i)(?:\x{1F6AB}|\x{26A0}\x{FE0F}?|\x{2757}|\x{2139}\x{FE0F}?)\s*(?:no\s+streams?\s+(?:found|available)|streams?\s+filtered|streams?\s+blocked|filtered)"#)
    static let statusLineRx = Rx(#"(?i)\b(?:expires?\s+in|days?\s+left|premium\s+(?:active|expir(?:ed|ing))|api\s+limit|quota\s+used)\b"#)
    static let videoExtRx = Rx(#"(?i)\.(mkv|mp4|m4v|avi|webm|mov|ts)(\?|\z)"#)
    static let trailerRx = Rx(#"(?i)(?:^|[^a-z0-9])(?:trailer|teaser|tlr|trl|tra(?:iler)?|sneak[\s.\-_]?peek|preview|behind[\s.\-_]?the[\s.\-_]?scenes|featurette|making[\s.\-_]?of|deleted[\s.\-_]?scene|bloopers?|gag[\s.\-_]?reel|extras?|promo)(?:\z|[^a-z0-9])"#)
    static let fakeStudioRx = Rx(#"(?i)(?:^|[^a-z0-9])(?:dragon[\s._\-]?money|telesynch)(?:\z|[^a-z0-9])"#)
    static let sequelTailRx = Rx(#"(?i)(?:\s|^)(\d{1,2}|[ivx]+)\s*\z"#)
    static let numberNameTailRx = Rx(#"(?i)(?:\bno\.?|\bnr\.?|\bnumber|#|n°|№)\s*(?:\d{1,2}|[ivx]+)\s*\z"#)
    static let yearParenRx = Rx(#"\(\d{4}\)"#)
    static let partWordRx = Rx(#"(?i)\b(part|chapter|vol|volume)\b"#)
    static let fakeGroups: Set<String> = ["LAMA", "DJT", "TELLY", "RUDE", "TELESYNC", "TELESYNCH", "DRAGONMONEY"]

    static let titleStopwords: Set<String> = [
        "the", "a", "an", "of", "and", "in", "to", "for", "on", "at", "by", "is", "or", "as",
        "from", "with", "into", "movie", "film",
    ]

    static func romanToNum(_ s: String) -> Int? {
        switch s {
        case "ii": 2
        case "iii": 3
        case "iv": 4
        case "v": 5
        case "vi": 6
        case "vii": 7
        case "viii": 8
        case "ix": 9
        case "x": 10
        default: nil
        }
    }

    // MARK: apply_trust

    static func applyTrust(_ streams: [ParsedStream], _ opts: TrustOptions,
                           now: Date = Date()) -> (keep: [ParsedStream], rejected: [RejectedStream]) {
        if opts.disabled { return (streams, []) }
        let nowMs = StreamDates.nowMs(now)
        let inCinema = isInCinemaWindow(opts.releaseDate, nowMs: nowMs)
        let older = isOlderCatalog(opts.releaseDate, expectedYear: opts.expectedYear, nowMs: nowMs)
        let currentYear = StreamDates.currentYear(nowMs: nowMs)
        let expected = ExpectedTitles(opts, currentYear: currentYear)

        var keep: [ParsedStream] = []
        keep.reserveCapacity(streams.count)
        var rejected: [RejectedStream] = []
        for s in streams {
            if let reason = checkOne(s, opts, expected: expected, inCinema: inCinema, older: older) {
                rejected.append(RejectedStream(parsed: s, reason: reason))
            } else {
                keep.append(s)
            }
        }
        return (keep, rejected)
    }

    /// Expected-title data that is identical for every stream, computed once per run.
    struct ExpectedTitles {
        struct Entry {
            let tokens: [String]
            let tokenSet: Set<String>
            let sequel: Int?
        }
        let primary: Entry?
        /// Primary title followed by the alternates (non-anime) or every anime title.
        let all: [Entry]
        let yearTolerance: Int

        init(_ opts: TrustOptions, currentYear: Int) {
            func entry(_ title: String) -> Entry {
                let tokens = StreamTrust.tokenize(title)
                return Entry(tokens: tokens, tokenSet: Set(tokens), sequel: StreamTrust.sequelMarker(title))
            }
            primary = opts.expectedTitle.map(entry)
            var list: [Entry] = []
            if !opts.isAnime, let p = primary { list.append(p) }
            for t in opts.expectedTitles where !t.isEmpty && (opts.isAnime || t != opts.expectedTitle) {
                // A name without usable words ("ワンピース", "DN") would match every release, so it can't vouch for one.
                let e = entry(t)
                if t == opts.expectedTitle || !e.tokens.isEmpty { list.append(e) }
            }
            // The same goes for a main title in another script, once a Latin name is there to check against.
            if list.count > 1, let p = primary, p.tokens.isEmpty, let title = opts.expectedTitle,
               !title.unicodeScalars.contains(where: { $0.isASCII && $0.properties.isAlphabetic }) {
                list.removeAll { $0.tokens.isEmpty }
            }
            if list.isEmpty, let p = primary { list.append(p) }
            all = list
            yearTolerance = StreamTrust.yearTolerance(expectedYear: opts.expectedYear, currentYear: currentYear)
        }
    }

    static func checkOne(_ s: ParsedStream, _ opts: TrustOptions, expected: ExpectedTitles,
                         inCinema: Bool, older: Bool) -> String? {
        let st = s.stream
        let strict = opts.strict
        // PORT NOTE: Rust also accepts an `nzbUrl` extra as playable; `AddonStream` has no such field.
        let hasPlayable = st.url != nil || st.infoHash != nil || st.ytId != nil || st.externalUrl != nil
        if !hasPlayable { return "no-playable-source" }

        let titleNameDesc = Txt("\(st.title ?? "") \(st.name ?? "") \(st.description ?? "")")
        if placeholderBannerRx.test(titleNameDesc) { return "addon-placeholder-banner" }
        if st.infoHash == nil, statusLineRx.test(titleNameDesc) {
            let urlIsVideo = st.url.map { videoExtRx.test($0) } ?? false
            if !urlIsVideo {
                let hasVideoSize = (st.behaviorHints?.videoSize ?? 0) != 0
                let hasFilename = !(st.behaviorHints?.filename ?? "").isEmpty
                if !hasVideoSize && !hasFilename { return "addon-status-card" }
            }
        }

        let filename = (st.behaviorHints?.filename ?? "").lowercased()
        let titleLower = (st.title ?? "").lowercased()
        let nameLower = (st.name ?? "").lowercased()
        let haystack = Txt("\(filename) \(titleLower) \(nameLower)")

        for ext in filenameBlacklist where filename.hasSuffix(ext) {
            return "suspicious-extension:\(ext)"
        }

        if trailerRx.test(haystack) { return "trailer-or-extra" }

        if let g = s.releaseGroupNormalized, fakeGroups.contains(g) { return "known-fake-group" }
        if fakeStudioRx.test(haystack) { return "known-fake-group" }

        if let sz = s.size, sz < tinyStubFloor { return "size-stub" }

        let isMovie = opts.kind == "movie"
        let isSeries = opts.kind == "series"
        var shortFormat: Bool?
        func isShortFormat() -> Bool {
            if let v = shortFormat { return v }
            let v = shortFormatRx.test(Txt("\(st.behaviorHints?.filename ?? "") \(st.title ?? "") \(st.name ?? "")"))
            shortFormat = v
            return v
        }

        if isMovie, let sz = s.size {
            if sz < movieMinSize(s.resolution, inCinema: inCinema, older: older) {
                return "movie-stub-too-small-for-\(s.resolution.label)"
            }
        }

        if isMovie && inCinema && !s.source.isTheater, let sz = s.size {
            let sizeMb = Int((Double(sz) / Double(mib)).rounded())
            if sz < 250 * mib { return "new-release-virus-\(sizeMb)mb" }
            if sz < 500 * mib && !isShortFormat() { return "new-release-stub-\(sizeMb)mb" }
        }

        if isMovie && !opts.isAnime && (s.seasonPack || s.season != nil || s.episode != nil) {
            return "series-result-for-movie"
        }

        if strict && isMovie && !opts.isAnime && inCinema && opts.expectedYear != nil && s.year == nil
            && s.source == .other && s.resolution == .sd {
            return "cinema-bare-untagged"
        }

        if strict && isMovie, expected.primary != nil, !s.parsedTitle.isEmpty,
           !anyTitleMatches(expected, parsed: s.parsedTitle, parsedYear: s.year, expectedYear: opts.expectedYear) {
            return "title-mismatch"
        }

        if strict && isMovie && inCinema, let sy = s.year, let ey = opts.expectedYear, sy != ey {
            return "cinema-year-mismatch:\(sy)-vs-\(ey)"
        }

        if strict && isMovie, let seq = expected.primary?.sequel, seq >= 2 {
            let hay = "\(filename) \(st.title ?? "")".lowercased()
            if !haystackHasSequelToken(hay, seq) { return "filename-missing-sequel" }
        }

        if strict && isMovie && inCinema {
            let webish = s.source == .webDl || s.source == .webRip || s.source == .bdRip || s.source == .hdRip
            if s.source == .bluRay || s.remux { return "fresh-cinema-fake-bluray" }
            if s.resolution == .uhd && webish { return "fresh-cinema-fake-4k-web" }
            if (s.resolution == .p1080 || s.resolution == .p720) && webish { return "fresh-cinema-fake-web" }
            if s.source == .hdtv && (s.resolution == .uhd || s.resolution == .p1080) { return "fresh-cinema-fake-hdtv" }
        }

        if isSeries, let sz = s.size, !isShortFormat() {
            let floor = opts.isAnime
                ? animeEpisodeMinSize(s.resolution, inCinema: inCinema, older: older)
                : episodeMinSize(s.resolution, inCinema: inCinema, older: older)
            if sz < floor { return "episode-stub-too-small-for-\(s.resolution.label)" }
        }

        if strict && isSeries && !opts.isAnime, expected.primary != nil, !s.parsedTitle.isEmpty,
           !anyTitleMatches(expected, parsed: s.parsedTitle, parsedYear: s.year, expectedYear: opts.expectedYear) {
            return "title-mismatch"
        }

        if strict && isSeries && opts.isAnime && !expected.all.isEmpty && !s.parsedTitle.isEmpty {
            let parsedTokens = tokenize(s.parsedTitle)
            let ok = expected.all.contains { titleTokensPresent($0, parsedTokens: parsedTokens) }
            if !ok { return "anime-title-mismatch" }
        }

        // A native library row's fileIdx is Harbor's own guess, so its filename is still checked.
        let hasFileIdx = st.fileIdx != nil && !st.addonId.hasSuffix("-library")

        // From the TypeScript twin (`trust.ts`); the Rust port carries `allow_season_packs` but never reads it.
        if strict && isSeries && !opts.isAnime && opts.expectedEpisode != nil && s.seasonPack
            && !opts.allowSeasonPacks && !hasFileIdx {
            return "season-pack-not-episode"
        }

        if strict && !opts.isAnime && !hasFileIdx && !s.seasonPack {
            if let es = opts.expectedSeason, let season = s.season, season != es {
                return "season-mismatch:\(season)-vs-\(es)"
            }
            if let ee = opts.expectedEpisode, let episode = s.episode,
               ee < episode || ee > (s.episodeEnd ?? episode) {
                return "episode-mismatch:\(episode)-vs-\(ee)"
            }
        }

        if s.scamScore >= 5 && !opts.allowCam && !older {
            return "scam-score-\(s.scamScore)"
        }

        return nil
    }

    // MARK: Title matching

    static func haystackHasSequelToken(_ haystack: String, _ expectedSeq: Int) -> Bool {
        let digit = String(expectedSeq)
        let romans = [2: "ii", 3: "iii", 4: "iv", 5: "v", 6: "vi", 7: "vii", 8: "viii", 9: "ix", 10: "x"]
        let words = [2: "two", 3: "three", 4: "four", 5: "five", 6: "six", 7: "seven", 8: "eight", 9: "nine", 10: "ten"]
        let roman = romans[expectedSeq]
        let word = words[expectedSeq]
        for tok in asciiWords(haystack) {
            if tok == digit || tok == roman || tok == word { return true }
        }
        return false
    }

    static func sequelMarker(_ title: String) -> Int? {
        let noYear = yearParenRx.replaceAll(title)
        let noPart = partWordRx.replaceAll(noYear)
        let trimmed = Txt(noPart.trimmingCharacters(in: .whitespacesAndNewlines))
        if numberNameTailRx.test(trimmed) { return nil }
        guard let m = sequelTailRx.captures(trimmed), let tok = trimmed.group(m, 1)?.lowercased() else { return nil }
        if tok.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard let n = Int(tok) else { return nil }
            return (2...20).contains(n) ? n : nil
        }
        return romanToNum(tok)
    }

    static func yearTolerance(expectedYear: Int?, currentYear: Int) -> Int {
        guard let ey = expectedYear else { return 1 }
        let age = currentYear - ey
        if age >= 30 { return 4 }
        if age >= 15 { return 3 }
        if age >= 5 { return 2 }
        return 1
    }

    /// PORT NOTE: Rust checks only `expected_title`. Here a non-anime stream also passes when it matches
    /// one of `StreamContext.alternateTitles` (original / localized title) - a deliberate superset.
    static func anyTitleMatches(_ expected: ExpectedTitles, parsed: String, parsedYear: Int?, expectedYear: Int?) -> Bool {
        let parsedSeq = sequelMarker(parsed)
        let parsedTokens = tokenize(parsed)
        for e in expected.all {
            if titleMatches(e, parsedSeq: parsedSeq, parsedTokens: parsedTokens, parsedYear: parsedYear,
                            expectedYear: expectedYear, yearTolerance: expected.yearTolerance) {
                return true
            }
        }
        return false
    }

    static func titleMatches(_ expected: ExpectedTitles.Entry, parsedSeq: Int?, parsedTokens: [String],
                             parsedYear: Int?, expectedYear: Int?, yearTolerance: Int) -> Bool {
        let expectedSeq = expected.sequel
        if let e = expectedSeq, let p = parsedSeq, e != p { return false }
        if expectedSeq != nil && parsedSeq == nil {
            guard let ey = expectedYear, let py = parsedYear else { return false }
            if abs(py - ey) > yearTolerance { return false }
        }
        if expectedSeq == nil, let ps = parsedSeq, ps >= 2 {
            guard let ey = expectedYear, let py = parsedYear else { return false }
            if abs(py - ey) > yearTolerance { return false }
        }

        let expectedTokens = expected.tokens
        if expectedTokens.isEmpty || parsedTokens.isEmpty { return true }
        let parsedSet = Set(parsedTokens)
        let overlap = countOverlap(expectedTokens, parsedSet)
        let reverseOverlap = countOverlap(parsedTokens, expected.tokenSet)
        let expectedRatio = Double(overlap) / Double(expectedTokens.count)
        let parsedRatio = Double(reverseOverlap) / Double(parsedTokens.count)
        if expectedTokens.count <= 2 && max(parsedTokens.count - overlap, 0) > 2 { return false }
        return expectedRatio >= 0.5 || parsedRatio >= 0.5 || overlap >= 2
    }

    /// Convenience wrapper with the Rust signature (used by tests).
    static func titleMatches(_ expected: String, _ parsed: String, parsedYear: Int?, expectedYear: Int?,
                             currentYear: Int = StreamDates.currentYear(nowMs: StreamDates.nowMs(Date()))) -> Bool {
        let tokens = tokenize(expected)
        let entry = ExpectedTitles.Entry(tokens: tokens, tokenSet: Set(tokens), sequel: sequelMarker(expected))
        return titleMatches(entry, parsedSeq: sequelMarker(parsed), parsedTokens: tokenize(parsed),
                            parsedYear: parsedYear, expectedYear: expectedYear,
                            yearTolerance: yearTolerance(expectedYear: expectedYear, currentYear: currentYear))
    }

    static func titleTokensPresent(_ expected: ExpectedTitles.Entry, parsedTokens: [String]) -> Bool {
        if expected.tokens.isEmpty || parsedTokens.isEmpty { return true }
        let overlap = countOverlap(expected.tokens, Set(parsedTokens))
        let reverseOverlap = countOverlap(parsedTokens, expected.tokenSet)
        let expectedRatio = Double(overlap) / Double(expected.tokens.count)
        let parsedRatio = Double(reverseOverlap) / Double(parsedTokens.count)
        return expectedRatio >= 0.5 || parsedRatio >= 0.5 || overlap >= 2
    }

    static func countOverlap(_ words: [String], _ lookup: Set<String>) -> Int {
        var hits = 0
        for w in words {
            if lookup.contains(w) { hits += 1; continue }
            if w.utf8.count < 4 { continue }
            for l in lookup where l.utf8.count >= 4 && (w.hasPrefix(l) || l.hasPrefix(w)) {
                hits += 1
                break
            }
        }
        return hits
    }

    /// Runs of `[a-z0-9]` (Rust `WORD_RX`), scanned by hand because it is on the hot path.
    static func asciiWords(_ text: String) -> [String] {
        var out: [String] = []
        var cur: [UInt8] = []
        for b in text.utf8 {
            if (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) {
                cur.append(b)
            } else if !cur.isEmpty {
                out.append(String(decoding: cur, as: UTF8.self))
                cur.removeAll(keepingCapacity: true)
            }
        }
        if !cur.isEmpty { out.append(String(decoding: cur, as: UTF8.self)) }
        return out
    }

    static func tokenize(_ text: String) -> [String] {
        let lower = text.lowercased()
        let stripped: String
        if lower.utf8.allSatisfy({ $0 < 0x80 }) {
            stripped = lower
        } else {
            // NFKD, then drop combining marks U+0300...U+036F.
            var view = String.UnicodeScalarView()
            for u in lower.decomposedStringWithCompatibilityMapping.unicodeScalars
            where !(0x0300...0x036F).contains(u.value) {
                view.append(u)
            }
            stripped = String(view)
        }
        return asciiWords(stripped).filter { $0.utf8.count >= 3 && !titleStopwords.contains($0) }
    }

    // MARK: Release windows

    static func isInCinemaWindow(_ releaseDate: String?, nowMs: Double) -> Bool {
        guard let s = releaseDate, let ts = StreamDates.dateOnlyMs(s) else { return false }
        let days = (nowMs - ts) / 86_400_000
        return days > -90 && days < 60
    }

    static func isOlderCatalog(_ releaseDate: String?, expectedYear: Int?, nowMs: Double) -> Bool {
        if let s = releaseDate, let ts = StreamDates.dateOnlyMs(s) {
            return (nowMs - ts) / 86_400_000 > 365 * 2
        }
        if let ey = expectedYear {
            return StreamDates.currentYear(nowMs: nowMs) - ey > 2
        }
        return false
    }
}

/// Calendar helpers shared by trust and scoring (ports of the Rust civil-date arithmetic).
enum StreamDates {
    static func nowMs(_ now: Date) -> Double { now.timeIntervalSince1970 * 1000 }

    static func daysFromCivil(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let mp = m > 2 ? m - 3 : m + 9
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func civilFromDays(_ days: Int) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (m <= 2 ? y + 1 : y, m, d)
    }

    static func currentYear(nowMs: Double) -> Int {
        civilFromDays(Int((nowMs / 86_400_000).rounded(.down))).0
    }

    /// trust.rs `parse_iso_date_to_unix_ms`: date part only, midnight UTC.
    static func dateOnlyMs(_ s: String) -> Double? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let datePart = trimmed.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "T" || $0 == " " }).first
        else { return nil }
        let parts = datePart.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        return Double(daysFromCivil(y, m, d)) * 86_400_000
    }

    /// scoring.rs `chrono_parse`: date with optional time and UTC offset.
    static func timestampMs(_ s: String) -> Double? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let u = Array(trimmed.utf8)
        var split: Int?
        if let i = u.firstIndex(of: UInt8(ascii: "T")) {
            split = i
        } else if let i = u.firstIndex(of: UInt8(ascii: " ")), i == 10 {
            split = i
        }
        guard let idx = split else {
            guard let (y, m, d) = parseYMD(u[...]) else { return nil }
            return Double(daysFromCivil(y, m, d)) * 86_400_000
        }
        guard let (y, m, d) = parseYMD(u[..<idx]),
              let (hh, mm, ss, frac, off) = parseTimeAndZone(String(decoding: u[(idx + 1)...], as: UTF8.self))
        else { return nil }
        let secs = daysFromCivil(y, m, d) * 86_400 + hh * 3600 + mm * 60 + ss - off * 60
        return Double(secs) * 1000 + frac
    }

    private static func parseYMD(_ b: ArraySlice<UInt8>) -> (Int, Int, Int)? {
        let a = Array(b)
        guard a.count >= 10, a[4] == UInt8(ascii: "-"), a[7] == UInt8(ascii: "-"),
              let y = Int(String(decoding: a[0..<4], as: UTF8.self)),
              let m = Int(String(decoding: a[5..<7], as: UTF8.self)),
              let d = Int(String(decoding: a[8..<10], as: UTF8.self)), m >= 0, d >= 0 else { return nil }
        return (y, m, d)
    }

    private static func parseTimeAndZone(_ s: String) -> (Int, Int, Int, Double, Int)? {
        var rest = Substring(s)
        var off = 0
        if let i = rest.firstIndex(where: { $0 == "Z" || $0 == "+" }) {
            let right = rest[i...]
            rest = rest[..<i]
            if !right.hasPrefix("Z") {
                guard let o = parseOffset(right) else { return nil }
                off = o
            }
        } else if let i = rest.lastIndex(of: "-"), i > rest.startIndex {
            let right = rest[i...]
            rest = rest[..<i]
            guard let o = parseOffset(right) else { return nil }
            off = o
        }
        var frac = 0.0
        var hms = rest
        if let dot = rest.firstIndex(of: ".") {
            hms = rest[..<dot]
            guard let f = Double(rest[dot...]) else { return nil }
            frac = f * 1000
        }
        let parts = hms.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2, let hh = Int(parts[0]), let mm = Int(parts[1]), hh >= 0, mm >= 0 else { return nil }
        var ss = 0
        if parts.count >= 3 {
            guard let v = Int(parts[2]), v >= 0 else { return nil }
            ss = v
        }
        return (hh, mm, ss, frac, off)
    }

    private static func parseOffset(_ s: Substring) -> Int? {
        let sign = s.hasPrefix("-") ? -1 : 1
        let parts = s.dropFirst().split(separator: ":", omittingEmptySubsequences: false)
        guard let first = parts.first, let h = Int(first) else { return nil }
        var m = 0
        if parts.count > 1 {
            guard let v = Int(parts[1]) else { return nil }
            m = v
        }
        return sign * (h * 60 + m)
    }
}
