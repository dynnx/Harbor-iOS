import SwiftUI
import UIKit

// Browsing a home media server: libraries → poster grid → a light detail page with Play and episodes.

/// Server artwork. Fetched with the server's sign-in headers (Plex artwork needs them) rather than
/// putting a token in the image URL.
struct MediaServerImage: View {
    let connectionId: String
    let path: String?
    var symbol = "film"
    var maxPoints: CGFloat = 260

    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 48 << 20
        return c
    }()

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill).filling().transition(.opacity)
            } else {
                if Studio.on { Color.surface } else { LinearGradient(colors: [.elevated, .surface], startPoint: .top, endPoint: .bottom) }
                Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(Color.inkSubtle)
            }
        }
        .task(id: path) { await load() }
        .accessibilityHidden(true)
    }

    private func load() async {
        guard let path, let connection = MediaServerStore.shared.connection(connectionId),
              let client = try? MediaServerStore.shared.client(for: connection), let url = client.url(path) else {
            image = nil
            return
        }
        let key = "\(connectionId)|\(path)|\(Int(maxPoints))" as NSString
        if let hit = Self.cache.object(forKey: key) { image = hit; return }
        image = nil
        var headers = client.apiHeaders
        headers["Accept"] = "image/*"
        guard let data = try? await HTTP.data(url, headers: headers), !Task.isCancelled else { return }
        let side = maxPoints * min(scale, 3)
        let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let full = UIImage(data: data) else { return nil }
            let ratio = min(1, side / max(full.size.width, full.size.height, 1))
            let size = CGSize(width: full.size.width * ratio, height: full.size.height * ratio)
            return full.preparingThumbnail(of: size) ?? full
        }.value
        guard let decoded, !Task.isCancelled else { return }
        Self.cache.setObject(decoded, forKey: key, cost: Int(decoded.size.width * decoded.size.height * 4))
        withAnimation(.easeOut(duration: 0.22)) { image = decoded }
    }
}

/// Entry point: every linked server with its libraries.
struct MediaServerBrowseView: View {
    /// Inside the Library, where Studio's bar has no room for the gear, so it is a row of the page.
    var isPane = false
    private var store: MediaServerStore { MediaServerStore.shared }

    var body: some View {
        Group {
            if store.connections.isEmpty {
                VStack(spacing: 18) {
                    EmptyStateView(symbol: "server.rack", title: "No media servers",
                                   message: "Add your Jellyfin, Emby or Plex server to browse and play your own library here.")
                        .frame(maxHeight: 360)
                    NavigationLink("Add a server") { MediaServersSettingsView() }
                        .buttonStyle(PrimaryPillStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.connections) { connection in
                        MediaServerLibrariesSection(connection: connection)
                    }
                    if Studio.library, isPane {
                        Section { NavigationLink("Manage media servers") { MediaServersSettingsView() }.foregroundStyle(Color.ink) }.harborRows()
                    }
                }
                .harborList()
                .libraryScroll()
            }
        }
        .harborBackground()
        .navigationTitle("Media servers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.connections.isEmpty, !(Studio.library && isPane) {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { MediaServersSettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Manage media servers")
                }
            }
        }
    }
}

private struct MediaServerLibrariesSection: View {
    let connection: MediaServerConnection
    @State private var libraries: [MediaServerLibrary]?
    @State private var failure: String?

    var body: some View {
        Section {
            if let libraries {
                if libraries.isEmpty {
                    Text("No movie or show libraries on this server.").font(.footnote).foregroundStyle(Color.inkMuted)
                }
                ForEach(libraries) { library in
                    NavigationLink {
                        MediaServerLibraryView(connection: connection, library: library)
                    } label: {
                        Label(library.name, systemImage: library.kind == .series ? "tv" : library.kind == .movie ? "film" : "square.stack")
                            .foregroundStyle(Color.ink)
                    }
                }
            } else if let failure {
                StatusLine(kind: .failure, text: failure)
                Button("Try again") { Task { await load() } }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Loading libraries…").font(.footnote).foregroundStyle(Color.inkMuted)
                }
            }
        } header: {
            SettingsHeader(Studio.on ? "\(connection.name), \(connection.provider.name)" : "\(connection.name) · \(connection.provider.name)")
        }
        .harborRows()
        .task { if libraries == nil { await load() } }
    }

    private func load() async {
        failure = nil
        do {
            libraries = try await MediaServerStore.shared.client(for: connection).libraries()
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: - Library grid

@MainActor
@Observable
private final class MediaServerLibraryModel {
    let connection: MediaServerConnection
    let library: MediaServerLibrary
    private(set) var items: [MediaServerItem] = []
    private(set) var total = 0
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var failure: String?
    private var term = ""
    private var generation = 0

    init(connection: MediaServerConnection, library: MediaServerLibrary) {
        self.connection = connection; self.library = library
    }

    var canLoadMore: Bool { hasLoaded && items.count < total && !isLoading }

    func reload(search: String) async {
        term = search
        generation += 1
        items = []; total = 0; hasLoaded = false
        isLoading = false
        await loadMore()
    }

    func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        failure = nil
        let mine = generation
        defer { if mine == generation { isLoading = false } }
        do {
            let client = try MediaServerStore.shared.client(for: connection)
            let page = try await client.items(in: library, start: items.count, search: term)
            guard mine == generation else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            // An empty page ends the list even when the reported total is larger.
            total = page.items.isEmpty ? items.count : page.total
            hasLoaded = true
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard mine == generation else { return }
            failure = error.localizedDescription
            hasLoaded = true
        }
    }
}

struct MediaServerLibraryView: View {
    @State private var model: MediaServerLibraryModel
    @State private var search = ""

    init(connection: MediaServerConnection, library: MediaServerLibrary) {
        _model = State(initialValue: MediaServerLibraryModel(connection: connection, library: library))
    }

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            if let failure = model.failure, model.items.isEmpty {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load this library", message: failure,
                               actionTitle: "Try again") { Task { await model.reload(search: search) } }
                    .frame(minHeight: 380)
            } else if model.items.isEmpty && model.hasLoaded {
                EmptyStateView(symbol: search.isEmpty ? "tray" : "magnifyingglass",
                               title: search.isEmpty ? "Nothing here yet" : "No matches",
                               message: search.isEmpty ? "This library has no movies or shows."
                                                       : "Nothing in \(model.library.name) matches “\(search)”.")
                    .frame(minHeight: 380)
            } else {
                if Studio.on, model.items.isEmpty { LibrarySkeleton().padding(.top, 8) }
                LazyVGrid(columns: columns, spacing: Studio.on ? 22 : 16) {
                    if model.items.isEmpty, !Studio.on {
                        ForEach(0..<12, id: \.self) { _ in Skeleton().aspectRatio(2 / 3, contentMode: .fit) }
                    }
                    ForEach(model.items) { item in
                        NavigationLink {
                            MediaServerItemView(item: item)
                        } label: {
                            MediaServerPosterCell(item: item)
                        }
                        .buttonStyle(.pressScale)
                        .onAppear {
                            if item.id == model.items.last?.id, model.canLoadMore { Task { await model.loadMore() } }
                        }
                    }
                }
                .padding(.horizontal, Spacing.page)
                .padding(.top, 8)
                .padding(.bottom, Studio.on ? 28 : 0)
                if model.isLoading && !model.items.isEmpty { ProgressView().padding(.vertical, 18) }
            }
        }
        .harborBackground()
        .navigationTitle(model.library.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search \(model.library.name)")
        .task(id: search) {
            // Debounce typing; the first load runs straight away.
            if model.hasLoaded { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            await model.reload(search: search)
        }
    }
}

private struct MediaServerPosterCell: View {
    let item: MediaServerItem

    var body: some View {
        Group { if Studio.on { studio } else { classic } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([item.title, item.year.map(String.init), item.played ? "Watched" : nil].compactMap { $0 }.joined(separator: ", "))
    }

    private var studio: some View {
        VStack(alignment: .leading, spacing: 8) {
            MediaServerImage(connectionId: item.connectionId, path: item.posterPath, symbol: item.kind == .series ? "tv" : "film")
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topLeading) { if item.played { LibraryCheck().padding(6) } }
                .overlay(alignment: .bottom) {
                    if !item.played, item.fraction > 0.02 { StudioProgressLine(fraction: item.fraction, height: 3).padding(8) }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.art, style: .continuous))
            StudioCardText(title: item.title, detail: [item.year.map(String.init), item.kind == .series ? "Series" : "Movie"].compactMap { $0 }.joined(separator: ", "))
        }
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 6) {
            MediaServerImage(connectionId: item.connectionId, path: item.posterPath,
                             symbol: item.kind == .series ? "tv" : "film")
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if item.played {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(Color.onAccent)
                            .padding(5).background(Color.accent, in: Circle()).padding(6)
                    }
                }
                .overlay(alignment: .bottom) {
                    if !item.played, item.fraction > 0.02 {
                        ProgressBar(fraction: item.fraction).padding(.horizontal, 8).padding(.bottom, 8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
            Text(item.title)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink)
                .lineLimit(2).multilineTextAlignment(.leading)
            if let year = item.year {
                Text(String(year)).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
            }
        }
    }
}

// MARK: - Detail

/// A light detail page: artwork, overview, Play, and the episode list for shows.
struct MediaServerItemView: View {
    @State private var item: MediaServerItem
    @State private var episodes: [MediaServerItem] = []
    @State private var season: Int?
    @State private var loadingEpisodes = false
    @State private var startingId: String?
    @State private var alert: String?

    private var store: MediaServerStore { MediaServerStore.shared }

    init(item: MediaServerItem) { _item = State(initialValue: item) }

    private var seasons: [Int] {
        let all = Set(episodes.compactMap(\.season))
        return all.filter { $0 != 0 }.sorted() + (all.contains(0) ? [0] : [])
    }

    private var visibleEpisodes: [MediaServerItem] {
        guard let season else { return episodes }
        return episodes.filter { $0.season == season }
    }

    /// What Play starts for a show: the first episode in progress, else the first unwatched, else the first.
    private var upNext: MediaServerItem? {
        let regular = episodes.filter { ($0.season ?? 0) != 0 }
        let pool = regular.isEmpty ? episodes : regular
        return pool.first { !$0.played && $0.positionMs > 15_000 } ?? pool.first { !$0.played } ?? pool.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                playButton
                if let overview = item.overview {
                    Text(overview).font(.system(size: 15)).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if item.kind == .series { episodeList }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 28)
        }
        .harborBackground()
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: store.revision) { await refresh() }
        .alert("Can't play this", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(alert ?? "") }
    }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 14) {
            MediaServerImage(connectionId: item.connectionId, path: item.posterPath,
                             symbol: item.kind == .series ? "tv" : "film")
                .frame(width: 112, height: 168)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Studio.on ? .clear : Color.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.display(24, weight: .medium)).foregroundStyle(Color.ink).lineLimit(3)
                Text(facts).font(.system(size: 13.5)).foregroundStyle(Color.inkMuted)
                if let connection = store.connection(item.connectionId) {
                    Label(Studio.on ? "\(connection.provider.name), \(connection.name)" : "\(connection.provider.name) · \(connection.name)", systemImage: "server.rack")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 10)
    }

    private var facts: String {
        var parts: [String] = []
        if let y = item.year { parts.append(String(y)) }
        if item.kind == .series {
            if !episodes.isEmpty { parts.append("\(episodes.count) episode\(episodes.count == 1 ? "" : "s")") }
        } else {
            if let ms = item.runtimeMs, ms > 0 { parts.append("\(Int((ms / 60_000).rounded())) min") }
            if let v = item.versions.first {
                if let r = v.resolution { parts.append(r) }
                if let s = v.sizeBytes, s > 0 { parts.append(s.byteString) }
            }
        }
        return parts.joined(separator: Studio.on ? ", " : " · ")
    }

    @ViewBuilder private var playButton: some View {
        let target = item.kind == .series ? upNext : item
        Button {
            if let target { play(target) }
        } label: {
            HStack(spacing: 8) {
                if startingId != nil, startingId == target?.id {
                    ProgressView().tint(.canvasBase)
                } else {
                    Image(systemName: "play.fill")
                }
                Text(playTitle(target))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PrimaryPillStyle())
        .disabled(target == nil || startingId != nil)
        .opacity(target == nil ? 0.5 : 1)
    }

    private func playTitle(_ target: MediaServerItem?) -> String {
        guard let target else { return item.kind == .series && !loadingEpisodes ? "No episodes" : "Play" }
        let resuming = !target.played && target.positionMs > 15_000
        if target.kind == .episode, let tag = target.episodeTag { return "\(resuming ? "Resume" : "Play") \(tag)" }
        return resuming ? "Resume from \((target.positionMs / 1000).clockString)" : "Play"
    }

    @ViewBuilder private var episodeList: some View {
        if seasons.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(seasons, id: \.self) { s in
                        Chip(title: s == 0 ? "Specials" : "Season \(s)", isSelected: season == s) {
                            withAnimation(.harbor()) { season = s }
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
        if loadingEpisodes && episodes.isEmpty {
            ForEach(0..<5, id: \.self) { _ in Skeleton().frame(height: 72) }
        }
        LazyVStack(spacing: Studio.on ? 0 : 10) {
            ForEach(visibleEpisodes) { episode in
                Button { play(episode) } label: { MediaServerEpisodeRow(episode: episode, isStarting: startingId == episode.id) }
                    .buttonStyle(.pressScale)
                    .disabled(startingId != nil)
            }
        }
    }

    private func refresh() async {
        guard let connection = store.connection(item.connectionId), let client = try? store.client(for: connection) else { return }
        if let fresh = try? await client.item(item.id) { item = fresh }
        guard item.kind == .series else { return }
        loadingEpisodes = episodes.isEmpty
        defer { loadingEpisodes = false }
        do {
            episodes = try await client.episodes(of: item)
            if season == nil || !seasons.contains(season ?? -1) { season = upNext?.season ?? seasons.first }
        } catch is CancellationError {
        } catch {
            if episodes.isEmpty { alert = error.localizedDescription }
        }
    }

    private func play(_ target: MediaServerItem) {
        guard startingId == nil else { return }
        startingId = target.id
        Haptics.tap()
        Task {
            defer { startingId = nil }
            do {
                let req = try await store.playbackRequest(for: target, siblings: target.kind == .episode ? episodes : [])
                PlayerPresenter.shared.play(req)
            } catch is CancellationError {
            } catch {
                Haptics.warn()
                alert = error.localizedDescription
            }
        }
    }
}

private struct MediaServerEpisodeRow: View {
    let episode: MediaServerItem
    var isStarting: Bool

    var body: some View {
        Group { if Studio.on { studio } else { classic } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(episode.episodeTag ?? ""). \(episode.title)\(episode.played ? ". Watched" : "")")
            .accessibilityAddTraits(.isButton)
    }

    private var studioDetail: String? {
        let parts = [episode.runtimeMs.flatMap { $0 > 0 ? "\(Int(($0 / 60_000).rounded())) min" : nil }, episode.played ? "Watched" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private var studio: some View {
        HStack(spacing: 14) {
            MediaServerImage(connectionId: episode.connectionId, path: episode.posterPath, symbol: "tv", maxPoints: 240)
                .frame(width: 128, height: 72)
                .clipped()
                .overlay(alignment: .bottom) {
                    if !episode.played, episode.fraction > 0.02 { StudioProgressLine(fraction: episode.fraction, height: 3).padding(7) }
                }
                .overlay { if isStarting { ProgressView().tint(.white).padding(10).background(Studio.onArt, in: Circle()) } }
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.episode.map { "\($0). \(episode.title)" } ?? episode.title)
                    .font(.studio(Studio.bodySize, .medium)).foregroundStyle(episode.played ? Color.inkMuted : Color.ink)
                    .lineLimit(2).multilineTextAlignment(.leading)
                if let studioDetail { Text(studioDetail).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if episode.played { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle) }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private var classic: some View {
        HStack(spacing: 12) {
            MediaServerImage(connectionId: episode.connectionId, path: episode.posterPath, symbol: "tv", maxPoints: 200)
                .frame(width: 112, height: 63)
                .clipped()
                .overlay(alignment: .bottom) {
                    if !episode.played, episode.fraction > 0.02 {
                        ProgressBar(fraction: episode.fraction).padding(.horizontal, 6).padding(.bottom, 6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(episode.episode.map { "\($0). \(episode.title)" } ?? episode.title)
                    .font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Color.ink)
                    .lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if let ms = episode.runtimeMs, ms > 0 { Text("\(Int((ms / 60_000).rounded())) min") }
                    if episode.played { Label("Watched", systemImage: "checkmark.circle.fill").foregroundStyle(Color.success) }
                }
                .font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if isStarting { ProgressView().tint(.ink) } else {
                    Image(systemName: "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.inkMuted)
                }
            }
            .frame(width: 28)
        }
        .padding(10)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
    }
}
