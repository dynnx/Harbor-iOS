import SwiftUI
import Observation

/// Opens the reader on a title; `chapterId` nil resumes (or starts at the first chapter).
struct MangaReaderRequest: Identifiable, Hashable {
    var manga: MangaSummary
    var chapterId: String?
    var id: String { manga.id + "|" + (chapterId ?? "") }
}

/// Browse state for one server: its filters, the current listing, and search.
@Observable
@MainActor
final class MangaBrowseModel {
    var tags: [MangaTag] = []
    var selectedTag: MangaTag?
    var items: [MangaSummary] = []
    var isLoading = false
    var isLoadingMore = false
    var error: String?
    var query = ""

    @ObservationIgnored private var serverId = ""
    @ObservationIgnored private var canPage = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    private var client: (any MangaSourceClient)? { MangaStore.shared.client(for: serverId) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ObservationIgnored private var language = ""

    func use(server id: String, language: String) {
        guard id != serverId || language != self.language else { return }
        serverId = id
        self.language = language
        tags = []
        selectedTag = nil
        items = []
        reload()
        Task { await loadTags() }
    }

    private func loadTags() async {
        guard let client else { return }
        let id = serverId
        let list = (try? await client.tags()) ?? []
        if id == serverId { tags = list }
    }

    func select(_ tag: MangaTag?) {
        selectedTag = tag
        reload()
    }

    /// Restarts the listing for the current filter and search text.
    func reload(refresh: Bool = false) {
        task?.cancel()
        generation += 1
        let gen = generation
        guard let client else { items = []; isLoading = false; return }
        let q = trimmedQuery
        let tag = selectedTag
        isLoading = true
        isLoadingMore = false
        error = nil
        canPage = false
        if refresh { items = [] }
        task = Task { [weak self] in
            do {
                var result: [MangaSummary] = []
                if let tag, tag.id.hasPrefix("category:") {
                    result = try await client.categoryManga(tag.id, query: q)
                } else if let tag {
                    result = try await client.browse(tag.id, q.isEmpty ? .popular : .search, offset: 0, query: q)
                    await MainActor.run { if self?.generation == gen { self?.canPage = !result.isEmpty } }
                } else if q.isEmpty {
                    result = try await client.mergedPopular(refresh: refresh)
                    if client is MangaDexClient { await MainActor.run { if self?.generation == gen { self?.canPage = !result.isEmpty } } }
                } else {
                    // Every source answers on its own; show each one's results as they land.
                    await MainActor.run { if self?.generation == gen { self?.items = [] } }
                    try await client.searchEverySource(q) { chunk in
                        await MainActor.run {
                            guard let self, self.generation == gen else { return }
                            let seen = Set(self.items.map(\.id))
                            self.items += chunk.filter { !seen.contains($0.id) }
                        }
                    }
                    await MainActor.run { if self?.generation == gen { self?.isLoading = false } }
                    return
                }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.generation == gen else { return }
                    self.items = result
                    self.isLoading = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.generation == gen else { return }
                    self.error = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    /// Next page of a single source's listing (merged popular, categories and all-source search do not page).
    func loadMoreIfNeeded(after item: MangaSummary) {
        guard canPage, !isLoading, !isLoadingMore, item.id == items.last?.id,
              let client, let tag = selectedTag?.id ?? (client is MangaDexClient ? "md:popular" : nil) else { return }
        let gen = generation
        let q = trimmedQuery
        let offset = items.count
        isLoadingMore = true
        Task { [weak self] in
            let more = (try? await client.browse(tag, q.isEmpty ? .popular : .search, offset: offset, query: q)) ?? []
            guard let self, self.generation == gen else { return }
            let seen = Set(self.items.map(\.id))
            let fresh = more.filter { !seen.contains($0.id) }
            self.items += fresh
            self.canPage = !fresh.isEmpty
            self.isLoadingMore = false
        }
    }
}

/// Manga tab.
struct MangaView: View {
    @State private var model = MangaBrowseModel()
    @State private var searchTask: Task<Void, Never>?
    private let store = MangaStore.shared

    var body: some View {
        @Bindable var model = model
        ScrollView {
            MangaRoom(model: model).padding(.top, 8).padding(.bottom, 40)
        }
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search manga")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(of: .search) { searchTask?.cancel(); model.reload() }
        .onChange(of: model.query) {
            // Search as you type, but only once typing pauses: every search hits each source.
            searchTask?.cancel()
            searchTask = Task {
                try? await Task.sleep(for: .milliseconds(model.query.isEmpty ? 0 : 500))
                guard !Task.isCancelled else { return }
                model.reload()
            }
        }
        .refreshable {
            model.reload(refresh: true)
            await AniListLibrary.shared.refresh()
        }
        .harborBackground()
        .navigationTitle("Manga")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { MangaSourceMenu() } }
    }
}

/// Source picker and reading options.
struct MangaSourceMenu: View {
    @State private var showServers = false
    @State private var showExtensions = false
    private let store = MangaStore.shared

    var body: some View {
        Menu {
            if store.servers.count > 1 {
                Picker("Source", selection: Binding(get: { store.activeServer?.id ?? "" }, set: { store.activeServerId = $0 })) {
                    ForEach(store.servers) { s in Text(s.name).tag(s.id) }
                }
            }
            NavigationLink(value: MangaDownloadsRoute()) { Label("Downloaded chapters", systemImage: "arrow.down.circle") }
            Button { showExtensions = true } label: { Label("Extensions", systemImage: "puzzlepiece.extension") }
            Button { showServers = true } label: { Label("Sources & language", systemImage: "slider.horizontal.3") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Manga options")
        .sheet(isPresented: $showExtensions) { MangaExtensionsSheet().presentationBackground(Color.canvas) }
        .sheet(isPresented: $showServers) {
            NavigationStack { MangaServersView() }.presentationBackground(Color.canvas)
        }
    }
}

/// The tab's content: the reader's own shelves, then the source to browse.
struct MangaRoom: View {
    @Bindable var model: MangaBrowseModel
    @State private var showServers = false
    @State private var trending: [AniListEntry] = []
    @State private var manhwa: [AniListEntry] = []
    private let store = MangaStore.shared
    private let lists = AniListLibrary.shared

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: Spacing.rail, alignment: .top)]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Spacing.section) {
            if model.query.isEmpty { shelves }
            if store.servers.isEmpty {
                EmptyStateView(symbol: "book.pages", title: "No manga source",
                               message: "Turn MangaDex back on, or add an extension or your own server.",
                               actionTitle: "Choose sources") { showServers = true }
                    .padding(.top, 30)
            } else {
                tagChips
                grid
                if !model.query.isEmpty {
                    ForEach(store.servers.filter { $0.id != store.activeServer?.id }) { MangaSearchRail(query: model.query, source: $0) }
                }
            }
        }
        .sheet(isPresented: $showServers) {
            NavigationStack { MangaServersView() }.presentationBackground(Color.canvas)
        }
        .task(id: "\(store.activeServer?.id ?? "")|\(store.prefs.language)") {
            if let id = store.activeServer?.id { model.use(server: id, language: store.prefs.language) }
        }
        .task { await lists.refreshIfStale() }
        .task {
            guard trending.isEmpty else { return }
            trending = await AniListCharts.manga("TRENDING_DESC")
            manhwa = await AniListCharts.manga("TRENDING_DESC", country: "KR")
        }
    }

    @ViewBuilder
    private var shelves: some View {
        ContinueReadingRail()
        if !store.favorites.isEmpty {
            rail("Favourites", store.favorites.map(\.summary))
        }
        let saved = MangaDownloads.shared.titles
        if !saved.isEmpty { rail("On this device", saved.map(\.manga)) }
        if lists.isActive {
            let plan = lists.entries(.manga, .planning)
            if !plan.isEmpty { AniListRail(title: "Plan to read", subtitle: "From your AniList", entries: Array(plan.prefix(30))) }
        }
        if !trending.isEmpty { AniListRail(title: "Trending on AniList", entries: trending) { listed($0) } }
        if !manhwa.isEmpty { AniListRail(title: "Trending manhwa", entries: manhwa) { listed($0) } }
    }

    /// Where a chart title stands on the user's own list, else its score.
    private func listed(_ e: AniListEntry) -> String? {
        if let mine = lists.entry(e.id, .manga), let status = mine.status {
            return status == .current ? "Reading · ch. \(mine.progress)" : status.title(.manga)
        }
        return e.averageScore.map { "\($0)%" }
    }

    private func rail(_ title: String, _ items: [MangaSummary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.rail) {
                    ForEach(items) { m in
                        NavigationLink(value: m) { MangaCard(manga: m, width: 118) }.buttonStyle(.pressScale)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    @ViewBuilder
    private var tagChips: some View {
        if !model.tags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip(title: "Popular", systemImage: "flame", isSelected: model.selectedTag == nil) { model.select(nil) }
                    ForEach(model.tags) { tag in
                        Chip(title: tag.name, systemImage: tag.group == "Categories" ? "folder" : nil,
                             isSelected: model.selectedTag == tag) { model.select(tag) }
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
        }
    }

    @ViewBuilder
    private var grid: some View {
        if model.items.isEmpty {
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            } else if let error = model.error {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load", message: error,
                               actionTitle: "Try again") { model.reload(refresh: true) }
                    .padding(.top, 30)
            } else if model.query.isEmpty, let source = store.activeServer, source.id.hasPrefix(MangaExtensionStore.prefix) {
                EmptyStateView(symbol: "puzzlepiece.extension", title: "Search \(source.name)",
                               message: "Extensions don't offer a list to browse. Search by name, or tap a title above to find it here.")
                    .padding(.top, 10)
            } else {
                EmptyStateView(symbol: "books.vertical", title: model.query.isEmpty ? "Nothing here yet" : "No results",
                               message: model.query.isEmpty
                                   ? "This source has no titles to show in your reading language."
                                   : "No title matched your search. Try its original name.")
                    .padding(.top, 30)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: model.query.isEmpty ? (model.selectedTag?.name ?? "Popular") : "Results",
                              subtitle: model.isLoading ? "Searching…" : !model.query.isEmpty && store.servers.count > 1 ? store.activeServer?.name : nil)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                    ForEach(model.items) { item in
                        NavigationLink(value: item) { MangaCard(manga: item) }
                            .buttonStyle(.pressScale)
                            .onAppear { model.loadMoreIfNeeded(after: item) }
                    }
                }
                .padding(.horizontal, Spacing.page)
                if model.isLoadingMore { ProgressView().frame(maxWidth: .infinity).padding(.top, 8) }
            }
        }
    }
}

/// Cover with title; optional caption and progress bar for the continue-reading shelf.
struct MangaCard: View {
    let manga: MangaSummary
    var width: CGFloat? = nil
    var caption: String? = nil
    var fraction: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            MangaCover(url: manga.cover, title: manga.title)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let fraction, fraction > 0.01 {
                        ProgressBar(fraction: fraction).padding(.horizontal, 8).padding(.bottom, 8)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if MangaStore.shared.isFavorite(manga.id) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.onAccent)
                            .padding(5)
                            .background(Color.accent, in: Circle())
                            .padding(6)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(manga.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let caption {
                    Text(caption).font(.system(size: 12)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(manga.title + (caption.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Servers

/// Add a Suwayomi server: address plus optional basic-auth login, verified before it is saved.
struct MangaAddServerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isChecking = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                TextField("http://192.168.1.20:4567", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                TextField("Name (optional)", text: $name)
            } header: {
                Text("Server address")
            } footer: {
                Text("The address of your Suwayomi server, as you would open it in a browser. It has to be reachable from this phone.")
            }
            Section {
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                SecureField("Password", text: $password)
                    .textContentType(.password)
            } header: {
                Text("Login")
            } footer: {
                Text("Only if the server has basic authentication turned on. The password is kept in this device's keychain.")
            }
            if let failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.danger)
                }
            }
        }
        .formStyle(.grouped)
        .harborList()
        .navigationTitle("Add server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                if isChecking {
                    ProgressView()
                } else {
                    Button("Add") { add() }
                        .fontWeight(.semibold)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func add() {
        guard SuwayomiURL.normalize(address) != nil else {
            failure = "Enter a full address starting with http:// or https://."
            return
        }
        isChecking = true
        failure = nil
        Task {
            let probe = await MangaStore.shared.addServer(name: name, address: address, username: username, password: password)
            isChecking = false
            if probe.ok {
                Haptics.success()
                dismiss()
            } else {
                Haptics.warn()
                failure = probe.message
            }
        }
    }
}

struct MangaServersView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    private let store = MangaStore.shared

    var body: some View {
        @Bindable var store = store
        List {
            Section {
                ForEach(store.servers) { s in
                    Button {
                        Haptics.select()
                        store.activeServerId = s.id
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink)
                                Text(MangaExtensionStore.shared.installed.first { $0.serverId == s.id }.map { "Extension · v" + $0.manifest.version } ?? s.baseUrl).font(.system(size: 13)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if store.activeServer?.id == s.id {
                                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accent)
                            }
                        }
                    }
                    .swipeActions {
                        if s.id != MangaDexClient.serverId {
                            Button(role: .destructive) {
                                if s.id.hasPrefix(MangaExtensionStore.prefix) { MangaExtensionStore.shared.remove(String(s.id.dropFirst(MangaExtensionStore.prefix.count))) }
                                else { store.removeServer(s.id) }
                            } label: { Label("Remove", systemImage: "trash") }
                        }
                    }
                }
            } header: {
                Text("Browse")
            }
            Section {
                Toggle("MangaDex", isOn: $store.usesMangaDex)
                NavigationLink { MangaExtensionsView() } label: {
                    HStack {
                        Label("Extensions", systemImage: "puzzlepiece.extension")
                        Spacer()
                        let n = MangaExtensionStore.shared.installed.count
                        if n > 0 { Text("\(n)").foregroundStyle(Color.inkSubtle) }
                    }
                }
                Button { showAdd = true } label: { Label("Add a Suwayomi server", systemImage: "plus") }
            } header: {
                Text("Sources")
            } footer: {
                Text("MangaDex is a community site run by volunteers; chapters come from its scanlation groups and publishers, who are credited on each one. Removing a source keeps your favourites and reading history.")
            }
            Section {
                Picker("Chapter language", selection: $store.prefs.language) {
                    ForEach(MangaReaderPrefs.languages, id: \.self) { Text(MangaFormat.languageName($0)).tag($0) }
                }
                Toggle("Data saver", isOn: $store.prefs.dataSaver)
            } header: {
                Text("Reading")
            } footer: {
                Text("The language applies to MangaDex and to extensions that offer several. Data saver loads smaller, recompressed pages from MangaDex.")
            }
        }
        .harborList()
        .onChange(of: store.prefs.language) { store.forgetChapters() }
        .navigationTitle("Manga sources")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() }.fontWeight(.semibold) }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack { MangaAddServerView() }
                .presentationBackground(Color.canvas)
        }
    }
}
