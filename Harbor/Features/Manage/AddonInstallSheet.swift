import SwiftUI

/// Confirmation sheet for installing an addon from a link. Fetches the manifest first; nothing is added until Install.
struct AddonInstallSheet: View {
    private enum Phase {
        case loading
        case failed(String)
        case ready(Addon)
    }

    private let url: String
    private let onInstalled: ((Addon) -> Void)?
    private let detents: Set<PresentationDetent>
    @State private var phase: Phase
    @State private var configureTarget: ConfigureTarget?
    @Environment(\.dismiss) private var dismiss

    init(url: String, onInstalled: ((Addon) -> Void)? = nil) {
        self.url = url
        self.onInstalled = onInstalled
        detents = [.medium, .large]
        _phase = State(initialValue: .loading)
    }

    /// Skips the fetch when the caller already has the manifest (Add by URL validates first).
    init(preloaded addon: Addon, onInstalled: ((Addon) -> Void)? = nil) {
        url = addon.transportUrl
        self.onInstalled = onInstalled
        detents = [.large]   // continues a full-height sheet; don't shrink under the user
        _phase = State(initialValue: .ready(addon))
    }

    var body: some View {
        VStack(spacing: 0) {
            switch phase {
            case .loading: loading
            case .failed(let message): failed(message)
            case .ready(let addon):
                if Studio.on { studioReady(addon) } else { ready(addon) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvas.ignoresSafeArea())
        .tint(Color.accent)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .task { await loadIfNeeded() }
        .sheet(item: $configureTarget) { target in
            AddonConfigureView(configureURL: target.url, name: target.name) {
                dismiss()
            }
        }
    }

    private func loadIfNeeded() async {
        guard case .loading = phase else { return }
        do {
            let addon = try await AddonClient.install(from: url)
            withAnimation(.harbor()) { phase = .ready(addon) }
        } catch is CancellationError {
        } catch {
            withAnimation(.harbor()) { phase = .failed(ManageError.describe(error, addon: true)) }
        }
    }

    // MARK: States

    private var loading: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Reading the addon's manifest…").font(.subheadline).foregroundStyle(Color.inkMuted)
            Text(hostText(url)).font(.footnote).foregroundStyle(Color.inkSubtle).lineLimit(1).truncationMode(.middle)
            Button("Cancel") { dismiss() }.padding(.top, 8).frame(minHeight: 44)
        }
        .padding(28)
        .frame(maxHeight: .infinity)
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 0) {
            EmptyStateView(symbol: "exclamationmark.triangle", title: "Couldn't read this addon", message: message)
            VStack(spacing: 10) {
                Button("Try again") {
                    phase = .loading
                    Task { await loadIfNeeded() }
                }
                .modifier(SheetButton())
                Button("Cancel") { dismiss() }.modifier(SheetButton(quiet: true))
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
            .frame(maxWidth: 520)
        }
    }

    // MARK: Studio

    private func studioReady(_ addon: Addon) -> some View {
        let m = addon.manifest
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    StudioAddonLogo(manifest: m, size: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(m.name).font(.studio(22, .semibold)).foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Version \(m.version) · \(addon.host)")
                            .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).lineLimit(2)
                    }
                }
                .accessibilityElement(children: .combine)

                if let d = m.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                    Text(d).font(.studio(Studio.bodySize)).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                studioProvides(m)
                StudioAddonNote()
            }
            .padding(.horizontal, 20).padding(.top, 32).padding(.bottom, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { studioInstallBar(addon) }
    }

    private func studioProvides(_ m: AddonManifest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What it provides").font(.studio(17, .semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                if m.capabilities.isEmpty {
                    Text("This addon doesn't declare any standard resources, so it may not add anything visible.")
                        .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).padding(.vertical, 14)
                }
                ForEach(m.capabilities) { cap in
                    StudioRow(title: cap.title, detail: cap.detail) { SettingsStudioSymbol(symbol: cap.symbol) }
                        .accessibilityElement(children: .combine)
                    if cap.id != m.capabilities.last?.id { Rectangle().fill(Color.edgeSoft).frame(height: 1).padding(.leading, 40) }
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGroup()
            if !m.types.isEmpty {
                Text("For \(ListFormatter.localizedString(byJoining: m.types.prefix(6).map { MediaTypes.plural($0).lowercased() })).")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
            }
            if m.usesP2P {
                StatusLine(kind: .info, text: "Uses peer-to-peer sources. Those play only through a Stremio streaming server set in Settings.")
            }
            if m.isAdult { StatusLine(kind: .info, text: "This addon is flagged as adult content.") }
        }
    }

    private func studioInstallBar(_ addon: Addon) -> some View {
        let store = AddonStore.shared
        let installed = store.isInstalled(addon.transportUrl)
        let reconfigure = !installed && store.addons.contains { $0.manifest.id == addon.manifest.id && $0.host == addon.host }
        return VStack(spacing: 8) {
            if installed {
                Text("Already installed. Update replaces its manifest with this one.")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
            }
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }.buttonStyle(.studio(.secondary, size: .large))
                if addon.manifest.needsConfiguration {
                    Button {
                        configureTarget = ConfigureTarget(transportUrl: addon.transportUrl, name: addon.manifest.name)
                    } label: {
                        Label("Configure to install", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.studio(.primary, size: .large, fill: true))
                    .accessibilityHint("This addon needs setup before it can be installed")
                } else {
                    Button(installed ? "Update" : reconfigure ? "Replace current install" : "Install") {
                        store.add(addon)
                        Haptics.success()
                        onInstalled?(addon)
                        dismiss()
                    }
                    .buttonStyle(.studio(.primary, size: .large, fill: true))
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Color.canvas)
    }

    private func ready(_ addon: Addon) -> some View {
        let m = addon.manifest
        let store = AddonStore.shared
        let installed = store.isInstalled(addon.transportUrl)
        let reconfigure = !installed && store.addons.contains { $0.manifest.id == m.id && $0.host == addon.host }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 14) {
                    AddonLogo(manifest: m, size: 68)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(m.name).font(.display(24, weight: .medium)).foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Version \(m.version) · \(addon.host)")
                            .font(.footnote).foregroundStyle(Color.inkSubtle).lineLimit(2)
                    }
                }
                .accessibilityElement(children: .combine)

                if let d = m.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                    Text(d).font(.subheadline).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("WHAT IT PROVIDES").font(.caption.weight(.semibold)).tracking(0.6).foregroundStyle(Color.inkSubtle)
                    if m.capabilities.isEmpty {
                        Text("This addon doesn't declare any standard resources, so it may not add anything visible.")
                            .font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                    ForEach(m.capabilities) { cap in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: cap.symbol).foregroundStyle(Color.accent).frame(width: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(cap.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                                Text(cap.detail).font(.footnote).foregroundStyle(Color.inkMuted)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if !m.types.isEmpty {
                        Text("For \(ListFormatter.localizedString(byJoining: m.types.prefix(6).map { MediaTypes.plural($0).lowercased() })).")
                            .font(.footnote).foregroundStyle(Color.inkSubtle)
                    }
                    if m.usesP2P {
                        StatusLine(kind: .info, text: "Uses peer-to-peer sources. Those play only through a Stremio streaming server set in Settings.")
                    }
                    if m.isAdult {
                        StatusLine(kind: .info, text: "This addon is flagged as adult content.")
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .harborCard()

                ThirdPartyNotice()
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if m.needsConfiguration {
                    Button {
                        configureTarget = ConfigureTarget(transportUrl: addon.transportUrl, name: m.name)
                    } label: {
                        Label("Configure to install", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(AccentButtonStyle())
                    .accessibilityHint("This addon needs setup before it can be installed")
                } else {
                    Button(installed ? "Update" : reconfigure ? "Replace current install" : "Install") {
                        store.add(addon)
                        Haptics.success()
                        onInstalled?(addon)
                        dismiss()
                    }
                    .buttonStyle(AccentButtonStyle())
                }
                Button("Cancel") { dismiss() }.buttonStyle(AccentButtonStyle(quiet: true))
                if installed {
                    Text("Already installed. Update replaces its manifest with this one.")
                        .font(.footnote).foregroundStyle(Color.inkSubtle)
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .background(Color.canvas)
        }
    }

    private func hostText(_ raw: String) -> String {
        AddonClient.normalizeManifestURL(raw).flatMap { URL(string: $0)?.host } ?? raw
    }
}

/// A wide button at the foot of a sheet, in either look.
private struct SheetButton: ViewModifier {
    var quiet = false

    func body(content: Content) -> some View {
        if Studio.on {
            content.buttonStyle(.studio(quiet ? .secondary : .primary, size: .large, fill: true))
        } else {
            content.buttonStyle(AccentButtonStyle(quiet: quiet))
        }
    }
}

/// Add by URL: paste a link, validate it by fetching the manifest, then confirm.
struct AddonURLSheet: View {
    @State private var text = ""
    @State private var isChecking = false
    @State private var error: String?
    @State private var confirmed: Addon?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let confirmed {
            AddonInstallSheet(preloaded: confirmed)
                .transition(.opacity)
        } else {
            entry
        }
    }

    private var entry: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Paste an addon's install link. Harbor reads its manifest and shows you what it provides before anything is installed.")
                        .font(Studio.on ? .studio(Studio.bodySize) : .subheadline).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        TextField("https://example.com/manifest.json", text: $text, axis: .vertical)
                            .lineLimit(1...4)
                            .font(.callout.monospaced())
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .focused($focused)
                            .onChange(of: text) { _, new in
                                error = nil
                                if new.contains("\n") { text = new.replacingOccurrences(of: "\n", with: ""); check() }
                            }
                            .padding(.vertical, 12)
                        PasteButton(payloadType: String.self) { strings in
                            if let s = strings.first { text = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("Paste")
                    }
                    .padding(.leading, 14).padding(.trailing, 8)
                    .background(Color.elevated, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Studio.on ? Color.clear : Color.edgeSoft, lineWidth: 1))

                    if let error { StatusLine(kind: .failure, text: error) }

                    Button { check() } label: {
                        if isChecking {
                            HStack(spacing: 8) { ProgressView().tint(Studio.on ? Color.canvasBase : Color.onAccent); Text("Checking…") }
                        } else {
                            Text("Continue")
                        }
                    }
                    .modifier(SheetButton())
                    .disabled(isChecking || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    VStack(alignment: .leading, spacing: 8) {
                        if Studio.on {
                            Text("Accepted links").font(.studio(17, .semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                        } else {
                            Text("ACCEPTED LINKS").font(.caption.weight(.semibold)).tracking(0.6).foregroundStyle(Color.inkSubtle)
                        }
                        example("https://…/manifest.json", "A manifest address")
                        example("stremio://…/manifest.json", "An Install link copied from an addon's page")
                        example("https://…/configure", "A configure page. If the addon needs setup, Harbor opens that page for you")
                    }
                    .padding(.top, 8)
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .harborBackground()
            .navigationTitle("Add by URL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { focused = true }
        }
        .tint(Color.accent)
        .interactiveDismissDisabled(isChecking)
    }

    private func example(_ sample: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(sample).font(.footnote.monospaced()).foregroundStyle(Color.ink)
            Text(note).font(.footnote).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func check() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !isChecking else { return }
        guard AddonClient.normalizeManifestURL(raw) != nil else {
            error = "That doesn't look like a web address. Paste the full link, starting with https:// or stremio://."
            return
        }
        isChecking = true
        error = nil
        Task {
            defer { isChecking = false }
            do {
                let addon = try await AddonClient.install(from: raw)
                focused = false
                withAnimation(.harbor()) { confirmed = addon }
            } catch {
                Haptics.warn()
                self.error = ManageError.describe(error, addon: true)
            }
        }
    }
}
