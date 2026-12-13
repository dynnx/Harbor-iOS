import SwiftUI

/// Loads and holds the community directory for the Discover tab.
@MainActor
@Observable
final class AddonDirectoryModel {
    enum Phase { case idle, loading, loaded, failed }
    private(set) var entries: [AddonStore.DirectoryEntry] = []
    private(set) var phase: Phase = .idle

    func load(force: Bool = false) async {
        guard phase != .loading, force || entries.isEmpty else { return }
        if entries.isEmpty { phase = .loading }
        let result = await AddonStore.shared.fetchDirectory()
        if result.isEmpty {
            if entries.isEmpty { phase = .failed }
        } else {
            entries = result
            phase = .loaded
        }
    }
}

/// Addons: what's installed (in priority order) and the store.
struct AddonsView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case installed = "Installed", discover = "Discover"
        var id: String { rawValue }
    }

    @State private var segment: Segment
    @State private var directory = AddonDirectoryModel()
    @State private var editMode: EditMode = .inactive
    @State private var query = ""
    @State private var category: AddonCategory = .all
    @State private var installing: Set<String> = []
    @State private var showAddURL = false
    @State private var configureTarget: ConfigureTarget?
    @State private var preview: InstallLink?
    @State private var alertMessage: String?

    private var store: AddonStore { AddonStore.shared }
    private var settings: AppSettings { AppSettings.shared }

    init(initialSegment: Segment = .installed) {
        _segment = State(initialValue: initialSegment)
    }

    var body: some View {
        List {
            Section {
                Picker("Section", selection: $segment) {
                    ForEach(Segment.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                addByURLRow
                communityRow
            }
            .listSectionSpacing(14)

            switch segment {
            case .installed: installedSection
            case .discover: discoverSections
            }
        }
        .listStyle(.insetGrouped)
        .harborList()
        .environment(\.editMode, $editMode)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Addons")
        .toolbar { toolbar }
        .refreshable {
            if segment == .installed { await store.refreshManifests() } else { await directory.load(force: true) }
        }
        .task(id: segment) {
            if segment == .discover { await directory.load() }
        }
        .onChange(of: segment) { _, _ in
            withAnimation(.harbor()) { editMode = .inactive }
        }
        .sheet(isPresented: $showAddURL) { AddonURLSheet() }
        .sheet(item: $configureTarget) { AddonConfigureView(configureURL: $0.url, name: $0.name) }
        .sheet(item: $preview) { AddonInstallSheet(url: $0.url) }
        .alert("Couldn't install addon", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { showAddURL = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add addon by URL")
        }
        if segment == .installed, store.addons.count > 1 {
            ToolbarItem(placement: .topBarLeading) {
                Button(editMode.isEditing ? "Done" : "Edit") {
                    withAnimation(.harbor()) { editMode = editMode.isEditing ? .inactive : .active }
                }
                .fontWeight(editMode.isEditing ? .semibold : .regular)
            }
        }
    }

    private var addByURLRow: some View {
        Button { showAddURL = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.onAccent)
                    .frame(width: 40, height: 40)
                    .background(Color.accent, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add by URL").font(.headline).foregroundStyle(Color.ink)
                    Text("Paste a manifest, stremio:// or configure link")
                        .font(.footnote).foregroundStyle(Color.inkMuted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSubtle)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .listRowBackground(Color.surface)
        .moveDisabled(true)
    }

    /// Opens the community store (stremio-addons.net): top, trending and new addons with search and categories.
    private var communityRow: some View {
        NavigationLink {
            CommunityAddonsView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.accent)
                    .frame(width: 40, height: 40)
                    .background(Color.accentSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Browse community addons").font(.headline).foregroundStyle(Color.ink)
                    Text("Top, trending and new from stremio-addons.net")
                        .font(.footnote).foregroundStyle(Color.inkMuted)
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(Color.surface)
        .moveDisabled(true)
    }

    // MARK: Installed

    private var installedSection: some View {
        Section {
            ForEach(store.addons) { addon in
                NavigationLink {
                    AddonDetailView(addon: addon)
                } label: {
                    InstalledAddonRow(addon: addon)
                }
                .listRowBackground(Color.surface)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !addon.isProtected {
                        Button(role: .destructive) {
                            Haptics.warn()
                            withAnimation(.harbor()) { store.remove(addon) }
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            }
            .onMove { store.move(from: $0, to: $1) }
        } header: {
            Text("\(store.addons.count) installed")
        } footer: {
            Text("Order is priority. Addons higher in the list are asked first, and their results lead when Respect addon order is on in Settings. Tap Edit to drag them into place.")
        }
    }

    // MARK: Discover

    private var visibleEntries: [AddonStore.DirectoryEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let hideAdult = !ParentalStore.shared.allowsAdult
        return directory.entries.filter { e in
            if hideAdult, e.manifest.isAdult { return false }
            guard category.matches(e.manifest) else { return false }
            guard !q.isEmpty else { return true }
            return e.manifest.name.lowercased().contains(q)
                || (e.manifest.description?.lowercased().contains(q) ?? false)
                || e.transportUrl.lowercased().contains(q)
        }
    }

    @ViewBuilder
    private var discoverSections: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.inkSubtle).accessibilityHidden(true)
                TextField("Search addons", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkSubtle)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .frame(minHeight: 44)
            .listRowBackground(Color.surface)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AddonCategory.allCases) { c in
                        Chip(title: c.title, isSelected: category == c) {
                            withAnimation(.harbor()) { category = c }
                        }
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }

        switch directory.phase {
        case .idle, .loading:
            Section {
                ForEach(0..<8, id: \.self) { _ in DirectoryRowSkeleton().listRowBackground(Color.surface) }
            }
            .accessibilityLabel("Loading the addon directory")
        case .failed:
            Section {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "The directory didn't load",
                               message: "Harbor couldn't reach the Stremio addon directory. Check your connection and try again. You can still add an addon by URL.",
                               actionTitle: "Try again") {
                    Task { await directory.load(force: true) }
                }
                .padding(.vertical, 28)
                .listRowBackground(Color.clear)
            }
        case .loaded:
            let entries = visibleEntries
            if entries.isEmpty {
                Section {
                    EmptyStateView(symbol: "magnifyingglass", title: "No addons match",
                                   message: query.isEmpty ? "Nothing in this category yet. Try another filter."
                                       : "Nothing in the directory matches \u{201C}\(query)\u{201D}. If you have the addon's link, add it by URL.")
                        .padding(.vertical, 28)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(entries) { entry in
                        DirectoryRow(entry: entry,
                                     isInstalled: store.isInstalled(entry.transportUrl) || store.isInstalled(manifestId: entry.manifest.id),
                                     isInstalling: installing.contains(entry.id),
                                     onOpen: { preview = InstallLink(url: entry.transportUrl) },
                                     onInstall: { install(entry) },
                                     onConfigure: { configureTarget = ConfigureTarget(transportUrl: entry.transportUrl, name: entry.manifest.name) })
                            .listRowBackground(Color.surface)
                    }
                } header: {
                    Text("\(entries.count) \(entries.count == 1 ? "addon" : "addons")")
                } footer: {
                    Text("This is the public Stremio community directory. Harbor doesn't vet, host or endorse these addons or what they provide.")
                }
            }
        }
    }

    private func install(_ entry: AddonStore.DirectoryEntry) {
        guard !installing.contains(entry.id) else { return }
        installing.insert(entry.id)
        Task {
            defer { installing.remove(entry.id) }
            do {
                try await store.install(from: entry.transportUrl)
                Haptics.success()
            } catch {
                Haptics.warn()
                alertMessage = "\(entry.manifest.name): \(ManageError.describe(error, addon: true))"
            }
        }
    }
}

// MARK: - Rows

struct InstalledAddonRow: View {
    let addon: Addon

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AddonLogo(manifest: addon.manifest, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(addon.manifest.name).font(.headline).foregroundStyle(Color.ink).lineLimit(1)
                    Text("v\(addon.manifest.version)").font(.caption).foregroundStyle(Color.inkSubtle).lineLimit(1)
                    if addon.isProtected {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Color.inkSubtle)
                            .accessibilityLabel("Built in")
                    }
                }
                CapabilityBadges(manifest: addon.manifest)
                Text(addon.host).font(.caption).foregroundStyle(Color.inkSubtle).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct DirectoryRow: View {
    let entry: AddonStore.DirectoryEntry
    let isInstalled: Bool
    let isInstalling: Bool
    let onOpen: () -> Void
    let onInstall: () -> Void
    let onConfigure: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 12) {
                    AddonLogo(manifest: entry.manifest, size: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.manifest.name).font(.headline).foregroundStyle(Color.ink).lineLimit(1)
                        if let d = entry.manifest.description, !d.isEmpty {
                            Text(d).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(2)
                        }
                        CapabilityBadges(manifest: entry.manifest)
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
    private var action: some View {
        if isInstalled {
            Label("Installed", systemImage: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.inkSubtle)
                .labelStyle(.titleAndIcon)
                .fixedSize()
        } else if isInstalling {
            ProgressView().frame(width: 76, height: 44).accessibilityLabel("Installing")
        } else if entry.manifest.needsConfiguration {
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
        .accessibilityLabel("\(title) \(entry.manifest.name)")
    }
}

struct DirectoryRowSkeleton: View {
    var body: some View {
        HStack(spacing: 12) {
            Skeleton(radius: 11).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 7) {
                Skeleton(radius: 4).frame(width: 140, height: 13)
                Skeleton(radius: 4).frame(height: 11)
                Skeleton(radius: 4).frame(width: 90, height: 11)
            }
            Skeleton(radius: 17).frame(width: 70, height: 34)
        }
        .padding(.vertical, 6)
    }
}
