import SwiftUI

/// Installed Seanime manga extensions: switch, set up, update, remove, and add more from a link.
struct MangaExtensionsView: View {
    @State private var showAdd = false
    @State private var isChecking = false
    @State private var busy: Set<String> = []
    @State private var failure: String?
    private let store = MangaExtensionStore.shared

    var body: some View {
        List {
            if store.isBlocked {
                Section {
                    StatusLine(kind: .info, text: "Extensions are off while parental controls lock adult content, because Harbor can't check what they show.")
                }
            }
            if store.installed.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Add manga sources made for Seanime").font(.headline).foregroundStyle(Color.ink)
                        Text("Paste the link to an extension, or to a repository that lists several. Its titles then show up here like any other source, with downloads, your AniList progress and Continue Reading.")
                            .font(.subheadline).foregroundStyle(Color.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                Section {
                    ForEach(store.installed) { e in
                        NavigationLink { MangaExtensionDetail(id: e.id) } label: { row(e) }
                            .accessibilityActions { if e.update != nil { Button("Update") { update(e) } } }
                            .swipeActions { Button(role: .destructive) { store.remove(e.id) } label: { Label("Remove", systemImage: "trash") } }
                    }
                }
            }
            if !store.isBlocked { MangaRecommendedSection() }
            Section {
                Button { showAdd = true } label: { Label("Add from a link", systemImage: "plus") }
                if !store.installed.isEmpty {
                    Button {
                        isChecking = true
                        Task { await store.checkForUpdates(force: true); isChecking = false }
                    } label: {
                        HStack {
                            Label("Check for updates", systemImage: "arrow.clockwise")
                            if isChecking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isChecking)
                }
            } footer: {
                Text("Extensions are written by other people, not by Harbor or Seanime. Each one runs on its own: it can load web pages, but it can't see your accounts, your files or your home network. Harbor's adult filter can't check their titles.")
            }
            if let failure { Section { StatusLine(kind: .failure, text: failure) } }
        }
        .harborList()
        .navigationTitle("Extensions")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.checkForUpdates() }
        .sheet(isPresented: $showAdd) { MangaExtensionAddSheet().presentationBackground(Color.canvas) }
    }

    private func update(_ e: MangaExtensionStore.Installed) {
        guard busy.insert(e.id).inserted else { return }
        failure = nil
        Task {
            do { try await store.install(e.manifest) } catch { failure = "\(e.manifest.name): \(error.localizedDescription)" }
            busy.remove(e.id)
        }
    }

    private func row(_ e: MangaExtensionStore.Installed) -> some View {
        HStack(spacing: 12) {
            MangaExtensionIcon(url: e.manifest.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.manifest.name).font(.system(size: 16, weight: .medium)).foregroundStyle(e.isEnabled ? Color.ink : Color.inkSubtle)
                Text(e.needsSetup ? "Needs setting up" : !e.isEnabled ? "Off" : ["v" + e.manifest.version, e.manifest.languageName].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(e.needsSetup ? Color.accent : Color.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 8)
            if e.update != nil {
                Button { update(e) } label: { if busy.contains(e.id) { ProgressView() } else { Text("Update") } }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
    }
}

/// The extensions list on its own, from the Manga tab's menu.
struct MangaExtensionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            MangaExtensionsView()
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .tint(Color.accent)
    }
}

struct MangaExtensionIcon: View {
    let url: String?
    var body: some View {
        RemoteImage(url: url.flatMap(URL.init(string:)), contentMode: .fill, maxPoints: 40) {
            Image(systemName: "puzzlepiece.extension").foregroundStyle(Color.inkMuted)
        }
        .frame(width: 36, height: 36)
        .background(Color.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// One extension: who made it, its own settings, and removal.
struct MangaExtensionDetail: View {
    let id: String
    @State private var values: [String: String] = [:]
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    private let store = MangaExtensionStore.shared

    var body: some View {
        if let e = store.installed.first(where: { $0.id == id }) {
            Form {
                Section {
                    HStack(spacing: 12) {
                        MangaExtensionIcon(url: e.manifest.icon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.manifest.name).font(.headline).foregroundStyle(Color.ink)
                            Text("by \(e.manifest.author?.nilIfEmpty ?? "an unknown author") · v\(e.manifest.version)").font(.footnote).foregroundStyle(Color.inkMuted)
                        }
                    }
                    if let d = e.manifest.description?.nilIfEmpty { Text(d).font(.subheadline).foregroundStyle(Color.inkMuted) }
                    if let n = e.manifest.notes?.nilIfEmpty { Text(n).font(.footnote).foregroundStyle(Color.inkMuted) }
                    Toggle("Use this extension", isOn: Binding(get: { e.isEnabled }, set: { store.setEnabled(id, $0) }))
                }
                if let fields = e.manifest.userConfig?.fields, !fields.isEmpty {
                    Section {
                        ForEach(fields) { field($0) }
                    } header: { Text("Settings") } footer: {
                        Text("These are given to the extension, so only enter what its author asks for.")
                    }
                }
                Section {
                    if let site = e.manifest.website.flatMap(URL.init(string:)), site.scheme?.hasPrefix("http") == true { Link("Website", destination: site) }
                    Button("Remove extension", role: .destructive) { dismiss(); store.remove(id) }
                } footer: { Text("Your favourites, reading history and downloaded chapters stay.") }
            }
            .formStyle(.grouped)
            .harborList()
            .navigationTitle(e.manifest.name)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                if !values.isEmpty, values != e.preferences {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Save") { Haptics.success(); focused = false; store.setValues(id, values) }.fontWeight(.semibold)
                    }
                }
            }
            .onAppear { values = e.preferences }
        }
    }

    @ViewBuilder
    private func field(_ f: MangaExtensionManifest.Field) -> some View {
        let value = Binding(get: { values[f.name] ?? f.default }, set: { values[f.name] = $0 })
        switch f.type {
        case "switch":
            Toggle(f.label, isOn: Binding(get: { value.wrappedValue == "true" }, set: { value.wrappedValue = $0 ? "true" : "false" }))
        case "select":
            Picker(f.label, selection: value) {
                ForEach(f.options, id: \.value) { Text($0.label).tag($0.value) }
                if !f.options.contains(where: { $0.value == value.wrappedValue }) { Text("Choose").tag(value.wrappedValue) }
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text(f.label).font(.footnote).foregroundStyle(Color.inkMuted)
                TextField(f.default.isEmpty ? "Not set" : f.default, text: value)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).focused($focused)
            }
        }
    }
}

/// Paste a link, see what is there, install.
struct MangaExtensionAddSheet: View {
    @State private var text = ""
    @State private var found: [MangaExtensionManifest] = []
    @State private var isLooking = false
    @State private var installing: Set<String> = []
    @State private var errors: [String: String] = [:]
    @State private var failure: String?
    @State private var filter = ""
    @State private var settingUp: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    private let store = MangaExtensionStore.shared

    private var shown: [MangaExtensionManifest] {
        filter.isEmpty ? found : found.filter { $0.name.localizedCaseInsensitiveContains(filter) || ($0.languageName ?? "").localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        TextField("https://example.com/manifest.json", text: $text)
                            .font(.callout.monospaced())
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.go).focused($focused).onSubmit(look)
                        PasteButton(payloadType: String.self) { strings in
                            guard let s = strings.first else { return }
                            Task { @MainActor in text = s.trimmingCharacters(in: .whitespacesAndNewlines); look() }
                        }
                        .labelStyle(.iconOnly).buttonBorderShape(.capsule).accessibilityLabel("Paste")
                    }
                    Button(action: look) {
                        HStack { Text("Continue"); if isLooking { Spacer(); ProgressView() } }
                    }
                    .disabled(isLooking || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("The link to a Seanime manga extension's manifest, or to a list of extensions. Nothing is installed until you choose it.")
                }
                if let failure { Section { StatusLine(kind: .failure, text: failure) } }
                if !found.isEmpty {
                    Section {
                        if found.count > 8 { TextField("Filter by name or language", text: $filter).autocorrectionDisabled() }
                        ForEach(shown) { row($0) }
                    } header: {
                        Text(found.count == 1 ? "Manga extension" : "\(found.count) manga extensions")
                    } footer: {
                        Text("Written by the people named here. Install only what you trust.")
                    }
                }
            }
            .harborList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add extension")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            .onAppear { focused = found.isEmpty }
            .navigationDestination(item: $settingUp) { MangaExtensionDetail(id: $0) }
        }
        .tint(Color.accent)
    }

    private func row(_ m: MangaExtensionManifest) -> some View {
        HStack(alignment: .top, spacing: 12) {
            MangaExtensionIcon(url: m.icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(m.name).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink)
                Text([m.author.map { "by " + $0 }, m.languageName, m.version.nilIfEmpty.map { "v" + $0 }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(Color.inkSubtle)
                if let d = m.description?.nilIfEmpty { Text(d).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(3) }
                if let e = errors[m.id] { StatusLine(kind: .failure, text: e).lineLimit(5) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if installing.contains(m.id) {
                ProgressView()
            } else if store.installed.first(where: { $0.id == m.id })?.needsSetup == true {
                Button("Set up") { settingUp = m.id }.buttonStyle(.bordered).controlSize(.small)
            } else if store.isInstalled(m.id) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.success).accessibilityLabel("Installed")
            } else {
                Button("Install") { install(m) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private func look() {
        guard !isLooking, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        focused = false
        isLooking = true
        failure = nil
        found = []
        filter = ""
        Task {
            do { found = try await store.lookUp(text) } catch { failure = error.localizedDescription }
            isLooking = false
        }
    }

    private func install(_ m: MangaExtensionManifest) {
        installing.insert(m.id)
        errors[m.id] = nil
        Task {
            do { try await store.install(m); Haptics.success() } catch { errors[m.id] = error.localizedDescription }
            installing.remove(m.id)
        }
    }
}
