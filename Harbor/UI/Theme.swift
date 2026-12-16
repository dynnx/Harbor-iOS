import SwiftUI
import Observation

// Harbor's design tokens, ported from the desktop app's `@theme` block (src/index.css).
// Dark-only, warm amber accent, serif display type over a neutral cool-grey canvas.

extension Color {
    /// OKLCH → sRGB, so tokens can be written exactly as they are in Harbor's CSS.
    static func oklch(_ L: Double, _ C: Double, _ hDeg: Double, alpha: Double = 1) -> Color {
        let h = hDeg * .pi / 180
        let a = C * cos(h), b = C * sin(h)
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        func gamma(_ x: Double) -> Double {
            let v = x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
            return min(max(v, 0), 1)
        }
        return Color(.sRGB,
                     red: gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                     green: gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                     blue: gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
                     opacity: alpha)
    }

    // Themed tokens. These read the active `ThemePreset` through `ThemeStore`, an `@Observable`,
    // so any view body that touches them re-renders when the theme changes.
    static var canvasBase: Color { ThemeStore.shared.palette.canvas }
    static var surface: Color { ThemeStore.shared.palette.surface }
    static var elevated: Color { ThemeStore.shared.palette.elevated }
    static var raised: Color { ThemeStore.shared.palette.raised }
    static var ink: Color { ThemeStore.shared.palette.ink }
    static var inkMuted: Color { ThemeStore.shared.palette.inkMuted }
    static var inkSubtle: Color { ThemeStore.shared.palette.inkSubtle }
    static var edge: Color { ThemeStore.shared.palette.edge }
    static var edgeSoft: Color { ThemeStore.shared.palette.edgeSoft }
    static let danger = oklch(0.62, 0.19, 25)
    static let success = oklch(0.72, 0.15, 150)
    static let harborGold = Color(red: 0xE0 / 255, green: 0xA3 / 255, blue: 0x3E / 255)

    /// Page background. Pure black when the AMOLED setting is on.
    @MainActor static var canvas: Color { AppSettings.shared.amoledBlack ? .black : canvasBase }
    /// Live accent colour: the theme's own accent, unless the user has picked one in the accent picker since.
    @MainActor static var accent: Color {
        let store = ThemeStore.shared
        if FestiveStore.shared.themeOn { return store.palette.accent }
        let chosen = AppSettings.shared.accent
        if store.preset == .harbor || chosen.rawValue != store.accentBaseline { return chosen.color }
        return store.palette.accent
    }
    @MainActor static var accentSoft: Color { accent.opacity(0.18) }
    /// Text colour that reads on top of the accent.
    static var onAccent: Color { FestiveStore.shared.themeOn ? .white : oklch(0.2, 0.02, 60) }
}

enum Radius {
    static let sm: CGFloat = 6
    static let md: CGFloat = 10
    static let lg: CGFloat = 14
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 28
}

enum Spacing {
    /// Horizontal page gutter.
    static let page: CGFloat = 16
    static let rail: CGFloat = 12
    static let section: CGFloat = 28
}

extension Font {
    /// Serif display face (Harbor uses Sentient; New York is the native equivalent).
    static func display(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    /// Condensed-feeling numerals for rank badges.
    static func rank(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy, design: .default).width(.condensed)
    }
}

extension Animation {
    /// Harbor's `--ease-out` cubic-bezier(0.16, 1, 0.3, 1).
    static func harbor(_ duration: Double = 0.25) -> Animation { .timingCurve(0.16, 1, 0.3, 1, duration: duration) }
}

extension ShapeStyle where Self == Color {
    static var harborCanvas: Color { Color.canvasBase }
}

extension View {
    /// Standard page background.
    func harborBackground() -> some View { background(Color.canvas.ignoresSafeArea()) }

    /// Hairline-bordered card surface.
    func harborCard(radius: CGFloat = Radius.lg, fill: Color = .surface) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
    }
}

/// Press feedback used by cards and rows: a small scale-down, like the desktop app's `active:scale-95`.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.harbor(0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressScaleStyle {
    static var pressScale: PressScaleStyle { PressScaleStyle() }
}

/// Filled capsule button ("Play").
struct PrimaryPillStyle: ButtonStyle {
    var tint: Color = .ink
    var foreground: Color = .canvasBase
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 22)
            .frame(minHeight: 50)
            .background(tint, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.harbor(0.2), value: configuration.isPressed)
    }
}

/// Quiet translucent capsule / circle button.
struct GlassPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 18)
            .frame(minHeight: 50)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.harbor(0.2), value: configuration.isPressed)
    }
}

enum Haptics {
    /// Mirrors the Haptic feedback setting; read straight from defaults so this works off the main actor.
    private static var on: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
    static func tap() { if on { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func select() { if on { UISelectionFeedbackGenerator().selectionChanged() } }
    static func success() { if on { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func warn() { if on { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }
}

// MARK: - Theme presets

/// The colour tokens a theme can change. Everything else (danger, success, radii, type) is shared.
struct ThemePalette {
    var canvas, surface, elevated, raised: Color
    var ink, inkMuted, inkSubtle: Color
    var edge, edgeSoft: Color
    var accent: Color
}

/// Desktop Harbor's built-in themes (src/lib/theme.ts), colours only. The app stays dark, so MinUI uses the
/// desktop "MinUI Dark" tokens, and themes whose surfaces are translucent on desktop are flattened onto their canvas.
enum ThemePreset: String, CaseIterable, Identifiable {
    case harbor, nord, stremio, crunchy, royal, dracula, forest, noir, aurora, minui, velvet
    var id: String { rawValue }

    var title: String {
        switch self {
        case .harbor: "Harbor"
        case .nord: "Nord"
        case .stremio: "Stremio"
        case .crunchy: "Crunchy"
        case .royal: "Royal"
        case .dracula: "Dracula"
        case .forest: "Forest"
        case .noir: "Noir"
        case .aurora: "Aurora"
        case .minui: "MinUI"
        case .velvet: "Velvet"
        }
    }

    var palette: ThemePalette {
        func hex(_ v: UInt32, _ alpha: Double = 1) -> Color {
            Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255, opacity: alpha)
        }
        /// iOS keeps the faintest text a step brighter than desktop for legibility on small screens:
        /// a third of the way from muted towards the desktop "subtle" value.
        func subtle(_ muted: UInt32, _ desktop: UInt32) -> Color {
            func ch(_ shift: UInt32) -> Double {
                let a = Double((muted >> shift) & 0xFF), b = Double((desktop >> shift) & 0xFF)
                return (a + (b - a) * 0.32) / 255
            }
            return Color(.sRGB, red: ch(16), green: ch(8), blue: ch(0), opacity: 1)
        }
        func make(_ canvas: UInt32, _ surface: UInt32, _ elevated: UInt32, _ raised: UInt32,
                  ink: UInt32, muted: UInt32, subtle desktopSubtle: UInt32,
                  edge: (UInt32, Double), soft: (UInt32, Double), accent: UInt32) -> ThemePalette {
            ThemePalette(canvas: hex(canvas), surface: hex(surface), elevated: hex(elevated), raised: hex(raised),
                         ink: hex(ink), inkMuted: hex(muted), inkSubtle: subtle(muted, desktopSubtle),
                         edge: hex(edge.0, edge.1), edgeSoft: hex(soft.0, soft.1), accent: hex(accent))
        }
        switch self {
        case .harbor:
            return ThemePalette(canvas: .oklch(0.18, 0.004, 260), surface: .oklch(0.22, 0.004, 260),
                                elevated: .oklch(0.27, 0.004, 260), raised: .oklch(0.32, 0.004, 260),
                                ink: .oklch(0.97, 0.003, 260), inkMuted: .oklch(0.72, 0.003, 260),
                                inkSubtle: .oklch(0.65, 0.003, 260),
                                edge: .oklch(0.36, 0.004, 260, alpha: 0.55), edgeSoft: .oklch(0.36, 0.004, 260, alpha: 0.25),
                                accent: .oklch(0.78, 0.13, 60))
        case .nord:
            return make(0x2E3440, 0x353A47, 0x3B4252, 0x434C5E, ink: 0xECEFF4, muted: 0xD8DEE9, subtle: 0x8B95A4,
                        edge: (0x4C566A, 0.55), soft: (0x4C566A, 0.25), accent: 0x88C0D0)
        case .stremio:
            // Desktop ink is white at 90 / 60 / 35 %; flattened onto the canvas here.
            return make(0x0C0B11, 0x181434, 0x1F1B3F, 0x2A2358, ink: 0xE7E7E7, muted: 0x9E9DA0, subtle: 0x616064,
                        edge: (0xFFFFFF, 0.14), soft: (0xFFFFFF, 0.06), accent: 0x7B5BF5)
        case .crunchy:
            return make(0x000000, 0x151515, 0x272727, 0x414141, ink: 0xFFFFFF, muted: 0xBBBBBB, subtle: 0x8C8C8C,
                        edge: (0xFFFFFF, 0.10), soft: (0xFFFFFF, 0.05), accent: 0xFF640A)
        case .royal:
            return make(0x0C1118, 0x141A24, 0x1C2230, 0x262D3D, ink: 0xF5F6FA, muted: 0xB8BCCA, subtle: 0x6D7384,
                        edge: (0x2E3647, 0.63), soft: (0x2E3647, 0.30), accent: 0xF08032)
        case .dracula:
            return make(0x282A36, 0x21222C, 0x44475A, 0x565969, ink: 0xF8F8F2, muted: 0xD6D6D0, subtle: 0x6272A4,
                        edge: (0x6272A4, 0.55), soft: (0x6272A4, 0.25), accent: 0xBD93F9)
        case .forest:
            return ThemePalette(canvas: .oklch(0.18, 0.018, 145), surface: .oklch(0.22, 0.020, 145),
                                elevated: .oklch(0.26, 0.024, 145), raised: .oklch(0.31, 0.026, 145),
                                ink: .oklch(0.97, 0.012, 140), inkMuted: .oklch(0.74, 0.020, 140),
                                inkSubtle: .oklch(0.67, 0.021, 140),
                                edge: .oklch(0.38, 0.028, 145, alpha: 0.55), edgeSoft: .oklch(0.38, 0.028, 145, alpha: 0.25),
                                accent: .oklch(0.80, 0.15, 145))
        case .noir:
            return make(0x000000, 0x070707, 0x0E0E0E, 0x1A1A1A, ink: 0xF5F5F5, muted: 0x9A9A9A, subtle: 0x555555,
                        edge: (0xFFFFFF, 0.08), soft: (0xFFFFFF, 0.03), accent: 0xFFFFFF)
        case .aurora:
            // Desktop surfaces are white at 4 / 7 / 11 % over the canvas; flattened here.
            return make(0x06112A, 0x101B33, 0x172239, 0x212B41, ink: 0xF4F9FF, muted: 0xC7D8EE, subtle: 0x7D96BD,
                        edge: (0xFFFFFF, 0.18), soft: (0xFFFFFF, 0.08), accent: 0x7CD6FF)
        case .minui:
            return make(0x101014, 0x17171C, 0x1E1E25, 0x26262E, ink: 0xF4F4F5, muted: 0xA1A1AA, subtle: 0x63636B,
                        edge: (0xFFFFFF, 0.12), soft: (0xFFFFFF, 0.06), accent: 0x14B8A6)
        case .velvet:
            return make(0x160C1B, 0x1F1226, 0x2B1934, 0x382242, ink: 0xF6EFE3, muted: 0xC4B6A2, subtle: 0x7A6C64,
                        edge: (0xD4B562, 0.18), soft: (0xD4B562, 0.08), accent: 0xD4B562)
        }
    }
}

/// The active theme. Not main-actor bound so the colour tokens stay usable from any context (default
/// arguments, button styles); it is only ever written from the main thread.
@Observable
final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()
    private static let presetKey = "themePreset"
    private static let baselineKey = "themePresetAccentBaseline"

    /// Selected preset, persisted under "themePreset".
    private(set) var preset: ThemePreset
    private var presetPalette: ThemePalette
    /// The preset's colours, or Christmas's while the season is on (`FestiveStore`).
    var palette: ThemePalette { FestiveStore.shared.themeOn ? FestiveStore.palette : presetPalette }
    /// The accent-picker value at the moment the theme was chosen. While the picker still shows it, the theme's
    /// own accent is used; picking a different accent afterwards overrides the theme.
    private(set) var accentBaseline: String

    private init() {
        let d = UserDefaults.standard
        let p = ThemePreset(rawValue: d.string(forKey: Self.presetKey) ?? "") ?? .harbor
        preset = p
        presetPalette = p.palette
        accentBaseline = d.string(forKey: Self.baselineKey) ?? ""
    }

    @MainActor
    func select(_ new: ThemePreset) {
        let d = UserDefaults.standard
        accentBaseline = AppSettings.shared.accent.rawValue
        d.set(accentBaseline, forKey: Self.baselineKey)
        preset = new
        presetPalette = new.palette
        d.set(new.rawValue, forKey: Self.presetKey)
    }

    /// True when the accent picker is overriding the theme's own accent.
    @MainActor var accentIsOverridden: Bool {
        preset != .harbor && AppSettings.shared.accent.rawValue != accentBaseline
    }

    /// Drops the accent override so the theme's own accent shows again.
    @MainActor func useThemeAccent() {
        accentBaseline = AppSettings.shared.accent.rawValue
        UserDefaults.standard.set(accentBaseline, forKey: Self.baselineKey)
    }
}
