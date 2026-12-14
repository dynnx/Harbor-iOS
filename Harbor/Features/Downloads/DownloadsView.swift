import SwiftUI

/// Offline downloads, grouped by show. This is the entry point for watching without a connection.
struct DownloadsView: View {
    private var store: DownloadStore { DownloadStore.shared }
    @State private var alert: String?
    private var hasManga: Bool { !ParentalStore.shared.hidesAnime && (!MangaDownloads.shared.saved.isEmpty || MangaDownloads.shared.waiting > 0) }

    var body: some View {
        Group {
            if store.items.isEmpty, !hasManga {
                EmptyStateView(symbol: "arrow.down.circle", title: "No downloads yet",
                               message: "Tap Download on a movie, an episode or a manga to keep it on this device and watch or read it offline.")
            } else {
                list
            }
        }
        .harborBackground()
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Downloads", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(alert ?? "") }
    }

    private var list: some View {
        List {
            if store.waitingForWiFi {
                Section {
                    StatusLine(kind: .info, text: "Waiting for Wi-Fi. Downloads continue on their own once you're connected.")
                }
                .listRowBackground(Color.clear)
            }
            if let problem = store.planProblem {
                Section { StatusLine(kind: .info, text: problem) }.listRowBackground(Color.clear)
            }
            if hasManga {
                Section {
                    NavigationLink { MangaDownloadsView() } label: {
                        LabeledContent { Text(MangaDownloads.shared.totalBytes.byteString) } label: { Label("Manga chapters", systemImage: "book.pages") }
                    }
                }
                .listRowBackground(Color.surface)
            }
            ForEach(store.groups) { group in
                Section {
                    ForEach(group.items) { item in
                        DownloadRow(item: item, showsName: group.id == "movies") { activate(item) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    withAnimation(.harbor()) { store.delete(item.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .contextMenu { menu(for: item) }
                    }
                } header: {
                    Text(group.title)
                }
                .listRowBackground(Color.surface)
            }
            Section {
                Text("Using \(store.bytesUsed.byteString) · \(store.freeSpace.byteString) free on this device")
                    .font(.footnote).foregroundStyle(Color.inkSubtle)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .listRowBackground(Color.clear)
        }
        .harborList()
    }

    @ViewBuilder private func menu(for item: DownloadItem) -> some View {
        switch item.state {
        case .completed:
            Button { activate(item) } label: { Label("Play", systemImage: "play.fill") }
        case .downloading:
            Button { store.pause(item.id) } label: { Label("Pause", systemImage: "pause.fill") }
        case .paused:
            Button { store.resume(item.id) } label: { Label("Resume", systemImage: "arrow.down.circle") }
        case .failed:
            Button { store.resume(item.id) } label: { Label("Try again", systemImage: "arrow.clockwise") }
        }
        Button(role: .destructive) {
            withAnimation(.harbor()) { store.delete(item.id) }
        } label: {
            Label(item.state == .completed ? "Delete download" : "Cancel download", systemImage: "trash")
        }
    }

    private func activate(_ item: DownloadItem) {
        Haptics.tap()
        switch item.state {
        case .completed:
            do {
                PlayerPresenter.shared.play(try store.playbackRequest(for: item))
            } catch {
                Haptics.warn()
                alert = error.localizedDescription
            }
        case .downloading: store.pause(item.id)
        case .paused, .failed: store.resume(item.id)
        }
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    /// Movies show their own name; episodes sit under a show header and show the episode instead.
    var showsName: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RemoteImage(url: DownloadStore.shared.poster(for: item), maxPoints: 120) {
                    ZStack {
                        Color.elevated
                        Image(systemName: item.media.isEpisode ? "tv" : "film")
                            .font(.system(size: 16, weight: .medium)).foregroundStyle(Color.inkSubtle)
                    }
                }
                .frame(width: 46, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(showsName ? item.media.name : item.displayTitle)
                        .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                    Text(detail)
                        .font(.system(size: 12.5)).foregroundStyle(item.state == .failed ? Color.danger : Color.inkMuted)
                        .lineLimit(2)
                    if item.state == .downloading || item.state == .paused {
                        ProgressBar(fraction: item.fraction, track: Color.elevated)
                            .opacity(item.state == .paused ? 0.5 : 1)
                            .padding(.top, 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(item.state == .failed ? Color.danger : item.state == .completed ? Color.accent : Color.inkMuted)
                    .frame(width: 32, height: 44)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.media.name). \(item.media.isEpisode ? item.displayTitle + ". " : "")\(detail)")
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
    }

    private var symbol: String {
        switch item.state {
        case .completed: "play.circle.fill"
        case .downloading: "pause.circle"
        case .paused: "arrow.down.circle"
        case .failed: "arrow.clockwise.circle"
        }
    }

    private var hint: String {
        switch item.state {
        case .completed: "Plays the download"
        case .downloading: "Pauses the download"
        case .paused: "Resumes the download"
        case .failed: "Tries the download again"
        }
    }

    private var detail: String {
        let size = item.bytesTotal > 0 ? item.bytesTotal.byteString : nil
        switch item.state {
        case .completed:
            return [item.quality, size].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? "Downloaded"
        case .downloading, .paused:
            let lead = item.state == .paused ? "Paused" : "\(Int(item.fraction * 100))%"
            let amount = size.map { "\(item.bytesReceived.byteString) of \($0)" } ?? item.bytesReceived.byteString
            return "\(lead) · \(amount)"
        case .failed:
            return item.error ?? "The download failed. Tap to try again."
        }
    }
}

/// Settings rows for downloads. Drop it into a `Form`.
struct DownloadsSettingsSection: View {
    @Bindable private var store = DownloadStore.shared
    @Bindable private var offline = OfflineMode.shared
    @State private var confirmDeleteAll = false

    var body: some View {
        Section {
            SettingToggle(title: "Offline mode",
                          detail: "Shows only what's saved on this device. It comes on by itself without a connection.",
                          isOn: $offline.isForced)
            NavigationLink {
                DownloadsView()
            } label: {
                LabeledContent {
                    Text(store.items.isEmpty ? "None" : "\(store.items.count)")
                } label: {
                    Label("Downloads", systemImage: "arrow.down.circle")
                }
            }
            SettingToggle(title: "Download on Wi-Fi only",
                          detail: "Downloads wait for Wi-Fi instead of using mobile data. Applies to downloads you start from now on.",
                          isOn: $store.wifiOnly)
            LabeledContent {
                Text(store.bytesUsed.byteString)
            } label: {
                SettingLabel(title: "Storage used", detail: "\(store.freeSpace.byteString) free on this device")
            }
            Button("Delete all movies and episodes", role: .destructive) { confirmDeleteAll = true }
                .disabled(store.items.isEmpty)
                .confirmationDialog("Delete all movies and episodes?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                    Button("Delete all", role: .destructive) {
                        Haptics.tap()
                        withAnimation(.harbor()) { store.deleteAll() }
                    }
                } message: {
                    Text("Every saved movie and episode is removed from this device and running downloads are cancelled. Manga chapters stay.")
                }
        } header: {
            Text("Downloads")
        } footer: {
            Text("Tap Download on a movie, an episode or a manga. Only direct video files can be saved, such as debrid links. Downloads carry on while Harbor is in the background.")
        }
        .listRowBackground(Color.surface)
    }
}
