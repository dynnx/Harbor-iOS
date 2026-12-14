import Foundation

/// One quality on offer for a download: the stream whose size suits a phone best.
@MainActor
struct DownloadChoice: Identifiable {
    var resolution: Resolution
    var stream: ScoredStream
    var id: Int { resolution.rawValue }

    var note: String {
        switch resolution {
        case .uhd: "Best picture, for big screens"
        case .p1080: "Sharp on a phone or tablet"
        case .p720: "Good, and quick to download"
        case .p480, .sd: "Smallest file"
        }
    }

    /// What an hour takes at a quality that looks right without wasting space.
    private static func bytesPerHour(_ r: Resolution) -> Double {
        let gb: Double = switch r { case .uhd: 7; case .p1080: 2.2; case .p720: 1; case .p480: 0.5; case .sd: 0.4 }
        return gb * 1_073_741_824
    }

    static func minutes(_ meta: MetaItem, _ video: Video?) -> Double {
        let told = meta.runtime.flatMap { text -> Double? in
            // "2h 22min", "142 min", "45"
            let parts = text.split { !$0.isNumber }.compactMap { Double($0) }
            guard let first = parts.first else { return nil }
            return text.lowercased().contains("h") ? first * 60 + (parts.count > 1 ? parts[1] : 0) : first
        }
        if let told, (3...400).contains(told) { return told }
        return video == nil ? 115 : 42
    }

    /// The best choice of each quality, sharpest first.
    static func all(from ranked: [ScoredStream], minutes: Double) -> [DownloadChoice] {
        let usable = ranked.filter { DownloadStore.isEligible($0.stream) }
        return Resolution.allCases.reversed().compactMap { r in
            let same = usable.filter { $0.parsed.resolution == r }
            // Ready ones start at once; the rest first have to reach the debrid service.
            let ready = same.filter(\.isCached)
            let best = Array((ready.isEmpty ? same : ready).prefix(15))
            let target = bytesPerHour(r) * minutes / 60
            let pick = best.enumerated().min { a, b in score(a, target) < score(b, target) }
            return pick.map { DownloadChoice(resolution: r, stream: $0.element) }
        }
    }

    /// Distance from the wanted size, with a nudge for what ranked higher. Lower is better.
    private static func score(_ s: EnumeratedSequence<[ScoredStream]>.Element, _ target: Double) -> Double {
        let rank = Double(s.offset) * 0.08
        guard let size = s.element.parsed.size, size > 0 else { return 1.2 + rank }
        return abs(log2(Double(size) / target)) + rank
    }

    /// The stream nearest a quality, smaller rather than bigger.
    static func pick(from ranked: [ScoredStream], near r: Resolution, minutes: Double) -> ScoredStream? {
        let choices = all(from: ranked, minutes: minutes)
        return (choices.first { $0.resolution <= r } ?? choices.last)?.stream
    }
}
