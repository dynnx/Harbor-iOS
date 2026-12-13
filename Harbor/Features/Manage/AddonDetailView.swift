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
            Section { header }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            if let d = manifest.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                Section("About") {
                    Text(d).font(.subheadline).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Color.surface)
            }

            providesSection
            catalogsSection
            addressSection
            actionsSection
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
                        Text(cap.title).foregroundStyle(Color.ink)
                        Text(cap.detail).font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                } icon: {
                    Image(systemName: cap.symbol).foregroundStyle(Color.accent)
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
            Text("Provides")
        }
        .listRowBackground(Color.surface)
    }

    @ViewBuilder
    private var catalogsSection: some View {
        let catalogs = manifest.catalogs
        if !catalogs.isEmpty {
            Section {
                ForEach(Array((expandCatalogs ? catalogs : Array(catalogs.prefix(6))).enumerated()), id: \.offset) { _, c in
                    HStack {
                        Text(c.displayName).foregroundStyle(Color.ink)
                        Spacer(minLength: 8)
                        if c.isSearchOnly { Badge(text: "SEARCH") }
                        Text(MediaTypes.plural(c.type)).font(.footnote).foregroundStyle(Color.inkSubtle)
                    }
                }
                if catalogs.count > 6 {
                    Button(expandCatalogs ? "Show fewer" : "Show all \(catalogs.count)") {
                        withAnimation(.harbor()) { expandCatalogs.toggle() }
                    }
                }
            } header: {
                Text("Catalogs")
            }
            .listRowBackground(Color.surface)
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
                        .foregroundStyle(copied ? Color.success : Color.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "Copied" : "Copy address")
            }
        } header: {
            Text("Address")
        } footer: {
            Text("A configured addon's address can contain your personal settings, such as service keys. Share it only with people you trust.")
        }
        .listRowBackground(Color.surface)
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
        .listRowBackground(Color.surface)
    }
}
