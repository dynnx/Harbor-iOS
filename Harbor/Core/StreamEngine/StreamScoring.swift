import Foundation

// Swift port of `harbor-core/src/scoring.rs` (weights, corpus stats, tiers). Constants are copied verbatim.

enum StreamScoring {

    struct CorpusStats {
        var daysSinceRelease: Double?
        var trustedTrackedFraction = 0.0
        var theaterCaptureFraction = 0.0
        var webishFraction = 0.0
        var trustedTrackedCount = 0
        var medianSize: Int64?
        var p90Size: Int64?
        var p10Seeders: Int?
        var p90Seeders: Int?
    }

    static let trackingMinSeeders = 30
    static let shortFreshDays = 30.0
    static let theaterWindowDays = 150.0
    static let addonPriorityMax = 12.0
    static let addonPriorityStep = 4.0

    static let lossyTrustedGroups: Set<String> = ["YTS", "YIFY", "YTSAG", "YTS-AG"]

    static let camMarkerRx = Rx(#"(?i)\b(?:cam|hdcam|hd[\s._\-]?cam|tsrip|telesync|hdts|hd[\s._\-]?ts|telecine|hd[\s._\-]?tc|hc[\s._\-]?hdrip|hc[\s._\-]?cam|new[\s._\-]?cam|cleancam|hqcam)\b"#)

    private static func containsCI(_ haystack: String, _ needle: String) -> Bool {
        haystack.range(of: needle, options: [.caseInsensitive, .literal]) != nil
    }
    static func isEasynews(_ s: String) -> Bool { containsCI(s, "easynews") }
    /// Rust `STRONG_ADDON_RX`: mediafusion|comet.
    static func isStrongAddon(_ name: String) -> Bool { containsCI(name, "mediafusion") || containsCI(name, "comet") }
    /// Rust `TRUSTED_ADDON_RX`: mediafusion|comet|easynews|torrentio.
    static func isTrustedAddon(_ name: String) -> Bool {
        isStrongAddon(name) || containsCI(name, "easynews") || containsCI(name, "torrentio")
    }

    static func isCachedOnActive(_ p: ParsedStream, _ active: [String]) -> Bool {
        active.contains { p.cached[$0] == true }
    }

    // MARK: Corpus

    static func computeCorpusStats(_ streams: [ParsedStream], _ opts: ScoreOptions, nowMs: Double) -> CorpusStats {
        let days = opts.releaseDate.flatMap(StreamDates.timestampMs).map { (nowMs - $0) / 86_400_000 }

        var tracked = 0, theater = 0, webish = 0
        var sizes: [Int64] = []
        var seeders: [Int] = []
        for s in streams {
            let isTracked = isCachedOnActive(s, opts.activeDebrids) || s.stream.url != nil
                || (s.seeders.map { $0 >= trackingMinSeeders } ?? false)
            if isTracked {
                tracked += 1
                if s.source.isTheater { theater += 1 }
                if s.source.isWebish { webish += 1 }
            }
            if let sz = s.size { sizes.append(sz) }
            if let sd = s.seeders { seeders.append(sd) }
        }
        sizes.sort()
        seeders.sort()
        let total = Double(tracked == 0 ? 1 : tracked)
        func pct<T>(_ sorted: [T], _ q: Double) -> T? {
            if sorted.isEmpty { return nil }
            let idx = Int(((Double(sorted.count) - 1) * q).rounded(.down))
            return idx < sorted.count ? sorted[idx] : nil
        }
        return CorpusStats(
            daysSinceRelease: days,
            trustedTrackedFraction: Double(tracked) / Double(max(streams.count, 1)),
            theaterCaptureFraction: Double(theater) / total,
            webishFraction: Double(webish) / total,
            trustedTrackedCount: tracked,
            medianSize: pct(sizes, 0.5),
            p90Size: pct(sizes, 0.9),
            p10Seeders: pct(seeders, 0.1),
            p90Seeders: pct(seeders, 0.9)
        )
    }

    // MARK: Components

    static func resolutionPoints(_ r: Resolution) -> Double {
        switch r {
        case .uhd: 25
        case .p1080: 20
        case .p720: 8
        case .p480: 2
        case .sd: 0
        }
    }

    static func audioPoints(_ c: AudioCodec) -> ScoreReason {
        switch c {
        case .atmos: ScoreReason(signal: "Atmos", delta: 3)
        case .trueHd: ScoreReason(signal: "TrueHD", delta: 2)
        case .dtsHdMa: ScoreReason(signal: "DTS-HD MA", delta: 2)
        case .ddPlus: ScoreReason(signal: "DD+", delta: 1)
        default: ScoreReason(signal: "audio", delta: 0)
        }
    }

    /// Rust `playability_penalty`.
    /// PORT NOTE: desktop penalises DTS / TrueHD because its WebView fallback can't decode them. The iOS
    /// player is always libmpv, which decodes both, so only the container and AV1 penalties are kept.
    static func playabilityPenalty(_ s: ParsedStream) -> Double {
        var penalty = 0.0
        if s.container == "avi" || s.container == "wmv" { penalty -= 8 }
        if s.codec == .av1 { penalty -= 2 }
        return penalty
    }

    static func tierOf(_ s: ParsedStream) -> StreamTier {
        if s.source.isRough { return .rough }
        switch s.resolution {
        case .uhd:
            if let h = s.hdr { return h.isDolbyVision ? .uhdDv : .uhdHdr }
            return .uhd
        case .p1080:
            return s.hdr != nil ? .p1080Hdr : .p1080
        case .p720:
            return .p720
        default:
            return .sd
        }
    }

    static func camInFilenamePenalty(_ s: ParsedStream) -> Double {
        if s.source.isTheater { return 0 }
        if s.resolution != .p1080 && s.resolution != .uhd { return 0 }
        var parts: [String] = []
        if let n = s.stream.name { parts.append(n) }
        if let t = s.stream.title { parts.append(t) }
        if let f = s.stream.behaviorHints?.filename { parts.append(f) }
        if let d = s.stream.description { parts.append(d) }
        if !camMarkerRx.test(Txt(parts.joined(separator: " \n "))) { return 0 }
        return s.resolution == .uhd ? -200 : -100
    }

    static func expectedMinSizeBytes(_ r: Resolution, runtimeMin: Int) -> Double? {
        if runtimeMin <= 0 { return nil }
        let mbPerMin: Double
        switch r {
        case .uhd: mbPerMin = 60
        case .p1080: mbPerMin = 18
        case .p720: mbPerMin = 8
        case .p480: mbPerMin = 3
        case .sd: mbPerMin = 2
        }
        return mbPerMin * Double(runtimeMin) * 1024 * 1024
    }

    static func sizeMislabelPenalty(_ s: ParsedStream, expectedMin: Double?) -> Double {
        guard let sz = s.size, sz > 0, let expected = expectedMin else { return 0 }
        if s.source.isTheater { return 0 }
        if let g = s.releaseGroupNormalized, lossyTrustedGroups.contains(g.uppercased()) { return 0 }
        let size = Double(sz)
        if size >= expected { return 0 }
        let ratio = size / expected
        if ratio < 0.25 { return -120 }
        if ratio < 0.5 { return -60 }
        if ratio < 0.75 { return -20 }
        return 0
    }

    private static func formatOne(_ x: Double) -> String {
        String(format: "%.1f", (x * 10).rounded() / 10)
    }

    private static func ok(_ signal: String) -> ScoreReason { ScoreReason(signal: signal, delta: 0) }

    static func undersizedNewReleasePenalty(_ s: ParsedStream, _ opts: ScoreOptions, releaseMs: Double?, nowMs: Double) -> ScoreReason {
        if opts.mediaKind == "series" { return ok("undersized-skip-series") }
        guard opts.releaseDate != nil, let sz = s.size else { return ok("undersized-skip-no-data") }
        guard let t = releaseMs else { return ok("undersized-skip-bad-date") }
        let days = (nowMs - t) / 86_400_000
        if days >= 90 { return ok("undersized-skip-mature") }
        if s.source.isTheater { return ok("undersized-skip-theater") }
        let sizeGb = Double(sz) / pow(1024, 3)
        if s.resolution == .uhd && sizeGb < 6 {
            return ScoreReason(signal: "4k-undersized-\(formatOne(sizeGb))gb", delta: -250)
        }
        if s.resolution == .p1080 && sizeGb < 1.5 {
            return ScoreReason(signal: "1080p-undersized-\(formatOne(sizeGb))gb", delta: -200)
        }
        if s.resolution == .p720 && sizeGb < 0.6 {
            return ScoreReason(signal: "720p-undersized-\(formatOne(sizeGb))gb", delta: -80)
        }
        return ok("undersized-ok")
    }

    static func bitrateBudgetPenalty(_ s: ParsedStream, _ opts: ScoreOptions, cached: Bool) -> ScoreReason {
        guard let budget = opts.bandwidthMbps, budget > 0 else { return ok("bitrate-ok") }
        let headroom = budget * 0.8
        if let size = s.size, let runtime = opts.runtimeMinutes, size > 0, runtime > 0 {
            let required = (Double(size) * 8) / (Double(runtime) * 60) / 1_000_000
            if required > budget * 1.1 {
                let sev = required > budget * 1.5 ? -120.0 : -45.0
                return ScoreReason(signal: "bitrate-exceeds-budget:\(Int(required.rounded()))>\(Int(budget.rounded()))Mbps",
                                   delta: cached ? sev + 10 : sev)
            }
            if required > headroom {
                return ScoreReason(signal: "bitrate-tight:\(Int(required.rounded()))/\(Int(budget.rounded()))Mbps", delta: -12)
            }
        }
        if s.resolution == .uhd && budget < 25 {
            return ScoreReason(signal: "low-bandwidth-4k", delta: cached ? -30 : -60)
        }
        if s.resolution == .p1080 && budget < 8 {
            return ScoreReason(signal: "low-bandwidth-1080p", delta: cached ? -20 : -45)
        }
        return ok("bitrate-ok")
    }

    static func impossiblySmallMoviePenalty(_ s: ParsedStream, _ opts: ScoreOptions, releaseMs: Double?, nowMs: Double) -> ScoreReason {
        if opts.mediaKind == "series" { return ok("tiny-skip-series") }
        guard let sz = s.size else { return ok("tiny-skip-no-size") }
        guard opts.releaseDate != nil else { return ok("tiny-skip-no-date") }
        guard let t = releaseMs else { return ok("tiny-skip-bad-date") }
        let days = (nowMs - t) / 86_400_000
        if days >= 90 { return ok("tiny-skip-mature") }
        if s.source.isTheater { return ok("tiny-skip-theater") }
        let sizeMb = Double(sz) / (1024 * 1024)
        if sizeMb < 250 {
            return ScoreReason(signal: "new-release-virus-\(Int(sizeMb.rounded()))mb", delta: -250)
        }
        let runtimeFloor = opts.runtimeMinutes.map { Double($0) * 5 } ?? 0
        if sizeMb < max(500, runtimeFloor) {
            return ScoreReason(signal: "new-release-no-label-\(Int(sizeMb.rounded()))mb", delta: -200)
        }
        return ok("tiny-ok")
    }

    static func freshTheatricalAdjust(_ s: ParsedStream, _ opts: ScoreOptions, hasValidSize: Bool,
                                      corpus: CorpusStats?, releaseMs: Double?, nowMs: Double) -> ScoreReason {
        if opts.mediaKind == "series" { return ok("fresh-skip-series") }
        guard opts.releaseDate != nil else { return ok("fresh-skip-no-date") }
        guard let t = releaseMs else { return ok("fresh-skip-bad-date") }
        let days = (nowMs - t) / 86_400_000
        if days >= theaterWindowDays { return ok("fresh-skip-mature") }

        let isTheaterCapture = s.source.isTheater
        let isRemuxOrBluray = s.source == .bluRay || s.remux
        let claimsHighQuality = s.source == .webDl || s.source == .webRip || isRemuxOrBluray
            || s.resolution == .p1080 || s.resolution == .uhd

        let theaterDominated = corpus.map {
            $0.trustedTrackedCount >= 4 && $0.theaterCaptureFraction >= 0.4
                && $0.theaterCaptureFraction > $0.webishFraction
        } ?? false

        if !theaterDominated && days >= shortFreshDays { return ok("fresh-skip-mature") }

        if isTheaterCapture {
            if theaterDominated {
                let offset: Double
                switch s.source {
                case .cam: offset = 95
                case .ts, .hdts: offset = 75
                default: offset = 65
                }
                return ScoreReason(signal: "fresh-theater-cinema-window", delta: offset)
            }
            if days < 14 { return ScoreReason(signal: "fresh-theater-mild-boost", delta: 25) }
            return ok("fresh-theater-neutral")
        }

        if !claimsHighQuality { return ok("fresh-low-quality-noise") }

        if theaterDominated {
            if isRemuxOrBluray { return ScoreReason(signal: "fresh-fake-remux", delta: -200) }
            if days < 0 { return ScoreReason(signal: "fresh-fake-prerelease", delta: -160) }
            if days < 14 { return ScoreReason(signal: "fresh-fake-prebluray", delta: -90) }
            return ScoreReason(signal: "fresh-fake-soft", delta: -45)
        }

        if isRemuxOrBluray && days < 14 { return ScoreReason(signal: "fresh-prebluray-suspect", delta: -55) }
        if days < 0 && !hasValidSize { return ScoreReason(signal: "fresh-prerelease-soft", delta: -35) }
        return ScoreReason(signal: "fresh-soft-flag", delta: -10)
    }

    // MARK: score_stream

    /// Per-run values derived from `ScoreOptions` once instead of once per stream.
    struct RunContext {
        let nowMs: Double
        let releaseMs: Double?
        let expectedYear: Int?
        let preferredLower: [String]

        init(_ opts: ScoreOptions, nowMs: Double) {
            self.nowMs = nowMs
            releaseMs = opts.releaseDate.flatMap(StreamDates.timestampMs)
            // Rust: first four bytes of the release date parsed as an integer.
            expectedYear = opts.releaseDate.flatMap { d -> Int? in
                let head = d.utf8.prefix(4)
                guard head.count == 4 else { return nil }
                return Int(String(decoding: head, as: UTF8.self))
            }
            preferredLower = opts.preferredLanguages.map { $0.lowercased() }
        }
    }

    static func scoreStream(_ parsed: ParsedStream, _ opts: ScoreOptions, _ corpus: CorpusStats,
                            now: Date = Date()) -> ScoredStream {
        scoreStream(parsed, opts, corpus, run: RunContext(opts, nowMs: StreamDates.nowMs(now)))
    }

    static func scoreStream(_ parsed: ParsedStream, _ opts: ScoreOptions, _ corpus: CorpusStats,
                            run: RunContext) -> ScoredStream {
        var reasons: [ScoreReason] = []
        reasons.reserveCapacity(12)
        var score = 0.0
        func add(_ signal: String, _ delta: Double) {
            score += delta
            reasons.append(ScoreReason(signal: signal, delta: delta))
        }
        let nowMs = run.nowMs
        let st = parsed.stream

        let cached = isCachedOnActive(parsed, opts.activeDebrids)
        let directPlayable = st.url != nil
        let easynews = isEasynews(st.addonName) || isEasynews(parsed.parsedTitle)

        if cached || easynews {
            add(cached ? "cached" : "easynews-direct", 60)
        } else if directPlayable {
            add("direct url", 25)
        }

        let res = resolutionPoints(parsed.resolution)
        if res != 0 { add(parsed.resolution.label, res) }

        if let hdr = parsed.hdr {
            // App-level: `preferHDR == false` withholds the HDR bonus (Rust always grants it).
            if opts.preferHDR { add(hdr.label, hdr.isDolbyVision ? 6 : 5) }
        }

        switch parsed.codec {
        case .hevc: add("HEVC", 1)
        case .av1: add("AV1", 1)
        default: break
        }

        let audio = audioPoints(parsed.audioCodec)
        if audio.delta != 0 { add(audio.signal, audio.delta) }

        if parsed.audioChannels >= 6 { add("\(parsed.audioChannels).0 channels", 2) }

        if !cached, let seeders = parsed.seeders {
            let seedDelta = min(seeders / 10, 10)
            if seedDelta > 0 {
                add("seeders=\(seeders)", Double(seedDelta))
            } else if st.url == nil && st.infoHash != nil && seeders == 0 {
                add("zero-seeders-stale-meta", -20)
            }
        }

        if st.infoHash != nil && parsed.seeders == 0 && !cached { add("zero-seeders-soft", -8) }

        if let ey = run.expectedYear, let sy = parsed.year {
            let diff = abs(sy - ey)
            if diff != 0 {
                let daysFromRelease = run.releaseMs.map { abs((nowMs - $0) / 86_400_000) } ?? .infinity
                let isRecent = daysFromRelease < 365
                let suffix = isRecent ? "-recent" : ""
                if diff == 1 {
                    add("year-off-by-1:\(sy)vs\(ey)\(suffix)", isRecent ? -75 : -18)
                } else {
                    add("year-mismatch:\(sy)vs\(ey)\(suffix)", isRecent ? -150 : -70)
                }
            }
        }

        if StreamParser.isTrustedGroup(parsed.releaseGroupNormalized) {
            add("group:\(parsed.releaseGroupNormalized ?? "")", 2)
        }

        if let preferred = opts.preferredReleaseGroup, let group = parsed.releaseGroupNormalized, group == preferred {
            add("prev-episode-group:\(group)", 8)
        }

        if parsed.remux { add("REMUX", 3) }

        switch parsed.source {
        case .cam: add("CAM penalty", -80)
        case .ts, .hdts: add("Telesync penalty", -60)
        case .tc: add("Telecine penalty", -50)
        case .scr: add("Screener penalty", -40)
        default: break
        }

        if parsed.proper || parsed.repackIteration > 0 {
            let base = parsed.repackIteration == 0 ? 1 : parsed.repackIteration
            add(parsed.proper ? "PROPER" : "REPACK\(parsed.repackIteration)", Double(min(2, base)))
        }

        if !run.preferredLower.isEmpty {
            if parsed.audioLanguages.isEmpty {
                add("language-unknown", -3)
            } else {
                let isMulti = parsed.audioLanguages.contains("Multi")
                var matched = false
                outer: for l in parsed.audioLanguages {
                    let ll = l.lowercased()
                    for pp in run.preferredLower where ll == pp || ll.hasPrefix(pp) {
                        matched = true
                        break outer
                    }
                }
                if matched {
                    add("preferred-language", 12)
                } else if isMulti {
                    if opts.preferSingleAudioTrack {
                        add("html5-multi-audio-penalty", -18)
                    } else {
                        add("multi-language", 4)
                    }
                } else {
                    add("language-mismatch", -14)
                }
            }
        } else if opts.preferSingleAudioTrack && parsed.audioLanguages.contains("Multi") {
            add("html5-multi-audio-penalty", -12)
        }

        if parsed.scamScore > 0 { add("scam-penalty", -Double(parsed.scamScore)) }

        if st.url != nil && !cached { add("prelinked-url", 4) }

        if let pref = opts.preferAddonId, st.addonId == pref { add("origin-addon", 250) }

        if isStrongAddon(st.addonName) {
            add("strong-addon", 8)
        } else if isTrustedAddon(st.addonName) {
            add("trusted-addon", 4)
        }

        // `AddonStream.addonPriority` is non-optional (Rust: `Option<u32>`); 0 is the top addon.
        let priorityDelta = max(addonPriorityMax - Double(max(st.addonPriority, 0)) * addonPriorityStep, 0)
        if priorityDelta > 0 { add("addon-priority-\(st.addonPriority)", priorityDelta) }

        let playability = playabilityPenalty(parsed)
        if playability < 0 { add("webview2-unfriendly", playability) }

        let bitrate = bitrateBudgetPenalty(parsed, opts, cached: cached)
        if bitrate.delta < 0 { add(bitrate.signal, bitrate.delta) }

        let expectedMin = opts.runtimeMinutes.flatMap { expectedMinSizeBytes(parsed.resolution, runtimeMin: $0) }
        var hasValidSize = false
        if let sz = parsed.size, let min = expectedMin { hasValidSize = Double(sz) >= min }

        let sizePenalty = sizeMislabelPenalty(parsed, expectedMin: expectedMin)
        if sizePenalty < 0 { add("size-mismatch", sizePenalty) }

        let desync = camInFilenamePenalty(parsed)
        if desync < 0 { add("title-says-hires-filename-says-cam", desync) }

        let undersized = undersizedNewReleasePenalty(parsed, opts, releaseMs: run.releaseMs, nowMs: nowMs)
        if undersized.delta < 0 { add(undersized.signal, undersized.delta) }

        let tiny = impossiblySmallMoviePenalty(parsed, opts, releaseMs: run.releaseMs, nowMs: nowMs)
        if tiny.delta < 0 { add(tiny.signal, tiny.delta) }

        let recency = freshTheatricalAdjust(parsed, opts, hasValidSize: hasValidSize, corpus: corpus,
                                            releaseMs: run.releaseMs, nowMs: nowMs)
        if recency.delta != 0 { add(recency.signal, recency.delta) }

        return ScoredStream(parsed: parsed, score: score, reasons: reasons, tier: tierOf(parsed))
    }
}
