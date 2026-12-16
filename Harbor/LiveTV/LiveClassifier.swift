import Foundation

/// Tells films and episodes apart from live channels in an M3U playlist that mixes them.
enum LiveClassifier {
    enum Kind: Sendable { case live, movie, series }

    private static let seriesPath = LiveRegex(#"/series/"#, caseInsensitive: true)
    private static let moviePath = LiveRegex(#"/movie/"#, caseInsensitive: true)
    private static let livePath = LiveRegex(#"/live/"#, caseInsensitive: true)
    private static let vodExtension = LiveRegex(#"\.(mkv|mp4|avi|m4v|mov|flv|wmv|mpg|mpeg|webm)(\?|$)"#, caseInsensitive: true)
    private static let liveExtension = LiveRegex(#"\.(ts|m3u8)(\?|$)"#, caseInsensitive: true)
    private static let movieGroup = LiveRegex(#"\b(vod|movie|movies|film|films|cinema|pel[ií]culas?|filme)\b"#, caseInsensitive: true)
    private static let seriesGroup = LiveRegex(#"\b(serie|series|s[ée]ries|tv ?show|tv ?shows|staffel|temporada)\b"#, caseInsensitive: true)

    private static func declaredType(_ channel: LiveChannel) -> String {
        (channel.type ?? "").lowercased()
    }

    /// The Live TV filter: everything except entries declared or addressed as movie/series.
    static func isLive(_ channel: LiveChannel) -> Bool {
        let declared = declaredType(channel)
        if declared == "movie" || declared == "series" { return false }
        return !hasVodPath(channel.url)
    }

    private static let movieSegment = Array("/movie/".utf8)
    private static let seriesSegment = Array("/series/".utf8)

    /// `/(movie|series)/` anywhere in the address, ASCII case-insensitive. Runs once per playlist entry, so it
    /// works on the UTF-8 bytes instead of going through the regex engine.
    private static func hasVodPath(_ url: String) -> Bool {
        var copy = url
        return copy.withUTF8 { bytes in
            let count = bytes.count
            var index = 0
            while index + movieSegment.count <= count {
                if bytes[index] == UInt8(ascii: "/") {
                    if matches(bytes, index, movieSegment) || matches(bytes, index, seriesSegment) { return true }
                }
                index += 1
            }
            return false
        }
    }

    private static func matches(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ segment: [UInt8]) -> Bool {
        guard start + segment.count <= bytes.count else { return false }
        for offset in 0..<segment.count where (bytes[start + offset] | 0x20) != segment[offset] && bytes[start + offset] != segment[offset] { return false }
        return true
    }

    /// The finer classification the VOD library uses to pull movies and episodes out of an M3U playlist.
    static func classify(_ channel: LiveChannel) -> Kind {
        let declared = declaredType(channel)
        if declared == "movie" { return .movie }
        if declared == "series" { return .series }
        let url = channel.url, group = channel.group
        if seriesPath.matches(url) { return .series }
        if moviePath.matches(url) { return .movie }
        if livePath.matches(url) { return .live }

        let vodFile = vodExtension.matches(url)
        let liveFile = liveExtension.matches(url)
        let seriesNamedGroup = seriesGroup.matches(group)
        let movieFile = vodFile && !liveFile && !seriesNamedGroup
        if !movieFile, LiveVodTitle.seasonEpisode(channel.name) != nil { return .series }
        if seriesNamedGroup && !liveFile { return .series }
        if movieGroup.matches(group) && !liveFile { return .movie }
        if vodFile && !liveFile { return .movie }
        return .live
    }
}

/// Cleans provider-decorated VOD names ("EN - The Matrix (1999) 1080p") into titles.
enum LiveVodTitle {
    private static let year = LiveRegex(#"\b(19\d{2}|20\d{2})\b"#)
    private static let seasonEpisodeTag = LiveRegex(#"\bS(\d{1,2})\s*[._\-\s]?\s*E(\d{1,3})\b"#, caseInsensitive: true)
    private static let crossTag = LiveRegex(#"\b(\d{1,2})x(\d{1,3})\b"#)
    private static let noise = LiveRegex(#"\b(2160p|1080p|720p|480p|4k|uhd|fhd|hd|sd|hevc|x265|x264|h\.?264|h\.?265|web-?dl|web-?rip|bluray|blu-?ray|bdrip|hdrip|dvdrip|hdtv|multi|dual|multi-?sub|subbed|dubbed|imax|remux|10bit|aac|ac3|eac3|dts|ddp?5\.?1|hdr10?|dolby|atmos|vision)\b"#, caseInsensitive: true)
    private static let bracket = LiveRegex(#"[\[(][^\])]*[\])]"#)
    private static let prefix = LiveRegex(#"^\s*(?:[A-Z]{2,4}|[\x{1F1E6}-\x{1F1FF}]{2})\s*[|\-:]\s*"#)
    private static let spacedTag = LiveRegex(#"^(.{1,14}?)\s+[|\-:]\s+(.+)$"#)
    /// A provider tag block is short and has no lowercase and no non-Latin letters: "AR", "AR-MA", "4K-OSN+".
    private static let tagOnly = LiveRegex(#"^[^a-z\x{C0}-\x{FFFF}]{1,14}$"#)
    private static let episodeWord = LiveRegex(#"\s*[-|:]?\s*\b(?:episode|ep|part|pt)\b\s*\.?\s*\d{1,3}\s*$"#, caseInsensitive: true)
    private static let lastDelimiter = LiveRegex(#"^(.*\S)\s+[-|:]\s+\S.*$"#)
    private static let dotsUnderscores = LiveRegex(#"[._]+"#)
    private static let spaces = LiveRegex(#"\s{2,}"#)
    private static let trailingDelims = LiveRegex(#"[\-|:]+\s*$"#)
    private static let leadingDelims = LiveRegex(#"^[\-|:]+\s*"#)

    static func seasonEpisode(_ name: String) -> (season: Int, episode: Int)? {
        guard let groups = seasonEpisodeTag.groups(name) ?? crossTag.groups(name),
              let season = groups[1].flatMap({ Int($0) }), let episode = groups[2].flatMap({ Int($0) }) else { return nil }
        return (season, episode)
    }

    static func year(in name: String) -> Int? {
        year.groups(name)?[1].flatMap { Int($0) }
    }

    /// Providers stack region tags ("AR-MA - Title", "AR - EN - Title"); peel up to four of them.
    private static func stripLeadingTags(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<4 {
            let next = prefix.replacingFirst(s, with: "")
            if next != s { s = next; continue }
            guard let groups = spacedTag.groups(s), let head = groups[1], let tail = groups[2],
                  tagOnly.matches(head.trimmingCharacters(in: .whitespaces)) else { break }
            s = tail.trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    static func clean(_ name: String) -> String {
        var s = stripLeadingTags(name)
        s = bracket.replacing(s, with: " ")
        s = crossTag.replacingFirst(seasonEpisodeTag.replacingFirst(s, with: " "), with: " ")
        s = year.replacingFirst(s, with: " ")
        s = noise.replacing(s, with: " ")
        s = dotsUnderscores.replacing(s, with: " ")
        s = spaces.replacing(s, with: " ").trimmingCharacters(in: .whitespaces)
        s = trailingDelims.replacingFirst(s, with: "").trimmingCharacters(in: .whitespaces)
        s = leadingDelims.replacingFirst(s, with: "").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? name.trimmingCharacters(in: .whitespaces) : s
    }

    /// The show an episode row belongs to: the part before "S01E02", before "Episode 3", or left of the last delimiter.
    static func showTitle(fromEpisode name: String) -> String {
        if let range = seasonEpisodeTag.firstRange(name) ?? crossTag.firstRange(name) {
            return clean(String(name[..<range.lowerBound]))
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let stripped = episodeWord.replacingFirst(name, with: "").trimmingCharacters(in: .whitespaces)
        if !stripped.isEmpty, stripped != trimmed { return clean(stripped) }
        if let groups = lastDelimiter.groups(stripLeadingTags(name)), let left = groups[1]?.trimmingCharacters(in: .whitespaces),
           !left.isEmpty, !tagOnly.matches(left) {
            return clean(left)
        }
        return clean(name)
    }

    /// Lowercase slug used to group episodes of one show.
    static func slug(_ value: String) -> String {
        var out = ""
        var pendingDash = false
        for scalar in value.lowercased().unicodeScalars {
            if (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 97 && scalar.value <= 122) {
                if pendingDash, !out.isEmpty { out.append("-") }
                pendingDash = false
                out.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        return out
    }
}
