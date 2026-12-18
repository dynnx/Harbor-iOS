import SwiftUI

/// Everything about one installed addon, with configure, share and remove.
struct AddonDetailView: View {
    private let initial: Addon
    @Environment(\.dismiss) private var dismiss
    @State private var configureTarget: ConfigureTarget?
    @State private var confirmRemove = false
    @State private var copied = false
    @State private var expandCatalogs = false

    init(addon: Addon) { initial = addon }

    /// The live copy from the store, so refreshed manifests show up here.
    private var addon: Addon { AddonStore.shared.addons.first { $0.id == initial.id } ?? initial }
    private var manifest: AddonManifest { addon.manifest }

    var body: some View {
        List {
            Section {
                if Studio.on { studioHeader } else { header }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowSeparator(Studio.on ? .hidden : .automatic)

            if !addon.isProtected {
                Section {
                    SettingToggle(title: "Use this addon", detail: "Turned off, it stays installed but brings no catalogs, streams or subtitles.",
                                  isOn: Binding(get: { !AddonStore.shared.isOff(addon) }, set: { on in
                                      Haptics.select()
                                      withAnimation(.harbor()) { AddonStore.shared.setOff(!on, addon) }
                                  }))
                }
                .harborRows()
            }

            if let d = manifest.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                Section {
                    Text(d).font(Studio.on ? .studio(Studio.labelSize) : .subheadline).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    SettingsHeader("About")
                }
                .harborRows()
            }

            providesSection
            catalogsSection
            addressSection
            if Studio.on { studioActions } else { actionsSection }
        }
        .listStyle(.insetGrouped)
        .harborList()
        .navigationTitle(manifest.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $configureTarget) { AddonConfigureView(configureURL: $0.url, name: $0.name) }
        .confirmationDialog("Remove \(manifest.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove addon", role: .destructive) {
                Haptics.warn()
                AddonStore.shared.remove(addon)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its catalogs and sources disappear from Harbor. You can install it again at any time.")
        }
    }

    // MARK: Studio

    private var studioHeader: some View {
        VStack(spacing: 6) {
            StudioAddonLogo(manifest: manifest, size: 72).padding(.bottom, 8)
            Text(manifest.name)
                .font(.studio(Studio.titleSize, .semibold)).foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            Text("Version \(manifest.version) · \(addon.host)")
                .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
                .multilineTextAlignment(.center)
            let words = facts
            if !words.isEmpty {
                Text(words.joined(separator: " · ")).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
            }
            HStack(spacing: 10) {
                if manifest.isConfigurable, let url = addon.configureURL {
                    Button { configureTarget = ConfigureTarget(url: url, name: manifest.name) } label: {
                        Label("Configure", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.studio(.primary))
                }
                if let url = addon.shareURL {
                    ShareLink(item: url, subject: Text(manifest.name)) { Label("Share", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.studio(.secondary))
                }
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var facts: [String] {
        (addon.isOfficial ? ["Official"] : []) + (addon.isProtected ? ["Built in"] : [])
            + (manifest.usesP2P ? ["P2P"] : []) + (manifest.isAdult ? ["18+"] : [])
    }

    private var studioActions: some View {
        Section {
            if addon.isProtected {
                Text("Harbor relies on this addon for its catalogs and metadata, so it can't be removed.")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
            } else {
                Button(role: .destructive) { confirmRemove = true } label: {
                    Text("Remove addon").font(.studio(16, .medium)).foregroundStyle(Color.danger)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
            }
        } footer: {
            if !addon.isProtected, manifest.isConfigurable {
                Text("Configure opens the addon's own setup page. Saving there replaces this install with your new settings.")
            }
        }
        .harborRows()
    }

    private var header: some View {
        VStack(spacing: 10) {
            AddonLogo(manifest: manifest, size: 84)
            Text(manifest.name)
                .font(.display(26, weight: .medium))
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            Text("Version \(manifest.version) · \(addon.host)")
                .font(.footnote).foregroundStyle(Color.inkSubtle)
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                if addon.isOfficial { Badge(text: "OFFICIAL", tint: .success) }
                if addon.isProtected { Badge(text: "BUILT IN") }
                if manifest.usesP2P { Badge(text: "P2P", tint: .harborGold) }
                if manifest.isAdult { Badge(text: "18+", tint: .danger) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var providesSection: some View {
        Section {
            if manifest.capabilities.isEmpty {
                Text("This addon doesn't declare any standard resources.")
                    .font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            ForEach(manifest.capabilities) { cap in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cap.title).font(Studio.on ? .studio(16, .medium) : nil).foregroundStyle(Color.ink)
                        Text(cap.detail).font(Studio.on ? .studio(Studio.metaSize) : .footnote).foregroundStyle(Color.inkMuted)
                    }
                } icon: {
                    Image(systemName: cap.symbol).foregroundStyle(Studio.on ? Color.inkMuted : Color.accent)
                }
            }
            if !manifest.types.isEmpty {
                LabeledContent("Types") {
                    Text(ListFormatter.localizedString(byJoining: manifest.types.map { MediaTypes.plural($0) }))
                        .multilineTextAlignment(.trailing)
                }
            }
            let extra = manifest.resources.map(\.name).filter { !["catalog", "meta", "stream", "subtitles"].contains($0) }
            LabeledContent("Resources") {
                Text(manifest.resources.isEmpty ? "None" : manifest.resources.map(\.name).joined(separator: ", "))
                    .multilineTextAlignment(.trailing)
            }
            if !extra.isEmpty {
                Text("Harbor doesn't use: \(extra.joined(separator: ", ")).")
                    .font(.footnote).foregroundStyle(Color.inkSubtle)
            }
        } header: {
            SettingsHeader("Provides")
        }
        .harborRows()
    }

    @ViewBuilder
    private var catalogsSection: some View {
        let catalogs = manifest.catalogs
        if !catalogs.isEmpty {
            Section {
                ForEach(Array((expandCatalogs ? catalogs : Array(catalogs.prefix(6))).enumerated()), id: \.offset) { _, c in
                    HStack {
                        Text(c.displayName).font(Studio.on ? .studio(Studio.bodySize) : nil).foregroundStyle(Color.ink)
                        Spacer(minLength: 8)
                        if c.isSearchOnly {
                            if Studio.on {
                                Text("Search only").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                            } else {
                                Badge(text: "SEARCH")
                            }
                        }
                        Text(MediaTypes.plural(c.type)).font(.footnote).foregroundStyle(Color.inkSubtle)
                    }
                }
                if catalogs.count > 6 {
                    Button(expandCatalogs ? "Show fewer" : "Show all \(catalogs.count)") {
                        withAnimation(.harbor()) { expandCatalogs.toggle() }
                    }
                }
            } header: {
                SettingsHeader("Catalogs")
            }
            .harborRows()
        }
    }

    private var addressSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Text(addon.transportUrl)
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.inkMuted)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    UIPasteboard.general.string = addon.transportUrl
                    Haptics.success()
                    withAnimation(.harbor()) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        withAnimation(.harbor()) { copied = false }
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied ? (Studio.on ? Color.ink : Color.success) : (Studio.on ? Color.inkMuted : Color.accent))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "Copied" : "Copy address")
            }
        } header: {
            SettingsHeader("Address")
        } footer: {
            Text("A configured addon's address can contain your personal settings, such as service keys. Share it only with people you trust.")
        }
        .harborRows()
    }

    private var actionsSection: some View {
        Section {
            if manifest.isConfigurable, let url = addon.configureURL {
                Button {
                    configureTarget = ConfigureTarget(url: url, name: manifest.name)
                } label: {
                    Label("Configure", systemImage: "slider.horizontal.3")
                }
            }
            if let url = addon.shareURL {
                ShareLink(item: url, subject: Text(manifest.name)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            if !addon.isProtected {
                Button(role: .destructive) { confirmRemove = true } label: {
                    Label("Remove", systemImage: "trash").foregroundStyle(Color.danger)
                }
            }
        } footer: {
            if addon.isProtected {
                Text("Harbor relies on this addon for its catalogs and metadata, so it can't be removed.")
            } else if manifest.isConfigurable {
                Text("Configure opens the addon's own setup page. Saving there replaces this install with your new settings.")
            }
        }
        .harborRows()
    }
}
