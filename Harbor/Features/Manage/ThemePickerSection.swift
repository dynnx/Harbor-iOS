import SwiftUI

/// Appearance → Theme. A Form `Section` with a swatch card per preset; drop it into the Appearance page.
struct ThemePickerSection: View {
    private var store: ThemeStore { .shared }

    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(ThemePreset.offered) { preset in
                    ThemeSwatchCard(title: preset.title, palette: preset.palette, isSelected: store.activeID == preset.rawValue) {
                        Haptics.select()
                        withAnimation(.harbor()) { store.select(preset) }
                    }
                }
            }
            .padding(.vertical, 6)

            if store.accentIsOverridden {
                Button {
                    Haptics.select()
                    withAnimation(.harbor()) { store.useThemeAccent() }
                } label: {
                    SettingLabel(title: "Use \(store.activeTitle)'s accent",
                                 detail: "You picked your own accent colour. Tap to go back to the one this theme ships with.")
                }
            }
        } header: {
            SettingsHeader("Theme")
        } footer: {
            Text("Studio and Studio grey also have their own layout; Harbor classic is the look from before. Themes change the background, surfaces and text colours. Each comes with its own accent; choosing an accent colour below overrides it.")
        }
        .harborRows()
    }
}

struct ThemeSwatchCard: View {
    let title: String
    let palette: ThemePalette
    var isLight = false
    let isSelected: Bool
    let action: () -> Void

    private var ring: Color {
        if Studio.on { return isSelected ? .ink : .clear }
        return isSelected ? .accent : .edge
    }

    var body: some View {
        let p = palette
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                // A miniature page: canvas, a card on it, two text lines and the accent.
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Capsule().fill(p.accent).frame(width: 22, height: 6)
                        Capsule().fill(p.raised).frame(width: 12, height: 6)
                        Capsule().fill(p.raised).frame(width: 12, height: 6)
                    }
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(p.surface)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Studio.on ? Color.clear : p.edgeSoft, lineWidth: 1))
                        .overlay(alignment: .leading) {
                            VStack(alignment: .leading, spacing: 4) {
                                Capsule().fill(p.ink).frame(width: 34, height: 4)
                                Capsule().fill(p.inkMuted).frame(width: 48, height: 3)
                                Capsule().fill(p.elevated).frame(width: 26, height: 3)
                            }
                            .padding(.leading, 7)
                        }
                        .frame(height: 30)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.canvas, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .environment(\.colorScheme, isLight ? .light : .dark)
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(ring, lineWidth: isSelected ? 2 : 1))

                HStack(spacing: 4) {
                    Text(title).font(Studio.on ? .studio(Studio.metaSize, .medium) : .footnote.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.ink : Color.inkMuted).lineLimit(1)
                    if isSelected, !Studio.on {
                        Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accent)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel("\(title) theme")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
