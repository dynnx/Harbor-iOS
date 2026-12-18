import SwiftUI

/// Browse community addons (stremio-addons.net): top, trending and new, by category, with search.
/// Installing goes through the same paths as the rest of the addon screens.
struct CommunityAddonsView: View {
    @State private var model = CommunityAddonsModel()
    @State private var searchText = ""
    @State private var installing: Set<String> = []
    @State private var preview: InstallLink?
    @State private var configureTarget: ConfigureTarget?
    @State private var alertMessage: String?

    private var store: AddonStore { AddonStore.shared }

    /// Everything a reload depends on, so one `.task(id:)` covers mode, category, search and the adult setting.
    private struct ReloadKey: Hashable {
        var mode: CommunityAddonsModel.Mode
        var category: String?
        var query: String
        var adult: Bool
    }

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                HarborSegments("Sort", selection: $model.mode, options: CommunityAddonsModel.Mode.allCases.map { ($0, $0.rawValue) })
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(Studio.on ? .hidden : .automatic)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Chip(title: "All", isSelected: model.category == nil) {
                            withAnimation(.harbor()) { model.category = nil }
                        }
                        ForEach(model.visibleCategories) { c in
                            Chip(title: c.title, isSelected: model.category == c) {
                                withAnimation(.harbor()) { model.category = model.category == c ? nil : c }
                            }
                        }
                    }
                    .padding(.horizontal, Studio.on ? 0 : Spacing.page)
                }
                .listRowInsets(EdgeInsets(top: Studio.on ? 12 : 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listSectionSpacing(14)

            content
        }
        .listStyle(.insetGrouped)
        .harborList()
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Community addons")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search community addons")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .task { await model.loadCategories() }
        .task(id: searchText) {
            // Debounce typing before it becomes a request.
            if !searchText.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            if !Task.isCancelled { model.setQuery(searchText) }
        }
        .task(id: ReloadKey(mode: model.mode, category: model.category?.slug, query: model.query, adult: model.allowsAdult)) {
            await model.reload()
        }
        .refreshable { await model.reload() }
        .sheet(item: $preview) { AddonInstallSheet(url: $0.url) }
        .sheet(item: $configureTarget) { AddonConfigureView(configureURL: $0.url, name: $0.name) }
        .alert("Couldn't install addon", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            Section {
                ForEach(0..<8, id: \.self) { _ in DirectoryRowSkeleton().harborRows() }
            }
            .accessibilityLabel("Loading community addons")
        case .failed:
            Section {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "The store didn't load",
                               message: "Harbor couldn't reach stremio-addons.net. Check your connection and try again. You can still add an addon by URL.",
                               actionTitle: "Try again") {
                    Task { await model.reload() }
                }
                .padding(.vertical, 28)
                .listRowBackground(Color.clear)
            }
        case .loaded:
            if model.items.isEmpty {
                Section {
                    EmptyStateView(symbol: "magnifyingglass", title: "No addons match", message: emptyMessage)
                        .padding(.vertical, 28)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(model.items) { addon in
                        CommunityAddonRow(addon: addon,
                                          showsRecent: model.mode == .trending,
                                          isInstalled: store.isInstalled(addon.manifestUrl) || store.isInstalled(manifestId: addon.manifest.id),
                                          isInstalling: installing.contains(addon.id),
                                          onOpen: { preview = InstallLink(url: addon.manifestUrl) },
                                          onInstall: { install(addon) },
                                          onConfigure: { configure(addon) })
                            .harborRows()
                            .task { await model.loadMoreIfNeeded(after: addon) }
                    }
                    if model.isLoadingMore {
                        HStack { Spacer(); ProgressView(); Spacer() }
                            .harborRows()
                            .accessibilityLabel("Loading more")
                    }
                } footer: {
                    Text("Listings and star counts come from stremio-addons.net, a community site. Harbor doesn't vet, host or endorse these addons or what they provide." + (model.allowsAdult ? "" : " Adult addons are hidden."))
                }
            }
        }
    }

    private var emptyMessage: String {
        if !model.query.isEmpty {
            return "Nothing in the store matches \u{201C}\(model.query)\u{201D}. If you have the addon's link, add it by URL."
        }
        return model.mode == .trending ? "Nothing is trending in this category right now. Try Top instead."
            : "Nothing in this category yet. Try another filter."
    }

    private func configure(_ addon: CommunityAddon) {
        if let raw = addon.configureUrl, let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            configureTarget = ConfigureTarget(url: url, name: addon.manifest.name)
        } else {
            configureTarget = ConfigureTarget(transportUrl: addon.manifestUrl, name: addon.manifest.name)
        }
    }

    private func install(_ addon: CommunityAddon) {
        guard !installing.contains(addon.id) else { return }
        installing.insert(addon.id)
        Task {
            defer { installing.remove(addon.id) }
            do {
                try await store.install(from: addon.manifestUrl)
                Haptics.success()
            } catch {
                Haptics.warn()
                alertMessage = "\(addon.manifest.name): \(ManageError.describe(error, addon: true))"
            }
        }
    }
}

private struct CommunityAddonRow: View {
    let addon: CommunityAddon
    let showsRecent: Bool
    let isInstalled: Bool
    let isInstalling: Bool
    let onOpen: () -> Void
    let onInstall: () -> Void
    let onConfigure: () -> Void

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        let recent = showsRecent ? (addon.recentStars ?? 0) : 0
        let host = URL(string: addon.manifestUrl)?.host ?? "v\(addon.manifest.version)"
        return StudioAddonListing(manifest: addon.manifest,
                                  caption: recent > 0 ? "\(recent) new · \(host)"
                                      : addon.stars > 0 ? "\(addon.stars.formatted(.number.notation(.compactName))) · \(host)" : host,
                                  captionSymbol: recent > 0 || addon.stars > 0 ? "star" : nil,
                                  captionLabel: recent > 0 ? "\(recent) new stars, \(host)" : addon.stars > 0 ? "\(addon.stars) stars, \(host)" : nil,
                                  isInstalled: isInstalled, isInstalling: isInstalling,
                                  onOpen: onOpen, onInstall: onInstall, onConfigure: onConfigure)
    }

    private var classic: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 12) {
                    AddonLogo(manifest: addon.manifest, size: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(addon.manifest.name).font(.headline).foregroundStyle(Color.ink).lineLimit(1)
                            starLabel
                        }
                        if let d = addon.manifest.description, !d.isEmpty {
                            Text(d).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(2)
                        }
                        CapabilityBadges(manifest: addon.manifest)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressScale)
            .accessibilityHint("Shows details")

            action
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var starLabel: some View {
        if showsRecent, let recent = addon.recentStars, recent > 0 {
            Label("+\(recent)", systemImage: "arrow.up.right")
                .font(.caption.weight(.semibold)).foregroundStyle(Color.success)
                .labelStyle(.titleAndIcon).fixedSize()
                .accessibilityLabel("\(recent) new stars")
        } else if addon.stars > 0 {
            Label(addon.stars.formatted(.number.notation(.compactName)), systemImage: "star.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(Color.harborGold)
                .labelStyle(.titleAndIcon).fixedSize()
                .accessibilityLabel("\(addon.stars) stars")
        }
    }

    @ViewBuilder
    private var action: some View {
        if isInstalled {
            Label("Installed", systemImage: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.inkSubtle)
                .labelStyle(.titleAndIcon)
                .fixedSize()
        } else if isInstalling {
            ProgressView().frame(width: 76, height: 44).accessibilityLabel("Installing")
        } else if addon.manifest.needsConfiguration {
            pill("Configure", filled: false, action: onConfigure)
                .accessibilityHint("Opens this addon's setup page")
        } else {
            pill("Install", filled: true, action: onInstall)
        }
    }

    private func pill(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(filled ? Color.onAccent : Color.accent)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(filled ? AnyShapeStyle(Color.accent) : AnyShapeStyle(Color.accentSoft), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .fixedSize()
        .accessibilityLabel("\(title) \(addon.manifest.name)")
    }
}
