import SwiftUI
import UniformTypeIdentifiers

enum LiveTVEditorTarget: Identifiable {
    case add(LivePlaylistKind)
    case edit(LivePlaylist)

    var id: String {
        switch self {
        case .add(let kind): "add-\(kind.rawValue)"
        case .edit(let playlist): playlist.id
        }
    }
}

// MARK: - Add / edit sheet

/// Add or edit a playlist. Saving loads the playlist for real, so a wrong address or password is caught here.
struct LiveTVPlaylistEditor: View {
    let target: LiveTVEditorTarget

    @State private var store = LiveTVStore.shared
    @State private var draft = LivePlaylistDraft()
    @State private var pasted = ""
    @State private var isSaving = false
    @State private var error: LiveTVError?
    @State private var showImporter = false
    @State private var showDelete = false
    @State private var saveTask: Task<Void, Never>?
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable { case url, server, username, password, name, guide, paste, agent, referrer }

    private var existing: LivePlaylist? {
        if case .edit(let playlist) = target { return playlist }
        return nil
    }

    init(target: LiveTVEditorTarget) {
        self.target = target
        var initial = LivePlaylistDraft()
        switch target {
        case .add(let kind):
            initial.kind = kind
        case .edit(let playlist):
            initial.kind = playlist.kind
            initial.name = playlist.name
            initial.server = playlist.server ?? ""
            initial.username = playlist.username ?? ""
            initial.epgURL = playlist.epgURL ?? ""
            initial.fileName = playlist.fileName
            initial.userAgent = playlist.userAgent ?? ""
            initial.referrer = playlist.referrer ?? ""
            initial.format = playlist.format
            initial.guideOffset = playlist.guideOffset ?? 0
            initial.isOn = playlist.isOn
        }
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil {
                    Section {
                        HarborSegments("Source", selection: $draft.kind, options: [LivePlaylistKind.m3uURL, .xtream, .m3uFile, .guide].map {
                            ($0, $0 == .guide ? "Guide" : $0 == .xtream ? "Xtream" : $0.title)
                        })
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }

                switch draft.kind {
                case .m3uURL: linkSection
                case .xtream: xtreamSection
                case .m3uFile: fileSection
                case .guide: EmptyView()
                }

                Section {
                    TextField("Name", text: $draft.name, prompt: Text(namePlaceholder))
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
                    TextField("Guide address", text: $draft.epgURL, prompt: Text("Guide address (XMLTV)"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .guide)
                        .submitLabel(.done)
                } header: {
                    if Studio.on {
                        SettingsHeader(draft.kind == .guide ? "Guide" : "Optional")
                    } else {
                        Text(draft.kind == .guide ? "Guide" : "Optional")
                    }
                } footer: {
                    Text(guideFooter)
                }
                .harborRows()

                moreSection

                if let error {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(error.errorDescription ?? "Something went wrong.", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.danger)
                            if let suggestion = error.recoverySuggestion {
                                Text(suggestion).font(.footnote).foregroundStyle(Color.inkMuted)
                            }
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                    .listRowBackground(Color.danger.opacity(0.12))
                }

                if existing != nil {
                    Section {
                        Button("Remove playlist", role: .destructive) { showDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                    .harborRows()
                }
            }
            .scrollContentBackground(.hidden)
            .harborBackground()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing == nil ? "Add playlist" : "Edit playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        saveTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView().accessibilityLabel("Checking playlist")
                    } else {
                        Button(existing == nil ? "Add" : "Save", action: save)
                            .fontWeight(.semibold)
                            .disabled(!canSave)
                    }
                }
            }
            .onChange(of: draft.kind) { _, _ in error = nil }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.playlistTypes) { result in
                importFile(result)
            }
            .confirmationDialog("Remove \u{201C}\(existing?.name ?? "")\u{201D}?", isPresented: $showDelete, titleVisibility: .visible) {
                Button("Remove playlist", role: .destructive) {
                    if let existing { store.removePlaylist(existing.id) }
                    dismiss()
                }
            } message: {
                Text("Its channels, favorites and guide data are deleted from this device.")
            }
        }
        .interactiveDismissDisabled(isSaving)
        .presentationDragIndicator(.visible)
        .tint(Color.accent)
    }

    // MARK: Sections

    private var moreSection: some View {
        Section {
            if existing != nil { Toggle("Use this source", isOn: $draft.isOn) }
            Picker("Guide time", selection: $draft.guideOffset) {
                ForEach(Array(stride(from: -12.0, through: 12.0, by: 0.5)), id: \.self) { hours in
                    Text(hours == 0 ? "As sent" : "\(hours > 0 ? "+" : "\u{2212}")\(abs(hours).formatted()) h").tag(hours)
                }
            }
            if draft.kind != .guide {
                Picker("Stream format", selection: $draft.format) {
                    Text("Automatic").tag(LiveStreamFormat?.none)
                    ForEach(LiveStreamFormat.allCases) { Text($0.title).tag(LiveStreamFormat?.some($0)) }
                }
            }
            TextField("User-Agent", text: $draft.userAgent, prompt: Text("User-Agent"))
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: .agent)
            TextField("Referer", text: $draft.referrer, prompt: Text("Referer"))
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: .referrer)
        } header: {
            SettingsHeader("More")
        } footer: {
            Text("Move the guide if programmes show at the wrong hour. The other fields are only needed when your provider asks for them.")
        }
        .harborRows()
        .tint(Color.accent)
    }

    private var linkSection: some View {
        Section {
            TextField("Playlist address", text: $draft.url, prompt: Text("https://example.com/playlist.m3u"), axis: .vertical)
                .lineLimit(1...4)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .url)
        } header: {
            SettingsHeader("M3U link")
        } footer: {
            if let hint = linkHint {
                Text(hint).foregroundStyle(Color.danger)
            } else if let existing {
                Text("Leave blank to keep the current link (\(existing.host ?? "saved")). The link is stored in the Keychain because it usually contains your sign-in details.")
            } else {
                Text("Paste the link your provider gave you. It usually ends in .m3u, .m3u8 or get.php.")
            }
        }
        .harborRows()
    }

    private var xtreamSection: some View {
        Section {
            TextField("Server", text: $draft.server, prompt: Text("http://example.com:8080"))
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .server)
                .submitLabel(.next)
                .onSubmit { focus = .username }
            TextField("Username", text: $draft.username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .username)
                .submitLabel(.next)
                .onSubmit { focus = .password }
            SecureField(existing == nil ? "Password" : "Password (unchanged)", text: $draft.password)
                .textContentType(.password)
                .focused($focus, equals: .password)
                .submitLabel(.done)
        } header: {
            SettingsHeader("Xtream Codes")
        } footer: {
            if let hint = serverHint {
                Text(hint).foregroundStyle(Color.danger)
            } else {
                Text("Use the details from your provider. The password is kept in the Keychain on this device.")
            }
        }
        .harborRows()
    }

    @ViewBuilder
    private var fileSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                HStack {
                    Label(draft.fileData != nil && pasted.isEmpty ? (draft.fileName ?? "Imported file") : "Choose a file",
                          systemImage: draft.fileData != nil && pasted.isEmpty ? "doc.text.fill" : "folder")
                        .foregroundStyle(Color.ink)
                    Spacer()
                    if let data = draft.fileData, pasted.isEmpty {
                        Text(Int64(data.count).formatted(.byteCount(style: .file)))
                            .font(.footnote)
                            .foregroundStyle(Color.inkSubtle)
                    }
                }
            }
        } header: {
            SettingsHeader("File")
        } footer: {
            if let existing, draft.fileData == nil {
                Text("Currently using \(existing.fileName ?? "pasted text"). Choose a file to replace it.")
            } else {
                Text("Pick an .m3u or .m3u8 file from Files.")
            }
        }
        .harborRows()

        Section {
            TextEditor(text: $pasted)
                .font(.footnote.monospaced())
                .frame(minHeight: 120)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .paste)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    if pasted.isEmpty {
                        Text("#EXTM3U\n#EXTINF:-1,Channel name\nhttp://\u{2026}")
                            .font(.footnote.monospaced())
                            .foregroundStyle(Color.inkSubtle.opacity(0.7))
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Playlist text")
        } header: {
            SettingsHeader("Or paste playlist text")
        }
        .harborRows()
    }

    // MARK: Validation

    private var namePlaceholder: String {
        switch draft.kind {
        case .m3uURL: "Name (uses the host if empty)"
        case .xtream: "Name (uses the server if empty)"
        case .m3uFile: "Name (uses the file name if empty)"
        case .guide: "Name (uses the host if empty)"
        }
    }

    private var guideFooter: String {
        switch draft.kind {
        case .guide: "An XMLTV address. It fills in channels your other playlists have no guide for."
        case .xtream: "Leave the guide address empty to use the one your provider serves."
        default: "Leave the guide address empty to use the one named in the playlist, if any."
        }
    }

    private var trimmedURL: String { draft.url.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var linkHint: String? {
        guard !trimmedURL.isEmpty, focus != .url else { return nil }
        return Self.isWebURL(trimmedURL) ? nil : "The address should start with http:// or https://."
    }

    private var serverHint: String? {
        let server = draft.server.trimmingCharacters(in: .whitespaces)
        guard !server.isEmpty, focus != .server else { return nil }
        return XtreamClient.credentials(server: server, username: "u", password: "p") == nil
            ? "Enter the server like http://example.com:8080." : nil
    }

    private var canSave: Bool {
        let guide = draft.epgURL.trimmingCharacters(in: .whitespaces)
        if !guide.isEmpty, !Self.isWebURL(guide) { return false }
        switch draft.kind {
        case .guide:
            return !guide.isEmpty
        case .m3uURL:
            return trimmedURL.isEmpty ? existing != nil : Self.isWebURL(trimmedURL)
        case .xtream:
            let password = draft.password.isEmpty ? (existing != nil ? "kept" : "") : draft.password
            return XtreamClient.credentials(server: draft.server, username: draft.username, password: password) != nil
        case .m3uFile:
            return existing != nil || draft.fileData != nil || !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func isWebURL(_ s: String) -> Bool {
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), let host = url.host else { return false }
        return (scheme == "http" || scheme == "https") && !host.isEmpty
    }

    // MARK: Actions

    private static let playlistTypes: [UTType] = {
        var types = ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) }
        types.append(contentsOf: [.m3uPlaylist, .plainText, .text, .data])
        return types
    }()

    private func importFile(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            error = .fileUnreadable
        case .success(let url):
            let name = url.lastPathComponent
            Task {
                let data = await Task.detached(priority: .userInitiated) { () -> Data? in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                }.value
                guard let data, !data.isEmpty else {
                    error = .fileUnreadable
                    return
                }
                draft.fileData = data
                draft.fileName = name
                pasted = ""
                error = nil
            }
        }
    }

    private func save() {
        focus = nil
        error = nil
        var submission = draft
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.kind == .m3uFile, !text.isEmpty {
            submission.fileData = Data(text.utf8)
            submission.fileName = nil
        }
        isSaving = true
        saveTask = Task {
            defer { isSaving = false }
            do {
                if let existing {
                    try await store.updatePlaylist(existing.id, with: submission)
                } else {
                    try await store.addPlaylist(submission)
                }
                Haptics.success()
                dismiss()
            } catch {
                if Task.isCancelled { return }
                Haptics.warn()
                withAnimation(.harbor()) { self.error = LiveTVError.wrap(error) }
            }
        }
    }
}

// MARK: - Playlist manager

/// Lists playlists with their status. Used from the Live TV toolbar and from Settings.
struct LiveTVPlaylistsView: View {
    var showsDone = false
    /// A pane of the Studio page, which has its own title.
    var isEmbedded = false
    var isCollapsed: Binding<Bool> = .constant(false)

    @State private var store = LiveTVStore.shared
    @State private var editor: LiveTVEditorTarget?
    @State private var pendingDelete: LivePlaylist?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if isEmbedded {
                list
            } else {
                list
                    .navigationTitle(Studio.on ? "Sources" : "Playlists")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if showsDone {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                        }
                    }
            }
        }
        .sheet(item: $editor) { LiveTVPlaylistEditor(target: $0) }
        .confirmationDialog("Remove \u{201C}\(pendingDelete?.name ?? "")\u{201D}?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { playlist in
            Button("Remove playlist", role: .destructive) { store.removePlaylist(playlist.id) }
        } message: { _ in
            Text("Its channels, favorites and guide data are deleted from this device.")
        }
        .tint(Color.accent)
    }

    @ViewBuilder
    private var list: some View {
        if Studio.on { studio } else { classic }
    }

    // MARK: Studio

    private var studio: some View {
        List {
            StudioSectionTitle(title: "Your playlists") {
                Button { editor = .add(.m3uURL) } label: { Label("Add playlist", systemImage: "plus") }
                    .buttonStyle(.studio(.primary, size: .small))
            }
            .padding(.horizontal, -Spacing.page)
            .liveFlatRow(top: 14, bottom: 6)

            if store.playlists.isEmpty {
                Text("Add an M3U link, an Xtream Codes account or a playlist file, or pick free channels below.")
                    .font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted)
                    .liveFlatRow(bottom: 20)
            } else {
                ForEach(store.playlists) { playlist in
                    studioRow(playlist).liveFlatRow(trailing: 6)
                }
                Text("Channels refresh every 12 hours and the guide every 6. Swipe right on a playlist to refresh it now or switch it off.")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                    .liveFlatRow(top: 10, bottom: 24)
            }
            LiveSuggestionsSection()
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .liveHeaderCollapse(isCollapsed)
        .harborBackground()
    }

    private func studioRow(_ playlist: LivePlaylist) -> some View {
        HStack(spacing: 0) {
            Button { editor = .edit(playlist) } label: {
                HStack(spacing: 14) {
                    LiveSymbolTile(symbol: playlist.kind.symbol)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(playlist.name).font(.studio(Studio.bodySize, .medium)).foregroundStyle(playlist.isOn ? Color.ink : Color.inkMuted).lineLimit(1)
                        if let error = store.playlistErrors[playlist.id] {
                            Text(error.errorDescription ?? "Couldn't update.").foregroundStyle(Color.danger).lineLimit(2)
                        } else {
                            Text(channelLine(playlist)).foregroundStyle(Color.inkMuted).lineLimit(2)
                        }
                        Text(guideLine(playlist)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                    }
                    .font(.studio(Studio.metaSize))
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if store.loadingPlaylists.contains(playlist.id) || store.guideLoading.contains(playlist.id) {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioDimStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Edits this playlist")
            Menu { studioMenu(playlist) } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.inkMuted)
                    .frame(width: 44, height: 56).contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(playlist.name)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", systemImage: "trash", role: .destructive) { pendingDelete = playlist }
        }
        .swipeActions(edge: .leading) {
            Button(playlist.isOn ? "Off" : "On", systemImage: "power") { store.setPlaylist(playlist.id, on: !playlist.isOn) }.tint(Color.raised)
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await store.refresh(playlist.id, forceGuide: true) } }.tint(Color.elevated)
        }
        .contextMenu { studioMenu(playlist) }
    }

    @ViewBuilder
    private func studioMenu(_ playlist: LivePlaylist) -> some View {
        Button("Edit", systemImage: "pencil") { editor = .edit(playlist) }
        Button("Refresh now", systemImage: "arrow.clockwise") { Task { await store.refresh(playlist.id, forceGuide: true) } }
        Button(playlist.isOn ? "Switch off" : "Switch on", systemImage: playlist.isOn ? "pause.circle" : "play.circle") {
            store.setPlaylist(playlist.id, on: !playlist.isOn)
        }
        Button("Remove", systemImage: "trash", role: .destructive) { pendingDelete = playlist }
    }

    // MARK: Classic

    private var classic: some View {
        List {
            if store.playlists.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No playlists").font(.headline).foregroundStyle(Color.ink)
                        Text("Add an M3U link, an Xtream Codes account or a playlist file, or pick free channels below.")
                            .font(.subheadline)
                            .foregroundStyle(Color.inkMuted)
                    }
                    .padding(.vertical, 6)
                }
                .harborRows()
            } else {
                Section {
                    ForEach(store.playlists) { playlist in
                        Button {
                            editor = .edit(playlist)
                        } label: {
                            row(playlist)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Remove", systemImage: "trash", role: .destructive) { pendingDelete = playlist }
                        }
                        .contextMenu {
                            Button(playlist.isOn ? "Switch off" : "Switch on", systemImage: playlist.isOn ? "pause.circle" : "play.circle") {
                                store.setPlaylist(playlist.id, on: !playlist.isOn)
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button(playlist.isOn ? "Off" : "On", systemImage: "power") {
                                store.setPlaylist(playlist.id, on: !playlist.isOn)
                            }
                            .tint(Color.inkSubtle)
                            Button("Refresh", systemImage: "arrow.clockwise") {
                                Task { await store.refresh(playlist.id, forceGuide: true) }
                            }
                            .tint(Color.accent)
                        }
                        .harborRows()
                    }
                } footer: {
                    Text("Channels refresh every 12 hours and the guide every 6. Swipe right on a playlist to refresh it now or switch it off.")
                }
            }
            Section {
                Button {
                    editor = .add(.m3uURL)
                } label: {
                    Label("Add playlist", systemImage: "plus")
                }
                .harborRows()
            }
            LiveSuggestionsSection()
        }
        .scrollContentBackground(.hidden)
        .harborBackground()
    }

    private func row(_ playlist: LivePlaylist) -> some View {
        HStack(spacing: 12) {
            Image(systemName: playlist.kind.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.inkMuted)
                .frame(width: 36, height: 36)
                .background(Color.elevated, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).font(.body.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1)
                if let error = store.playlistErrors[playlist.id] {
                    Text(error.errorDescription ?? "Couldn't update.")
                        .font(.footnote)
                        .foregroundStyle(Color.danger)
                        .lineLimit(2)
                } else {
                    Text(channelLine(playlist)).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
                Text(guideLine(playlist)).font(.footnote).foregroundStyle(Color.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 4)
            if store.loadingPlaylists.contains(playlist.id) || store.guideLoading.contains(playlist.id) {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSubtle)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Edits this playlist")
    }

    private func channelLine(_ playlist: LivePlaylist) -> String {
        if !playlist.isOn { return "Switched off" }
        guard playlist.hasChannels else { return playlist.kind.title }
        var parts = [playlist.kind.title, "\(playlist.channelCount.formatted()) \(playlist.channelCount == 1 ? "channel" : "channels")"]
        if let titles = playlist.titleCount { parts.append("\(titles.formatted()) on demand") }
        if let expires = playlist.account?.expires { parts.append("until \(expires.formatted(date: .abbreviated, time: .omitted))") }
        if let fetched = playlist.fetchedAt { parts.append("updated \(fetched.liveTVRelative)") }
        return parts.joined(separator: " \u{00B7} ")
    }

    private func guideLine(_ playlist: LivePlaylist) -> String {
        if store.guideLoading.contains(playlist.id) { return "Updating the guide\u{2026}" }
        if let error = store.guideErrors[playlist.id] { return "Guide: \(error.errorDescription ?? "unavailable")" }
        if let fetched = playlist.epgFetchedAt, playlist.epgProgrammeCount > 0 {
            return "Guide updated \(fetched.liveTVRelative)"
        }
        return playlist.kind == .xtream ? "Guide loads per channel" : "No guide"
    }
}

// MARK: - Settings

/// Rows for the app's Settings screen. Embed inside a `Form` or `List` that sits in a `NavigationStack`.
struct LiveTVSettingsSection: View {
    @State private var store = LiveTVStore.shared
    @State private var showClear = false
    @State private var isClearing = false
    @State private var cacheSize: Int64 = 0

    var body: some View {
        Section {
            NavigationLink {
                LiveTVPlaylistsView()
            } label: {
                LabeledContent {
                    Text(store.playlists.isEmpty ? "None" : "\(store.playlists.count)")
                } label: {
                    Label("Playlists", systemImage: "list.bullet.rectangle")
                }
            }
            .task(id: store.guideRevision) { cacheSize = store.cacheSize() }

            Button {
                Task { await store.refreshAllGuides() }
            } label: {
                LabeledContent {
                    if store.isGuideLoading { ProgressView().controlSize(.small) } else { Text(guideStatus) }
                } label: {
                    Label("Refresh guide", systemImage: "arrow.clockwise")
                }
            }
            .disabled(store.playlists.isEmpty || store.isGuideLoading)

            Button(role: .destructive) {
                showClear = true
            } label: {
                LabeledContent {
                    if isClearing { ProgressView().controlSize(.small) } else {
                        Text(cacheSize > 0 ? cacheSize.formatted(.byteCount(style: .file)) : "Empty")
                    }
                } label: {
                    Label("Clear Live TV cache", systemImage: "trash")
                }
            }
            .disabled(store.playlists.isEmpty || isClearing)
            .confirmationDialog("Clear the Live TV cache?", isPresented: $showClear, titleVisibility: .visible) {
                Button("Clear cache", role: .destructive) {
                    isClearing = true
                    Task {
                        await store.clearCache()
                        isClearing = false
                        cacheSize = store.cacheSize()
                    }
                }
            } message: {
                Text("Saved channel lists, guide data and logos are deleted and downloaded again. Playlists and favorites are kept.")
            }
        } header: {
            SettingsHeader("Live TV")
        } footer: {
            Text("Channels refresh every 12 hours and the guide every 6 hours while Harbor is open.")
        }
    }

    private var guideStatus: String {
        let dates = store.playlists.compactMap(\.epgFetchedAt)
        guard let oldest = dates.min() else { return store.playlists.isEmpty ? "" : "Not loaded" }
        return oldest.liveTVRelative.prefix(1).uppercased() + oldest.liveTVRelative.dropFirst()
    }
}
