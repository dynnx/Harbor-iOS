import SwiftUI

/// The free channel lists, one row each. "Add" asks before anything is added.
struct LiveSuggestionRow: View {
    let suggestion: LiveSuggestion
    @State private var isAsking = false
    private let suggestions = LiveSuggestions.shared

    var body: some View {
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
        .alert("Add \(suggestion.name)?", isPresented: $isAsking) {
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                Task { if await suggestions.add(suggestion) { Haptics.success() } else { Haptics.warn() } }
            }
        } message: {
            Text("\(suggestion.source) You can remove it in Playlists at any time.")
        }
    }
}

/// The lists inside the Playlists screen.
struct LiveSuggestionsSection: View {
    private let suggestions = LiveSuggestions.shared

    var body: some View {
        if !suggestions.missing.isEmpty {
            Section {
                ForEach(suggestions.missing) { LiveSuggestionRow(suggestion: $0) }
                    .listRowBackground(Color.surface)
            } header: { Text("Free channels") } footer: {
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
