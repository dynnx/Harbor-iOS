import SwiftUI
import WidgetKit

@main
struct HarborWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SportsNextGameWidget()
        SportsGameLiveActivity()
    }
}

/// Harbor's pine green and gold, so the widgets look like the app.
enum WidgetPalette {
    static let canvas = Color(red: 0.06, green: 0.12, blue: 0.10)
    static let ink = Color(red: 0.96, green: 0.94, blue: 0.89)
    static let muted = Color(red: 0.96, green: 0.94, blue: 0.89).opacity(0.62)
    static let gold = Color(red: 0.86, green: 0.70, blue: 0.36)
    static let live = Color(red: 0.93, green: 0.27, blue: 0.24)

    /// "e20520" → a colour; grey when the feed has none.
    static func team(_ hex: String) -> Color {
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return Color(white: 0.4) }
        return Color(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}

/// A team's short name on its colour, where a logo can't be fetched (Live Activities draw without the network).
struct TeamBadge: View {
    let abbr: String
    let color: String
    var size: CGFloat = 34

    var body: some View {
        Text(abbr)
            .font(.system(size: size * 0.34, weight: .heavy, design: .rounded))
            .minimumScaleFactor(0.6).lineLimit(1)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(WidgetPalette.team(color), in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
    }
}
