import SwiftUI

private extension View {
    /// Studio's flat card behind these rows; the classic look keeps the system's.
    func siteRows() -> some View {
        listRowBackground(Studio.on ? Color.surface : nil).listRowSeparatorTint(Studio.on ? Color.edgeSoft : nil)
    }
}

/// What a video site is and may do, before it is added or updated.
struct VideoSiteOfferView: View {
    let offer: ForeignSite.Offer
    /// Called when it was added.
    var done: () -> Void
    @State private var failure: String?
    @State private var isAdding = false

    var body: some View {
        let site = offer.site
        Form {
            Group {
            Section {
                HStack(spacing: 12) {
                    MangaExtensionIcon(url: site.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(site.name).font(.headline).foregroundStyle(Color.ink)
                        Text("by \(site.author ?? "an unknown author") · v\(site.version)").font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                }
                if let about = site.about { Text(about).font(.subheadline).foregroundStyle(Color.inkMuted) }
                Text(site.address).font(.footnote.monospaced()).foregroundStyle(Color.inkMuted).textSelection(.enabled)
            } footer: {
                Text("This is a small program made by other people, and Harbor hasn't checked it. Only add it if you trust where the link came from.")
            }
            Section {
                if site.usesSignIn { StatusLine(kind: .info, text: "Harbor can't sign in to this site, so anything that needs an account won't work.") }
                if site.usesCaptcha { StatusLine(kind: .info, text: "This site may ask to check that you are a person. Harbor can't do that check, so some pages may not load.") }
                if !site.usesSignIn, !site.usesCaptcha { StatusLine(kind: .info, text: "Harbor never signs in to video sites.") }
                if !site.isSigned { StatusLine(kind: .info, text: "It isn't signed, so Harbor can't tell whether someone changed it.") }
                if offer.runsFetchedCode { StatusLine(kind: .failure, text: "It can download more code from its addresses and run that too.") }
            } header: {
                SettingsHeader("Good to know")
            }
            if !offer.newAddresses.isEmpty {
                Section { ForEach(offer.newAddresses, id: \.self) { Text($0).font(.footnote).foregroundStyle(Color.ink) } } header: {
                    SettingsHeader("New addresses it may now contact")
                }
            } else if offer.installedVersion == nil {
                Section {
                    if site.reaches.isEmpty { Text("None").font(.footnote).foregroundStyle(Color.inkMuted) }
                    ForEach(Array(Set(site.reaches)).sorted(), id: \.self) { Text($0).font(.footnote).foregroundStyle(Color.ink) }
                } header: {
                    SettingsHeader("Addresses it may contact")
                }
            }
            Section {
                if offer.installedVersion != nil, !offer.isNewer {
                    Text("You already have this version.").foregroundStyle(Color.inkMuted)
                } else {
                    Button(offer.installedVersion == nil ? "Add \(site.name)" : "Update to v\(site.version)") {
                        isAdding = true
                        failure = nil
                        Task {
                            do { try await VideoSites.shared.add(offer); Haptics.success(); done() } catch { failure = error.localizedDescription }
                            isAdding = false
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(isAdding)
                    if isAdding { ProgressView("Trying it out…") }
                }
                if let failure { StatusLine(kind: .failure, text: failure) }
            } footer: {
                if offer.installedVersion == nil { Text("You will find it under Video sites in Discover.") }
            }
            }
            .siteRows()
        }
        .formStyle(.grouped)
        .harborList()
        .navigationTitle(offer.installedVersion == nil ? "Add video site" : "Update")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One added video site: its settings, an update, and removal.
struct VideoSiteSettingsView: View {
    let id: String
    @State private var values: [String: String] = [:]
    @State private var fields: [ForeignSite.Field] = []
    @State private var isUpdating = false
    @State private var failure: String?
    @State private var offer: ForeignSite.Offer?
    @State private var isRead = false
    @Environment(\.dismiss) private var dismiss
    private let store = VideoSites.shared

    var body: some View {
        if let site = store.site(id) {
            Form {
                Group {
                Section {
                    HStack(spacing: 12) {
                        MangaExtensionIcon(url: site.icon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(site.name).font(.headline).foregroundStyle(Color.ink)
                            Text("by \(site.author ?? "an unknown author") · v\(site.version)").font(.footnote).foregroundStyle(Color.inkMuted)
                        }
                    }
                    if let about = site.about { Text(about).font(.subheadline).foregroundStyle(Color.inkMuted) }
                    Toggle("Use this site", isOn: Binding(get: { site.isOn }, set: { store.setOn(id, $0) }))
                } footer: {
                    Text("Harbor can't sign in to video sites or do their checks that you are a person.")
                }
                if site.update != nil || failure != nil {
                    Section {
                        if let version = site.update {
                            Button { update(site) } label: { HStack { Text("Update to v\(version)"); if isUpdating { Spacer(); ProgressView() } } }.disabled(isUpdating)
                        }
                        if let failure { StatusLine(kind: .failure, text: failure) }
                    }
                }
                let shown = fields.filter(isShown)
                if !shown.isEmpty { Section { ForEach(shown) { field($0) } } header: {
                    SettingsHeader("Settings")
                } }
                Section {
                    Button("Remove site", role: .destructive) { dismiss(); store.remove(id) }
                } footer: { Text("Added from \(site.address)") }
                }
                .siteRows()
            }
            .formStyle(.grouped)
            .harborList()
            .navigationTitle(site.name)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                if isRead, values != site.settings {
                    ToolbarItem(placement: .topBarTrailing) { Button("Save") { Haptics.success(); store.setSettings(id, values) }.fontWeight(.semibold) }
                }
            }
            .onAppear {
                guard !isRead else { return }
                (values, fields, isRead) = (site.settings, store.fields(site), true)
            }
            .sheet(isPresented: Binding(get: { offer != nil }, set: { if !$0 { offer = nil } })) {
                NavigationStack {
                    if let offer {
                        VideoSiteOfferView(offer: offer) { self.offer = nil; if let s = store.site(id) { fields = store.fields(s) } }
                            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { self.offer = nil } } }
                    }
                }
                .tint(Color.accent)
                .presentationBackground(Color.canvas)
            }
        }
    }

    private func isShown(_ f: ForeignSite.Field) -> Bool {
        guard let needs = f.needs, let other = fields.first(where: { $0.key == needs }) else { return true }
        return (values[needs] ?? other.fallback) == "true"
    }
    private func update(_ site: ForeignSite) {
        isUpdating = true
        failure = nil
        Task {
            do {
                if let found = try await VideoSites.sites.update(site) { offer = found } else { failure = "There is nothing newer at its address." }
            } catch { failure = error.localizedDescription }
            isUpdating = false
        }
    }

    @ViewBuilder private func field(_ f: ForeignSite.Field) -> some View {
        let value = Binding(get: { values[f.key] ?? f.fallback }, set: { values[f.key] = $0 == f.fallback ? nil : $0 })
        VStack(alignment: .leading, spacing: 4) {
            switch f.kind {
            case .heading: Text(f.name).font(.headline).foregroundStyle(Color.ink)
            case .toggle: Toggle(f.name, isOn: Binding(get: { value.wrappedValue == "true" }, set: { value.wrappedValue = $0 ? "true" : "false" }))
            case .choice:
                Picker(f.name, selection: value) {
                    ForEach(Array(f.options.enumerated()), id: \.offset) { i, name in Text(name).tag(String(i)) }
                    if Int(value.wrappedValue).map({ f.options.indices.contains($0) }) != true { Text("Choose").tag(value.wrappedValue) }
                }
            case .text:
                Text(f.name).font(.footnote).foregroundStyle(Color.inkMuted)
                TextField("Not set", text: value).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
            if let about = f.about?.nilIfEmpty { Text(about).font(.footnote).foregroundStyle(Color.inkSubtle) }
            if let warning = f.warning?.nilIfEmpty, values[f.key] != nil { Text(warning).font(.footnote).foregroundStyle(Color.accent) }
        }
    }
}
