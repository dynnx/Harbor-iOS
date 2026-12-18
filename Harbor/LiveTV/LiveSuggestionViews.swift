import SwiftUI

/// The free channel lists, one row each. "Add" asks before anything is added.
struct LiveSuggestionRow: View {
    let suggestion: LiveSuggestion
    @State private var isAsking = false
    private let suggestions = LiveSuggestions.shared

    var body: some View {
        Group { if Studio.on { studio } else { classic } }
            .alert("Add \(suggestion.name)?", isPresented: $isAsking) {
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    Task { if await suggestions.add(suggestion) { Haptics.success() } else { Haptics.warn() } }
                }
            } message: {
                Text("\(suggestion.source) You can remove it in Playlists at any time.")
            }
    }

    private var studio: some View {
        HStack(spacing: 14) {
            LiveSymbolTile(symbol: suggestion.symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(suggestion.name).font(.studio(Studio.bodySize, .medium)).foregroundStyle(Color.ink)
                // Says what may not work, so it is never cut off.
                Text(suggestion.pitch).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                if let failure = suggestions.failures[suggestion.id] {
                    Text(failure).font(.studio(Studio.metaSize)).foregroundStyle(Color.danger).fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                if suggestions.adding.contains(suggestion.id) {
                    ProgressView().controlSize(.small).accessibilityLabel("Adding \(suggestion.name)")
                } else {
                    Button("Add") { isAsking = true }
                        .buttonStyle(.studio(.secondary, size: .small))
                        .accessibilityLabel("Add \(suggestion.name)")
                }
            }
            .frame(minWidth: 56)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
    }

    private var classic: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: suggestion.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.inkMuted)
                .frame(width: 36, height: 36)
                .background(Color.elevated, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                Text(suggestion.pitch).font(.footnote).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                if let failure = suggestions.failures[suggestion.id] { StatusLine(kind: .failure, text: failure) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if suggestions.adding.contains(suggestion.id) {
                ProgressView().frame(minWidth: 52, minHeight: 32)
            } else {
                Button("Add") { isAsking = true }
                    .buttonStyle(.bordered).controlSize(.small)
                    .accessibilityLabel("Add \(suggestion.name)")
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 4)
    }
}

/// A symbol on a small flat tile, as wide as a channel's logo in the rows below it.
struct LiveSymbolTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .regular))
            .foregroundStyle(Color.inkMuted)
            .frame(width: 44, height: 44)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The lists inside the Playlists screen.
struct LiveSuggestionsSection: View {
    private let suggestions = LiveSuggestions.shared

    var body: some View {
        if !suggestions.missing.isEmpty, Studio.on {
            VStack(alignment: .leading, spacing: 4) {
                Text("Free channels").font(.studio(Studio.sectionSize, .semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Text("Lists made by other people. Nothing is added until you say so.")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
            }
            .liveFlatRow(top: 8, bottom: 6)
            ForEach(suggestions.missing) { LiveSuggestionRow(suggestion: $0).liveFlatRow() }
        } else if !suggestions.missing.isEmpty {
            Section {
                ForEach(suggestions.missing) { LiveSuggestionRow(suggestion: $0) }
                    .harborRows()
            } header: {
                SettingsHeader("Free channels")
            } footer: {
                Text("Lists made by other people. Nothing is added until you say so.")
            }
        }
    }
}

/// "Want free channels too?" above the channels, for people who already have a playlist of their own.
struct LiveSuggestionsCard: View {
    let choose: () -> Void
    private let suggestions = LiveSuggestions.shared

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Want free channels too?").font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Text("Pluto TV, Samsung TV Plus, Roku and open lists from around the world. Nothing is added unless you pick it.")
                .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Choose", action: choose).buttonStyle(.studio(.primary, size: .small))
                Button("Not now") { withAnimation(.studioBase) { suggestions.isDismissed = true } }.buttonStyle(.studio(.secondary, size: .small))
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
        .studioGroup()
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Want free channels too?").font(.headline).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Text("Pluto TV, Samsung TV Plus, Roku and open lists from around the world. Nothing is added unless you pick it.")
                    .font(.subheadline).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(action: choose) { Text("Choose").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).foregroundStyle(Color.onAccent)
                Button { withAnimation { suggestions.isDismissed = true } } label: { Text("Not now").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(Color.elevated, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
