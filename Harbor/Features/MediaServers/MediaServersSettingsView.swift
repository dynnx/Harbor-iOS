import SwiftUI

// Home media servers: the iOS counterpart of desktop Harbor's Library → Media servers.

/// Add and remove Jellyfin, Emby and Plex servers.
struct MediaServersSettingsView: View {
    private var store: MediaServerStore { MediaServerStore.shared }

    @State private var provider: MediaServerProvider = .jellyfin
    @State private var address = ""
    @State private var username = ""
    @State private var secret = ""
    @State private var working = false
    @State private var failure: String?
    @State private var removing: MediaServerConnection?
    @Environment(\.openURL) private var openURL

    private var canConnect: Bool {
        let hasAddress = !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasSecret = !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasUser = provider == .plex || !username.trimmingCharacters(in: .whitespaces).isEmpty
        // Jellyfin and Emby accounts can have an empty password.
        return hasAddress && hasUser && (provider != .plex || hasSecret)
    }

    var body: some View {
        List {
            if !store.connections.isEmpty {
                Section {
                    ForEach(store.connections) { connection in
                        row(connection)
                    }
                } header: {
                    SettingsHeader("Your servers")
                }
                .harborRows()
            }

            Section {
                HarborSegments("Server type", selection: $provider, options: MediaServerProvider.allCases.map { ($0, $0.name) })
                    .listRowSeparator(.hidden)

                TextField(provider == .plex ? "http://192.168.1.20:32400" : "http://192.168.1.20:8096", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
                    .accessibilityLabel("Server address")

                if provider == .plex {
                    SecureField("X-Plex-Token", text: $secret)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(connect)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Plex token")
                } else {
                    TextField("Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 44)
                    SecureField("Password", text: $secret)
                        .textContentType(.password)
                        .submitLabel(.done)
                        .onSubmit(connect)
                        .frame(minHeight: 44)
                }

                if let failure { StatusLine(kind: .failure, text: failure) }

                HStack {
                    Button("Connect", action: connect)
                        .fontWeight(.semibold)
                        .disabled(!canConnect || working)
                    Spacer()
                    if working { ProgressView() }
                }
                .frame(minHeight: 44)

                if provider == .plex {
                    Button {
                        if let url = URL(string: "https://support.plex.tv/articles/204059436-finding-an-authentication-token-x-plex-token/") {
                            openURL(url)
                        }
                    } label: {
                        Label("How to find your Plex token", systemImage: "arrow.up.right.square")
                    }
                    .font(.callout)
                }
            } header: {
                SettingsHeader("Add a server")
            } footer: {
                Text(provider == .plex
                     ? "Enter your Plex Media Server's address and an X-Plex-Token from your Plex account."
                     : "Enter your \(provider.name) server's address and the account you sign in with. If you leave out the port, \(String(provider.defaultPort)) is tried too.")
            }
            .harborRows()
            .onChange(of: provider) { _, _ in failure = nil; secret = "" }

            Section {
                StatusLine(kind: .info, text: "Your password is used once to sign in and isn't stored. The access token is kept in this device's Keychain and is only ever sent to the server it belongs to. Harbor plays the original file and reports your progress back to the server.")
            }
            .listRowBackground(Color.clear)
        }
        .harborList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Media servers")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove \(removing?.name ?? "server")?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { connection in
            Button("Remove", role: .destructive) {
                Haptics.tap()
                withAnimation(.harbor()) { store.remove(connection.id) }
            }
        } message: { _ in
            Text("The sign-in is removed from this device. Nothing on the server is changed.")
        }
    }

    private func row(_ connection: MediaServerConnection) -> some View {
        HStack(spacing: 12) {
            if Studio.on {
                SettingsStudioSymbol(symbol: "server.rack")
            } else {
                Image(systemName: "server.rack")
                    .font(.title3).foregroundStyle(Color.accent).frame(width: 34)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.name).font(Studio.on ? .studio(16, .medium) : nil).foregroundStyle(Color.ink).lineLimit(1)
                Text("\(connection.provider.name) · \(connection.userName)")
                    .font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
                Text(connection.origin).font(.caption).foregroundStyle(Color.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(role: .destructive) { removing = connection } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Remove \(connection.name)")
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { removing = connection } label: { Label("Remove", systemImage: "trash") }
        }
    }

    private func connect() {
        guard canConnect, !working else { return }
        working = true
        failure = nil
        let (provider, address, username, entered) = (provider, address, username, secret)
        Task {
            defer { working = false }
            do {
                try await store.add(provider: provider, address: address, username: username, secret: entered)
                self.address = ""; self.username = ""; secret = ""
                Haptics.success()
            } catch is CancellationError {
            } catch {
                Haptics.warn()
                withAnimation(.harbor()) { failure = error.localizedDescription }
            }
        }
    }
}

/// The same rows in Studio, where the Settings page groups them with the other services.
struct MediaServersSettingsLinks: View {
    private var count: Int { MediaServerStore.shared.connections.count }

    var body: some View {
        NavigationLink { MediaServersSettingsView() } label: {
            SettingsLinkLabel(title: "Media servers", detail: "Your own library from Jellyfin, Emby or Plex", symbol: "server.rack",
                              value: count == 0 ? "None" : "\(count)")
        }
        if count > 0 {
            NavigationLink { MediaServerBrowseView() } label: {
                SettingsLinkLabel(title: "Browse your servers", detail: "Films and shows on them", symbol: "square.grid.2x2")
            }
        }
    }
}

/// The row in Settings that opens the media servers screen. Drop it into a `Form`.
struct MediaServersSettingsSection: View {
    private var store: MediaServerStore { MediaServerStore.shared }

    var body: some View {
        Section {
            NavigationLink {
                MediaServersSettingsView()
            } label: {
                LabeledContent {
                    Text(store.connections.isEmpty ? "None" : "\(store.connections.count)")
                } label: {
                    SettingsTileLabel("Media servers", symbol: "server.rack")
                }
            }
            if !store.connections.isEmpty {
                NavigationLink {
                    MediaServerBrowseView()
                } label: {
                    SettingsTileLabel("Browse your servers", symbol: "square.grid.2x2.fill")
                }
            }
        } header: {
            SettingsHeader("Media servers")
        } footer: {
            Text("Play your own library from Jellyfin, Emby or Plex.")
        }
        .harborRows()
    }
}
