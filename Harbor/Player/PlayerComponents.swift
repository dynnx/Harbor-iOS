import SwiftUI

// Small building blocks shared by the player's overlays and panels.

/// Round glass icon button with a 44 pt target.
struct PlayerIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 17
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(isOn ? Color.accent : Color.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .playerGlass(in: Circle(), interactive: true)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Capsule glass button with an icon and (when there is room) a title.
struct PlayerPillButton: View {
    let symbol: String
    let title: String
    var showsTitle = true
    var value: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                if showsTitle {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, showsTitle ? 15 : 0)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .playerGlass(in: Capsule(), interactive: true)
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "")
    }
}

/// A selectable row in a player panel.
struct PlayerPanelRow<Accessory: View>: View {
    let title: String
    var detail: String?
    var isSelected = false
    var isLoading = false
    let action: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                accessory()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(Color.inkMuted)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                if isLoading {
                    ProgressView().tint(Color.ink)
                } else if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(isSelected ? Color.white.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension PlayerPanelRow where Accessory == EmptyView {
    init(title: String, detail: String? = nil, isSelected: Bool = false, isLoading: Bool = false,
         action: @escaping () -> Void) {
        self.init(title: title, detail: detail, isSelected: isSelected, isLoading: isLoading, action: action) {
            EmptyView()
        }
    }
}

struct PlayerSectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(Color.inkSubtle)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "− value +" stepper row used for delays and sizes.
struct PlayerStepperRow: View {
    let title: String
    let value: String
    let decrement: () -> Void
    let increment: () -> Void
    var reset: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(Color.ink)
                Text(value).font(.footnote.monospacedDigit()).foregroundStyle(Color.inkMuted)
            }
            Spacer(minLength: 8)
            if let reset {
                Button("Reset", action: reset)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
            }
            stepButton("minus", "Decrease \(title)", decrement)
            stepButton("plus", "Increase \(title)", increment)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private func stepButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: { action(); Haptics.select() }) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.ink)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.1), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

extension Double {
    /// "+0.25 s" / "0 s".
    var delayString: String {
        abs(self) < 0.001 ? "0 s" : String(format: "%+.2f s", self)
    }
    /// "1×", "1.25×".
    var speedString: String {
        let text = String(format: "%.2f", self)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        return text + "×"
    }
}

/// `gobackward.10`-style glyph for a seek step, falling back to the plain arrow.
func seekSymbol(forward: Bool, step: Int) -> String {
    let base = forward ? "goforward" : "gobackward"
    return [5, 10, 15, 30, 45, 60, 75, 90].contains(step) ? "\(base).\(step)" : base
}

extension View {
    /// Liquid Glass with a slight dark tint so labels stay readable over bright video.
    func playerGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        let glass = Glass.regular.tint(Color.black.opacity(0.32))
        return glassEffect(interactive ? glass.interactive() : glass, in: shape)
    }
}
