import SwiftUI

/// Which Twitch channels send a notification when they go live.
struct SportsLiveAlertsView: View {
    @State private var alerts = SportsLiveAlerts.shared
    @State private var text = ""
    @State private var notice: String?
    @State private var live: Set<String> = []

    private var own: [String] { alerts.followed.filter { login in !SportsTwitch.channels.contains { $0.login == login } }.sorted() }

    /// A channel name, or its twitch.tv address, the way Twitch writes it.
    static func login(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "^(https?://)?(www\\.|m\\.)?twitch\\.tv/", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^@", with: "", options: .regularExpression).replacingOccurrences(of: "[/?#].*$", with: "", options: .regularExpression)
        return name.range(of: "^[a-z0-9_]{3,25}$", options: .regularExpression) == nil ? nil : name
    }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add a Twitch channel", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(add)
                    Button("Add", action: add).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(own, id: \.self) { row($0, $0) }
            } footer: { Text(notice ?? "Harbor sends a notification when a channel goes live. iOS decides how often Harbor may check, so it can come some minutes late.") }
            .harborRows()
            Section { ForEach(SportsTwitch.channels) { row($0.login, $0.name) } } header: {
                SettingsHeader("Official channels")
            }.harborRows()
        }
        .scrollContentBackground(.hidden).harborBackground().tint(Color.accent)
        .navigationTitle("Twitch live alerts").navigationBarTitleDisplayMode(.inline)
        .task { live = await SportsTwitch.live(SportsTwitch.channels + own.map { SportsTwitchChannel(login: $0, name: $0, titles: []) }) ?? [] }
    }

    private func row(_ login: String, _ name: String) -> some View {
        Toggle(isOn: Binding(get: { alerts.follows(login) }, set: { _ in flip(login) })) {
            HStack(spacing: 8) {
                Text(name)
                if live.contains(login) { Text("Live").font(.caption.bold()).foregroundStyle(Color.danger) }
            }
        }
    }

    private func flip(_ login: String) {
        let wanted = !alerts.follows(login)
        Task {
            await alerts.toggle(login)
            notice = wanted && !alerts.follows(login) ? "Notifications are off for Harbor. You can allow them in the Settings app." : nil
        }
    }

    private func add() {
        guard let login = Self.login(text) else { notice = "That isn't a Twitch channel name."; return }
        text = ""
        if !alerts.follows(login) { flip(login) }
    }
}
