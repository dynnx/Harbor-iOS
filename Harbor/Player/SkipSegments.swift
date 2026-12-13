import Foundation

// Skip intro / recap / credits, ported from Harbor's `src/lib/skip-intro` (the providers that need
// no API key): AniSkip, TheIntroDB, IntroDB and chapter titles. Every provider fails silently.

struct SkipSegment: Hashable, Identifiable {
    enum Kind: String { case intro, recap, outro }
    enum Source: String { case aniskip, theintrodb, introdbApp, chapters }

    var kind: Kind
    var start: Double
    var end: Double
    var source: Source

    var id: String { "\(kind.rawValue)-\(Int(start * 10))-\(Int(end * 10))" }

    var skipLabel: String {
        switch kind {
        case .intro: "Skip intro"
        case .recap: "Skip recap"
        case .outro: "Skip credits"
        }
    }
}

enum SkipSegments {
    /// A segment stops counting as active this long before its end, so a skip never fires on one that
    /// is effectively over.
    static let endGuard = 0.75
    private static let maxSegmentLength = 360.0
    private static let minOutroStartFraction = 0.5

    static func active(in segments: [SkipSegment], at position: Double) -> SkipSegment? {
        segments.first { position >= $0.start && position < $0.end - endGuard }
    }

    /// Network providers for one item. Returns lists in priority order (AniSkip, TheIntroDB, IntroDB).
    static func fetch(media: MediaRef, duration: Double) async -> [[SkipSegment]] {
        async let ani = aniSkip(media: media, duration: duration)
        async let tidb = theIntroDB(media: media, duration: duration)
        async let idb = introDBApp(media: media)
        return await [ani, tidb, idb]
    }

    /// Merges provider lists (highest priority first) with the chapter-derived ones, the way Harbor does:
    /// drop self-contradicting and out-voted segments, keep the first of any overlapping pair, then
    /// clamp to the file's duration.
    static func merge(_ lists: [[SkipSegment]], duration: Double) -> [SkipSegment] {
        let voted = dropOutvoted(lists.map(dropSelfContradicting))
        var merged: [SkipSegment] = []
        for list in voted {
            for segment in list where !merged.contains(where: { segment.start < $0.end && segment.end > $0.start }) {
                merged.append(segment)
            }
        }
        merged.sort { $0.start < $1.start }
        guard duration > 0 else { return merged }
        return merged
            .filter { $0.start < duration }
            .map { segment in
                var s = segment
                s.end = min(s.end, duration)
                return s
            }
            .filter { ($0.end - $0.start) >= 2 && ($0.end - $0.start) <= maxSegmentLength }
            .filter { $0.kind != .outro || $0.start >= duration * minOutroStartFraction }
    }

    // MARK: Consensus

    private static func dropSelfContradicting(_ list: [SkipSegment]) -> [SkipSegment] {
        func clash(_ a: SkipSegment, _ b: SkipSegment) -> Bool {
            a.kind != b.kind && a.kind != .outro && b.kind != .outro
                && min(a.end, b.end) - max(a.start, b.start) > 2
        }
        return list.filter { s in !list.contains { clash(s, $0) } }
    }

    private static func dropOutvoted(_ lists: [[SkipSegment]]) -> [[SkipSegment]] {
        let all = lists.flatMap { $0 }
        func agrees(_ a: SkipSegment, _ b: SkipSegment) -> Bool {
            a.kind == b.kind && a.source != b.source && abs(a.start - b.start) <= 5 && abs(a.end - b.end) <= 5
        }
        func backed(_ s: SkipSegment) -> Bool { all.contains { agrees(s, $0) } }
        return lists.map { list in
            list.filter { s in
                if backed(s) { return true }
                return !all.contains { o in
                    o.kind == s.kind && o.source != s.source && s.start < o.end && s.end > o.start && backed(o)
                }
            }
        }
    }

    // MARK: Chapters

    private static let recapPattern = try! NSRegularExpression(pattern: #"\b(recap|previously)\b"#, options: .caseInsensitive)
    private static let introPattern = try! NSRegularExpression(
        pattern: #"\b(opening|op|op\s?\d+|intro|opening\s*credits|theme\s*song)\b"#, options: .caseInsensitive)
    private static let outroPattern = try! NSRegularExpression(
        pattern: #"\b(ending|ed|ed\s?\d+|outro|outtro|end\s*credits?|closing\s*credits?|credits?)\b"#, options: .caseInsensitive)

    private static func classify(_ title: String) -> SkipSegment.Kind? {
        guard !title.isEmpty else { return nil }
        let range = NSRange(title.startIndex..., in: title)
        if recapPattern.firstMatch(in: title, range: range) != nil { return .recap }
        if introPattern.firstMatch(in: title, range: range) != nil { return .intro }
        if outroPattern.firstMatch(in: title, range: range) != nil { return .outro }
        return nil
    }

    /// Chapters titled like "Intro", "OP", "Recap", "Credits", "ED". For short (anime-length) files,
    /// untitled theme-length chapters near either edge are used too.
    static func fromChapters(_ chapters: [PlayerChapter], duration: Double) -> [SkipSegment] {
        guard !chapters.isEmpty else { return [] }
        let sorted = chapters.sorted { $0.time < $1.time }
        func span(_ i: Int) -> (start: Double, end: Double) {
            let end = i + 1 < sorted.count ? sorted[i + 1].time : (duration > 0 ? duration : sorted[i].time + 90)
            return (sorted[i].time, end)
        }
        var named: [SkipSegment] = []
        for i in sorted.indices {
            guard let kind = classify(sorted[i].title) else { continue }
            let s = span(i)
            if s.end > s.start { named.append(SkipSegment(kind: kind, start: s.start, end: s.end, source: .chapters)) }
        }
        var out = named
        if duration > 0, duration <= 35 * 60 {
            let candidates = sorted.indices.map(span).filter { s in
                let length = s.end - s.start
                guard length >= 30, length <= 110 else { return false }
                return !named.contains { s.start < $0.end && $0.start < s.end }
            }
            if !named.contains(where: { $0.kind == .intro }),
               let intro = candidates.filter({ $0.start <= duration * 0.2 })
                .min(by: { abs($0.end - $0.start - 90) < abs($1.end - $1.start - 90) }) {
                out.append(SkipSegment(kind: .intro, start: intro.start, end: intro.end, source: .chapters))
            }
            if !named.contains(where: { $0.kind == .outro }) {
                let endings = candidates.filter { s in
                    s.end >= duration * 0.8 && !out.contains { $0.start == s.start }
                }
                if endings.count == 1 {
                    out.append(SkipSegment(kind: .outro, start: endings[0].start, end: endings[0].end, source: .chapters))
                }
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    // MARK: TheIntroDB — GET api.theintrodb.org/v4/media?imdb_id|tmdb_id&season&episode&duration_ms

    private struct TheIntroDBResponse: Decodable {
        struct Span: Decodable { var start_ms: Double?; var end_ms: Double? }
        var intro: [Span]?
        var recap: [Span]?
        var credits: [Span]?
        var preview: [Span]?
    }

    private static func theIntroDB(media: MediaRef, duration: Double) async -> [SkipSegment] {
        var items: [URLQueryItem] = []
        let id = media.metaId
        if id.hasPrefix("tmdb:movie:") {
            items.append(.init(name: "tmdb_id", value: String(id.dropFirst("tmdb:movie:".count))))
        } else if id.hasPrefix("tmdb:tv:") {
            items.append(.init(name: "tmdb_id", value: String(id.dropFirst("tmdb:tv:".count))))
        } else if let imdb = imdbId(media) {
            items.append(.init(name: "imdb_id", value: imdb))
        } else {
            return []
        }
        if let season = media.season, let episode = media.episode {
            items.append(.init(name: "season", value: String(season)))
            items.append(.init(name: "episode", value: String(episode)))
        }
        if duration > 0 { items.append(.init(name: "duration_ms", value: String(Int((duration * 1000).rounded())))) }
        var components = URLComponents(string: "https://api.theintrodb.org/v4/media")!
        components.queryItems = items
        guard let url = components.url,
              let json = try? await HTTP.json(TheIntroDBResponse.self, url, timeout: 8) else { return [] }
        var out: [SkipSegment] = []
        func collect(_ spans: [TheIntroDBResponse.Span]?, _ kind: SkipSegment.Kind) {
            for span in spans ?? [] {
                let start = (span.start_ms ?? 0) / 1000
                guard let end = span.end_ms.map({ $0 / 1000 }) ?? (duration > 0 ? duration : nil), end > start else { continue }
                out.append(SkipSegment(kind: kind, start: start, end: end, source: .theintrodb))
            }
        }
        collect(json.intro, .intro)
        collect(json.recap, .recap)
        collect(json.credits, .outro)
        collect(json.preview, .outro)
        return out.sorted { $0.start < $1.start }
    }

    // MARK: IntroDB — GET api.introdb.app/segments?imdb_id&season&episode

    private struct IntroDBAppResponse: Decodable {
        struct Segment: Decodable { var start_ms: Double?; var end_ms: Double? }
        var intro: Segment?
        var recap: Segment?
        var outro: Segment?
    }

    private static func introDBApp(media: MediaRef) async -> [SkipSegment] {
        guard let imdb = imdbId(media), let season = media.season, let episode = media.episode else { return [] }
        var components = URLComponents(string: "https://api.introdb.app/segments")!
        components.queryItems = [.init(name: "imdb_id", value: imdb), .init(name: "season", value: String(season)),
                                 .init(name: "episode", value: String(episode))]
        guard let url = components.url,
              let json = try? await HTTP.json(IntroDBAppResponse.self, url, timeout: 8) else { return [] }
        var out: [SkipSegment] = []
        func add(_ raw: IntroDBAppResponse.Segment?, _ kind: SkipSegment.Kind) {
            guard let start = raw?.start_ms, let end = raw?.end_ms, end > start else { return }
            out.append(SkipSegment(kind: kind, start: start / 1000, end: end / 1000, source: .introdbApp))
        }
        add(json.intro, .intro)
        add(json.recap, .recap)
        add(json.outro, .outro)
        return out.sorted { $0.start < $1.start }
    }

    // MARK: AniSkip — GET api.aniskip.com/v2/skip-times/{malId}/{episode}?types=…&episodeLength=

    private struct AniSkipResponse: Decodable {
        struct Result: Decodable {
            struct Interval: Decodable { var startTime: Double?; var endTime: Double? }
            var interval: Interval?
            var skipType: String?
        }
        var found: Bool?
        var results: [Result]?
    }

    private struct KitsuMappings: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable { var externalSite: String?; var externalId: String? }
            var attributes: Attributes?
        }
        var data: [Item]?
    }

    /// AniSkip answers to MyAnimeList ids. Those are only cheap to reach from a `mal:` id or a
    /// `kitsu:` id (one Kitsu mappings call); anything else is left to the other providers.
    private static func malId(for media: MediaRef) async -> Int? {
        let parts = media.metaId.split(separator: ":")
        guard parts.count >= 2, let number = Int(parts[1]) else { return nil }
        if parts[0] == "mal" { return number }
        guard parts[0] == "kitsu",
              let url = URL(string: "https://kitsu.io/api/edge/anime/\(number)/mappings"),
              let json = try? await HTTP.json(KitsuMappings.self, url, timeout: 8) else { return nil }
        return json.data?.first { $0.attributes?.externalSite == "myanimelist/anime" }?
            .attributes?.externalId.flatMap(Int.init)
    }

    private static func aniSkip(media: MediaRef, duration: Double) async -> [SkipSegment] {
        guard media.isAnime, let episode = media.episode, duration > 0,
              let mal = await malId(for: media) else { return [] }
        var components = URLComponents(string: "https://api.aniskip.com/v2/skip-times/\(mal)/\(episode)")!
        components.queryItems = ["op", "ed", "mixed-op", "mixed-ed", "recap"].map { .init(name: "types", value: $0) }
            + [.init(name: "episodeLength", value: String(Int(duration.rounded())))]
        guard let url = components.url,
              let json = try? await HTTP.json(AniSkipResponse.self, url, timeout: 8),
              json.found == true else { return [] }
        var out: [SkipSegment] = []
        for result in json.results ?? [] {
            guard let start = result.interval?.startTime, let end = result.interval?.endTime, end > start else { continue }
            let kind: SkipSegment.Kind
            switch result.skipType ?? "" {
            case "ed", "mixed-ed": kind = .outro
            case "recap": kind = .recap
            default: kind = .intro
            }
            out.append(SkipSegment(kind: kind, start: start, end: end, source: .aniskip))
        }
        return out.sorted { $0.start < $1.start }
    }

    private static func imdbId(_ media: MediaRef) -> String? {
        if media.metaId.hasPrefix("tt") { return media.metaId }
        if let imdb = media.imdbId, imdb.hasPrefix("tt") { return imdb }
        return nil
    }
}
