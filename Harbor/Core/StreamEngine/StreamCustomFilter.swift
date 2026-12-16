import Foundation

/// A named filter of the user's own ("4K remux", "Small files"). Nothing chosen in a group means anything goes.
/// The groups hold the labels the stream rows show ("4K", "WEB-DL", "HEVC", "Atmos").
struct StreamCustomFilter: Codable, Hashable, Identifiable, Sendable {
    var id: String = UUID().uuidString.lowercased()
    var name: String
    var resolution: [String] = []
    var source: [String] = []
    var codec: [String] = []
    var audio: [String] = []
    var requireHDR = false
    var cachedOnly = false
    var minSeeders = 0
    var maxSizeGB = 0.0

    static let resolutions = ["4K", "1080p", "720p", "480p", "SD"]
    static let sources = ["REMUX", "BluRay", "WEB-DL", "WEBRip", "BDRip", "HDRip", "DVDRip", "HDTV"]
    static let codecs = ["HEVC", "AVC", "AV1", "VP9"]
    static let audios = ["Atmos", "TrueHD", "DTS-HD MA", "DTS", "DD+", "AC3", "AAC", "Opus", "FLAC"]

    func matches(_ p: ParsedStream) -> Bool {
        if !resolution.isEmpty && !resolution.contains(p.resolution.label) { return false }
        if !source.isEmpty && !source.contains(p.source.label) && !(p.remux && source.contains("REMUX")) { return false }
        if !codec.isEmpty && !codec.contains(p.codec.label) { return false }
        if !audio.isEmpty && !audio.contains(p.audioCodec.label) { return false }
        if requireHDR && p.hdr == nil { return false }
        if minSeeders > 0, (p.seeders ?? -1) < minSeeders { return false }
        if maxSizeGB > 0, let size = p.size, Double(size) > maxSizeGB * 1_073_741_824 { return false }
        return true
    }

    /// "4K +1 · REMUX · HDR · up to 60 GB"
    var summary: String {
        func multi(_ values: [String]) -> String? {
            guard let first = values.first else { return nil }
            return values.count == 1 ? first : "\(first) +\(values.count - 1)"
        }
        var parts = [multi(resolution), multi(source), multi(codec), multi(audio)].compactMap { $0 }
        if requireHDR { parts.append("HDR") }
        if cachedOnly { parts.append("Cached") }
        if minSeeders > 0 { parts.append("\(minSeeders)+ seeds") }
        if maxSizeGB > 0 { parts.append("up to \(Int(maxSizeGB)) GB") }
        return parts.isEmpty ? "Anything goes" : parts.joined(separator: " · ")
    }
}
