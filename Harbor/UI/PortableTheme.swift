import SwiftUI
import UIKit

/// A theme in the form every Harbor app understands: colours, a background picture and the kind of headings.
/// A desktop theme's CSS, scripts and layout are never part of it.
struct PortableTheme: Codable, Hashable, Identifiable {
    struct Colors: Codable, Hashable {
        /// Each `#rrggbbaa`.
        var canvas, surface, elevated, raised: String
        var ink, inkMuted, inkSubtle: String
        var edge, edgeSoft, accent, danger: String
    }
    struct Background: Codable, Hashable { var dim: Double }

    var id: String
    var name: String
    var credit: String?
    var colors: Colors
    var background: Background?
    var serif: Bool

    static let prefix = "user:"

    static func newID(_ name: String) -> String {
        let slug = name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let tidy = String(slug).split(separator: "-").joined(separator: "-").prefix(40)
        return prefix + tidy + "-" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
    }

    /// The theme with only sound values in it and text that can be read, or nil when it isn't a theme.
    /// Anything that comes from a file or another device goes through here.
    var checked: PortableTheme? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.hasPrefix(Self.prefix), (6...120).contains(id.count), !name.isEmpty,
              let canvas = RGBA(hex: colors.canvas)?.solid, let surface = RGBA(hex: colors.surface)?.over(canvas),
              let elevated = RGBA(hex: colors.elevated)?.over(canvas), let raised = RGBA(hex: colors.raised)?.over(canvas),
              let ink = RGBA(hex: colors.ink)?.over(canvas), let muted = RGBA(hex: colors.inkMuted)?.over(canvas),
              let subtle = RGBA(hex: colors.inkSubtle)?.over(canvas), let edge = RGBA(hex: colors.edge),
              let edgeSoft = RGBA(hex: colors.edgeSoft), let accent = RGBA(hex: colors.accent)?.over(canvas),
              let danger = RGBA(hex: colors.danger)?.over(canvas) else { return nil }
        var t = self
        t.name = String(name.prefix(60))
        t.credit = credit?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty.map { String($0.prefix(80)) }
        // Text sits on cards as well as on the page, so it has to read on both.
        t.colors = Colors(canvas: canvas.hex, surface: surface.hex, elevated: elevated.hex, raised: raised.hex,
                          ink: ink.readable(on: [canvas, surface], atLeast: 4.5).hex,
                          inkMuted: muted.readable(on: [canvas, surface], atLeast: 3).hex,
                          inkSubtle: subtle.readable(on: [canvas, surface], atLeast: 3).hex,
                          edge: edge.hex, edgeSoft: edgeSoft.hex,
                          accent: accent.readable(on: [canvas], atLeast: 1.6).hex, danger: danger.readable(on: [canvas], atLeast: 3).hex)
        t.background = background.map { Background(dim: $0.dim.isFinite ? min(max($0.dim, 0), 1) : 0.65) }
        return t
    }

    var isLight: Bool { (RGBA(hex: colors.canvas)?.luminance ?? 0) > 0.35 }

    /// Colours for the app. A light theme turns dark again in the places that stay dark: the player, Live TV and
    /// the manga reader.
    var palette: ThemePalette {
        let dark = ThemePreset.harbor.palette, light = isLight
        func c(_ hex: String, _ night: Color) -> Color {
            let own = RGBA(hex: hex)?.color ?? night
            guard light else { return own }
            let day = UIColor(own), other = UIColor(night)
            return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? other : day })
        }
        return ThemePalette(canvas: c(colors.canvas, dark.canvas), surface: c(colors.surface, dark.surface),
                            elevated: c(colors.elevated, dark.elevated), raised: c(colors.raised, dark.raised),
                            ink: c(colors.ink, dark.ink), inkMuted: c(colors.inkMuted, dark.inkMuted),
                            inkSubtle: c(colors.inkSubtle, dark.inkSubtle), edge: c(colors.edge, dark.edge),
                            edgeSoft: c(colors.edgeSoft, dark.edgeSoft),
                            accent: RGBA(hex: colors.accent)?.color ?? dark.accent,
                            danger: RGBA(hex: colors.danger)?.color ?? dark.danger)
    }

    /// Text on top of the accent: whichever of dark and white reads better.
    var onAccent: Color {
        guard let a = RGBA(hex: colors.accent) else { return .black }
        let dark = RGBA(r: 0.09, g: 0.08, b: 0.07)
        return a.contrast(with: dark) >= a.contrast(with: .white) ? dark.color : .white
    }
}

// MARK: - Colour sums

struct RGBA: Hashable {
    var r, g, b: Double
    var a = 1.0

    static let white = RGBA(r: 1, g: 1, b: 1)
    static let black = RGBA(r: 0, g: 0, b: 0)

    init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("#") else { return nil }
        s.removeFirst()
        if s.count == 3 || s.count == 4 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, s.allSatisfy(\.isHexDigit), let v = UInt64(s, radix: 16) else { return nil }
        let full = s.count == 6 ? v << 8 | 0xFF : v
        func part(_ shift: UInt64) -> Double { Double((full >> shift) & 0xFF) / 255 }
        self.init(r: part(24), g: part(16), b: part(8), a: part(0))
    }

    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func clamp(_ x: CGFloat) -> Double { min(max(Double(x), 0), 1) }
        self.init(r: clamp(r), g: clamp(g), b: clamp(b), a: clamp(a))
    }

    /// A CSS colour as desktop themes write them: hex, rgb(), hsl(), oklch(), oklab() or color().
    init?(css raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let hex = RGBA(hex: s) { self = hex; return }
        if s == "white" { self = .white; return }
        if s == "black" { self = .black; return }
        if s == "transparent" { self.init(r: 0, g: 0, b: 0, a: 0); return }
        guard let open = s.firstIndex(of: "("), s.hasSuffix(")") else { return nil }
        let name = String(s[..<open])
        var parts = s[s.index(after: open)...].dropLast().split { $0 == "," || $0 == "/" || $0.isWhitespace }.map(String.init)
        var space = "srgb"
        if name == "color", !parts.isEmpty { space = parts.removeFirst() }
        guard parts.count >= 3 else { return nil }
        /// A number, or a share of `whole` when it is a percentage.
        func n(_ i: Int, _ whole: Double = 1) -> Double? {
            let p = parts[i]
            if p == "none" { return 0 }
            if p.hasSuffix("%") { return Double(p.dropLast()).map { $0 / 100 * whole } }
            for (unit, scale) in [("deg", 1.0), ("grad", 0.9), ("rad", 180 / .pi), ("turn", 360)] where p.hasSuffix(unit) {
                return Double(p.dropLast(unit.count)).map { $0 * scale }
            }
            return Double(p)
        }
        guard let x = n(0, name.hasPrefix("rgb") ? 255 : 1), let y = n(1, name.hasPrefix("rgb") ? 255 : name.hasPrefix("ok") ? 0.4 : 1),
              let z = n(2, name.hasPrefix("rgb") ? 255 : name.hasPrefix("ok") ? 0.4 : 1) else { return nil }
        let alpha = min(max(parts.count > 3 ? n(3) ?? 1 : 1, 0), 1)
        guard [x, y, z].allSatisfy(\.isFinite) else { return nil }
        func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
        switch name {
        case "rgb", "rgba":
            self.init(r: clamp(x / 255), g: clamp(y / 255), b: clamp(z / 255), a: alpha)
        case "hsl", "hsla":
            let h = (x.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 30
            let sat = clamp(y), l = clamp(z), k = sat * min(l, 1 - l)
            func f(_ n: Double) -> Double { let t = (n + h).truncatingRemainder(dividingBy: 12); return l - k * max(-1, min(t - 3, 9 - t, 1)) }
            self.init(r: f(0), g: f(8), b: f(4), a: alpha)
        case "oklch":
            self.init(Color.oklch(x, y, z))
            a = alpha
        case "oklab":
            self.init(Color.oklch(x, hypot(y, z), atan2(z, y) * 180 / .pi))
            a = alpha
        case "color" where space == "srgb" || space == "display-p3":
            self.init(Color(space == "srgb" ? .sRGB : .displayP3, red: x, green: y, blue: z))
            a = alpha
        default: return nil
        }
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    var hex: String {
        func p(_ v: Double) -> String { String(format: "%02x", Int((min(max(v, 0), 1) * 255).rounded())) }
        return "#" + p(r) + p(g) + p(b) + p(a)
    }
    var solid: RGBA { RGBA(r: r, g: g, b: b) }

    func over(_ base: RGBA) -> RGBA { base.mixed(with: self, a) }
    func mixed(with other: RGBA, _ share: Double) -> RGBA {
        RGBA(r: r + (other.r - r) * share, g: g + (other.g - g) * share, b: b + (other.b - b) * share)
    }

    var luminance: Double {
        func f(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }
    func contrast(with other: RGBA) -> Double {
        let x = luminance, y = other.luminance
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// This colour, moved towards white or black only as far as it takes to read on every one of `grounds`.
    func readable(on grounds: [RGBA], atLeast wanted: Double) -> RGBA {
        func worst(_ c: RGBA) -> Double { grounds.map { c.contrast(with: $0) }.min() ?? 21 }
        guard worst(self) < wanted else { return self }
        let goal = worst(.white) >= worst(.black) ? RGBA.white : .black
        for step in 1...20 {
            let c = mixed(with: goal, Double(step) / 20)
            if worst(c) >= wanted { return c }
        }
        return goal
    }
}

// MARK: - Theme files

/// Reads the themes desktop Harbor exports (`.harborstyle` and `.json`). Colours, name, font kind and background
/// picture come along; CSS, HTML and scripts are skipped without being looked at.
enum ThemeFile {
    struct Failure: LocalizedError { let text: String; var errorDescription: String? { text } }
    static let maxBytes = 24 << 20

    /// The theme and where its picture is: a `data:` or `https:` address.
    static func read(_ data: Data) throws -> (theme: PortableTheme, image: String?) {
        guard data.count <= maxBytes, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw Failure(text: "This file isn't a Harbor theme.")
        }
        let clean = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        if let own = try? JSONDecoder().decode(PortableTheme.self, from: Data(clean.utf8)) {
            var theme = own
            if !theme.id.hasPrefix(PortableTheme.prefix) { theme.id = PortableTheme.newID(theme.name) }
            theme.background = nil      // its picture travels on its own, not in the file
            guard let good = theme.checked else { throw Failure(text: "Some colours in this theme can't be read.") }
            return (good, nil)
        }
        let json = (try? JSONSerialization.jsonObject(with: Data(clean.utf8))) as? [String: Any]
        return try theme(from: json ?? manifest(clean))
    }

    private static func theme(from o: [String: Any]) throws -> (theme: PortableTheme, image: String?) {
        guard let name = (o["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw Failure(text: "This file has no theme in it, or the theme has no name.")
        }
        guard let tokens = o["tokens"] as? [String: Any] else { throw Failure(text: "This theme has no colours in it.") }
        func token(_ key: String, over base: RGBA? = nil) throws -> String {
            guard let raw = tokens["--color-" + key] as? String, let c = RGBA(css: raw) else {
                throw Failure(text: "One of this theme's colours can't be read (\(key)).")
            }
            return (base.map { c.over($0) } ?? c).hex
        }
        let canvas = try token("canvas"), base = RGBA(hex: canvas)?.solid
        let colors = PortableTheme.Colors(
            canvas: canvas, surface: try token("surface", over: base), elevated: try token("elevated", over: base),
            raised: try token("raised", over: base), ink: try token("ink", over: base), inkMuted: try token("ink-muted", over: base),
            inkSubtle: try token("ink-subtle", over: base), edge: try token("edge"), edgeSoft: try token("edge-soft"),
            accent: try token("accent", over: base), danger: (try? token("danger", over: base)) ?? "#ef5a5aff")
        let background = o["background"] as? [String: Any]
        let image = (background?["image"] as? String).flatMap { $0.hasPrefix("data:image/") || $0.hasPrefix("https://") ? $0 : nil }
        let font = o["fontPair"] as? String ?? "sentient-switzer"
        let theme = PortableTheme(id: PortableTheme.newID(name), name: name, credit: nil, colors: colors,
                                  background: image == nil ? nil : .init(dim: (background?["dim"] as? NSNumber)?.doubleValue ?? 0.65),
                                  serif: ["sentient-switzer", "fraunces-inter"].contains(font))
        guard let good = theme.checked else { throw Failure(text: "Some colours in this theme can't be read.") }
        return (good, image)
    }

    /// The `.harborstyle` form: "name: value" lines, then blocks that start with "@tokens", "@css" and so on.
    private static func manifest(_ text: String) -> [String: Any] {
        var out: [String: Any] = [:], tokens: [String: String] = [:], background: [String: Any] = [:]
        var block: String?
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if ["@tokens", "@css", "@html", "@js"].contains(t.lowercased()) { block = t.lowercased(); continue }
            guard !t.isEmpty, !t.hasPrefix("#"), let colon = t.firstIndex(of: ":") else { continue }
            let key = t[..<colon].trimmingCharacters(in: .whitespaces)
            var value = t[t.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if block == "@tokens" {
                if value.hasSuffix(";") { value.removeLast() }
                if key.hasPrefix("--") { tokens[key] = value }
            } else if block == nil {
                switch key.lowercased() {
                case "name": out["name"] = value
                case "font": out["fontPair"] = value
                case "bg-image": background["image"] = value
                case "bg-dim": background["dim"] = Double(value).map { NSNumber(value: $0) }
                default: break
                }
            }
        }
        if !tokens.isEmpty { out["tokens"] = tokens }
        if !background.isEmpty { out["background"] = background }
        return out
    }

    static func picture(_ address: String) async -> Data? {
        if address.hasPrefix("data:") {
            guard let comma = address.firstIndex(of: ","), address[..<comma].hasSuffix(";base64") else { return nil }
            return Data(base64Encoded: String(address[address.index(after: comma)...]), options: .ignoreUnknownCharacters)
        }
        guard let url = URL(string: address), url.scheme == "https" else { return nil }
        return try? await HTTP.data(url, timeout: 20)
    }
}

/// Background pictures: JPEG, longest side 1600, at most 300 KB, the same in every Harbor app.
enum ThemeArt {
    static let maxBytes = 300_000

    /// A picture made ready to keep and send, or nil when the data isn't a JPEG or PNG (or another format `anyFormat` allows).
    static func prepared(_ data: Data, anyFormat: Bool = false) -> Data? {
        let isJPEG = data.starts(with: [0xFF, 0xD8, 0xFF]), isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        guard anyFormat || isJPEG || isPNG, data.count <= ThemeFile.maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var side = 1600
        while side >= 800 {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let image = UIImage(cgImage: cg)
            for quality in [0.82, 0.7, 0.55, 0.4] {
                if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= maxBytes { return jpeg }
            }
            side -= 400
        }
        return nil
    }
}
