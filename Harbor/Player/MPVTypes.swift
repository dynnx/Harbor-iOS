import Foundation
import CoreGraphics

// Plain value types shared between the mpv engine and the player UI. Nothing here imports Libmpv.

/// A decoded mpv property value.
enum MPVValue {
    case none
    case flag(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    /// `MPV_FORMAT_NODE` converted to Foundation values (`[Any]`, `[String: Any]`, `String`, `Int64`, `Double`, `Bool`).
    case node(Any)

    var bool: Bool? { if case .flag(let v) = self { return v }; return nil }
    var double: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        default: return nil
        }
    }
    var int: Int? {
        switch self {
        case .int(let v): return Int(v)
        case .double(let v): return v.isFinite ? Int(v) : nil
        default: return nil
        }
    }
    var string: String? { if case .string(let v) = self { return v }; return nil }
    var array: [[String: Any]]? {
        if case .node(let v) = self { return v as? [[String: Any]] }
        return nil
    }
}

/// Events published by `MPVPlayerEngine` on the main thread.
enum MPVEvent {
    case property(name: String, value: MPVValue)
    case startFile
    case fileLoaded
    /// First frame after a load or a seek is on screen / audio is running.
    case playbackRestart
    /// The file ended without an error (only seen when `keep-open` does not apply, e.g. a stop).
    case endFile
    case endFileError(String)
}

struct PlayerTrack: Identifiable, Hashable {
    enum Kind: String { case video, audio, sub }
    var id: Int
    var kind: Kind
    var title: String?
    var lang: String?
    var codec: String?
    var channels: Int?
    var isDefault = false
    var isForced = false
    var isExternal = false
    var isSelected = false
    var externalFilename: String?
    var width: Int?
    var height: Int?
    var fps: Double?

    init?(node: [String: Any]) {
        guard let id = (node["id"] as? Int64).map(Int.init),
              let kind = (node["type"] as? String).flatMap(Kind.init(rawValue:)) else { return nil }
        self.id = id
        self.kind = kind
        title = (node["title"] as? String)?.nilIfBlank
        lang = (node["lang"] as? String)?.nilIfBlank
        codec = (node["codec"] as? String)?.nilIfBlank
        channels = (node["demux-channel-count"] as? Int64).map(Int.init)
        isDefault = node["default"] as? Bool ?? false
        isForced = node["forced"] as? Bool ?? false
        isExternal = node["external"] as? Bool ?? false
        isSelected = node["selected"] as? Bool ?? false
        externalFilename = node["external-filename"] as? String
        width = (node["demux-w"] as? Int64).map(Int.init)
        height = (node["demux-h"] as? Int64).map(Int.init)
        fps = node["demux-fps"] as? Double
    }

    var languageName: String {
        guard let lang else { return "Unknown" }
        return LanguageNames.name(for: lang)
    }

    /// "5.1", "Stereo", "7.1"…
    var channelLabel: String? {
        guard let channels else { return nil }
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(channels) ch"
        }
    }

    var codecLabel: String? {
        guard let codec else { return nil }
        switch codec.lowercased() {
        case "eac3": return "Dolby Digital+"
        case "ac3": return "Dolby Digital"
        case "truehd": return "TrueHD"
        case "dts": return "DTS"
        case "aac": return "AAC"
        case "opus": return "Opus"
        case "flac": return "FLAC"
        case "mp3": return "MP3"
        case "vorbis": return "Vorbis"
        case "subrip": return "SRT"
        case "ass", "ssa": return "ASS"
        case "hdmv_pgs_subtitle": return "PGS"
        case "dvd_subtitle": return "VobSub"
        case "webvtt": return "WebVTT"
        case "mov_text": return "Text"
        default: return codec.uppercased()
        }
    }
}

struct PlayerChapter: Identifiable, Hashable {
    var id: Int
    var title: String
    var time: Double
}

enum AspectMode: String, CaseIterable, Identifiable {
    case fit, fill, stretch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        case .stretch: "Stretch"
        }
    }
    var symbol: String {
        switch self {
        case .fit: "rectangle.arrowtriangle.2.inward"
        case .fill: "rectangle.arrowtriangle.2.outward"
        case .stretch: "arrow.up.left.and.arrow.down.right"
        }
    }
    var next: AspectMode {
        switch self {
        case .fit: .fill
        case .fill: .stretch
        case .stretch: .fit
        }
    }
}

/// One line of the playback statistics overlay.
struct PlayerStat: Identifiable, Hashable {
    var id: String { label }
    var label: String
    var value: String
}

extension String {
    var nilIfBlank: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
