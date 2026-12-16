import Foundation
import Observation

/// Immutable snapshot of every channel the UI can show, in playlist order.
struct LiveCatalog: Sendable {
    var channels: [LiveChannel] = []
    /// Groups in first-seen order, including hidden ones.
    var groups: [LiveGroup] = []
    var index: [String: Int] = [:]

    static let empty = LiveCatalog()

    static func build(order: [String], channels: [String: [LiveChannel]]) -> LiveCatalog {
        var all: [LiveChannel] = []
        all.reserveCapacity(order.reduce(0) { $0 + (channels[$1]?.count ?? 0) })
        for id in order { all.append(contentsOf: channels[id] ?? []) }
        var groupIndex: [String: Int] = [:]
        var groups: [LiveGroup] = []
        var index: [String: Int] = [:]
        index.reserveCapacity(all.count)
        for (i, ch) in all.enumerated() {
            index[ch.id] = i
            if let g = groupIndex[ch.group] { groups[g].count += 1 }
            else { groupIndex[ch.group] = groups.count; groups.append(LiveGroup(name: ch.group, count: 1)) }
        }
        return LiveCatalog(channels: all, groups: groups, index: index)
    }

    func channel(_ id: String) -> LiveChannel? { index[id].map { channels[$0] } }

    /// A non-empty search looks across every visible group, whatever chip is selected.
    func filtered(_ filter: LiveFilter, search: String, favourites: [String], recents: [String],
                  hidden: Set<String>) -> [LiveChannel] {
        let needle = LiveTVText.fold(search.trimmingCharacters(in: .whitespaces))
        if !needle.isEmpty {
            let asNumber = Int(needle)
            return channels.filter {
                !hidden.contains($0.group) && ($0.searchKey.contains(needle) || (asNumber != nil && $0.number == asNumber))
            }
        }
        switch filter {
        case .all: return hidden.isEmpty ? channels : channels.filter { !hidden.contains($0.group) }
        case .favourites: return favourites.compactMap(channel)
        case .recents: return recents.compactMap(channel)
        case .group(let name): return channels.filter { $0.group == name }
        }
    }
}

enum LiveLayout: String, Codable, Sendable { case list, grid }

/// Live TV state: playlists, channels, favourites, guide. One instance for the app.
@MainActor
@Observable
final class LiveTVStore {
    static let shared = LiveTVStore()

    static let playlistMaxAge: TimeInterval = 12 * 3600
    static let guideMaxAge: TimeInterval = 6 * 3600
    private static let maxRecents = 30

    // MARK: Observed state

    private(set) var playlists: [LivePlaylist] = []
    private(set) var catalog = LiveCatalog.empty
    /// Bumps whenever `catalog` or the hidden groups change.
    private(set) var catalogRevision = 0
    private(set) var favouriteIDs: Set<String> = []
    private(set) var favouritesRevision = 0
    private(set) var recentIDs: [String] = []
    private(set) var hiddenGroups: Set<String> = []
    var layout: LiveLayout = .list { didSet { if layout != oldValue { saveState() } } }
    /// Limits the catalog to one playlist; nil shows all of them.
    private(set) var activePlaylistID: String?
    /// True once cached channels have been read from disk.
    private(set) var isReady = false
    private(set) var loadingPlaylists: Set<String> = []
    private(set) var playlistErrors: [String: LiveTVError] = [:]
    private(set) var guideLoading: Set<String> = []
    private(set) var guideErrors: [String: LiveTVError] = [:]
    /// Bumps whenever guide data changes; views that show programmes depend on it.
    private(set) var guideRevision = 0
    /// Set when a channel can't be started (bad address, missing sign-in details).
    var playbackError: LiveTVError?

    // MARK: Unobserved storage

    @ObservationIgnored private var favouriteOrder: [String] = []
    @ObservationIgnored private var channelsByPlaylist: [String: [LiveChannel]] = [:]
    @ObservationIgnored private var guides: [String: EPGIndex] = [:]
    @ObservationIgnored private var guideKeyMemo: [String: String] = [:]
    @ObservationIgnored private var guideMissMemo: Set<String> = []
    @ObservationIgnored private var shortGuide: [String: [EPGProgramme]] = [:]
    @ObservationIgnored private var shortGuideRequested: [String: Date] = [:]
    @ObservationIgnored private var shortGuideInFlight = 0
    @ObservationIgnored private var guideBumpScheduled = false
    @ObservationIgnored private var secrets: [String: String] = [:]
    @ObservationIgnored private var bootstrapTask: Task<Void, Never>?
    @ObservationIgnored private var catalogGeneration = 0

    private struct SavedState: Codable {
        var favourites: [String] = []
        var recents: [String] = []
        var hiddenGroups: [String] = []
        var layout: LiveLayout = .list
        var activePlaylistID: String?
    }

    private struct ChannelCache: Codable {
        var channels: [LiveChannel]
    }

    private enum Files {
        static let playlists = "livetv-playlists.json"
        static let state = "livetv-state.json"
        static func channels(_ id: String) -> String { "livetv-channels-\(id).json" }
        static func guide(_ id: String) -> String { "livetv-guide-\(id).json" }
        static func source(_ id: String) -> String { "livetv-source-\(id).m3u" }
    }

    private init() {
        playlists = Storage.load([LivePlaylist].self, from: Files.playlists) ?? []
        let state = Storage.load(SavedState.self, from: Files.state) ?? SavedState()
        favouriteOrder = state.favourites
        favouriteIDs = Set(state.favourites)
        recentIDs = state.recents
        hiddenGroups = Set(state.hiddenGroups)
        layout = state.layout
        activePlaylistID = playlists.contains { $0.id == state.activePlaylistID } ? state.activePlaylistID : nil
    }

    // MARK: Launch

    /// Reads cached channels and guides, then refreshes anything stale. Safe to call repeatedly;
    /// `LiveTVView` calls it on appear, and the app shell may call it at launch to warm things up.
    func bootstrap() async {
        if let bootstrapTask { await bootstrapTask.value; return }
        let task = Task { await self.performBootstrap() }
        bootstrapTask = task
        await task.value
    }

    private func performBootstrap() async {
        let ids = playlists.map(\.id)
        let cached = await Task.detached(priority: .userInitiated) { () -> [String: [LiveChannel]] in
            var out: [String: [LiveChannel]] = [:]
            for id in ids {
                guard var list = Storage.load(ChannelCache.self, from: Files.channels(id))?.channels else { continue }
                for i in list.indices { list[i].playlistID = id }
                out[id] = list
            }
            return out
        }.value
        for (id, list) in cached where channelsByPlaylist[id] == nil { channelsByPlaylist[id] = list }
        await rebuildCatalog()
        isReady = true

        let cachedGuides = await Task.detached(priority: .utility) { () -> [String: EPGIndex] in
            var out: [String: EPGIndex] = [:]
            for id in ids { if let g = Storage.load(EPGIndex.self, from: Files.guide(id)) { out[id] = g } }
            return out
        }.value
        for (id, guide) in cachedGuides where guides[id] == nil { guides[id] = guide }
        if !cachedGuides.isEmpty { guideDidChange() }

        refreshStale()
    }

    /// Refreshes playlists older than 12 hours and guides older than 6. Call when the app returns to the foreground.
    func refreshStale() {
        guard isReady else { return }
        let now = Date()
        for playlist in playlists {
            let age = playlist.fetchedAt.map { now.timeIntervalSince($0) } ?? .infinity
            let missing = channelsByPlaylist[playlist.id] == nil
            if missing || (age > Self.playlistMaxAge && playlist.kind != .m3uFile) {
                Task { await self.refresh(playlist.id) }
            } else {
                let guideAge = playlist.epgFetchedAt.map { now.timeIntervalSince($0) } ?? .infinity
                if guideAge > Self.guideMaxAge { Task { await self.refreshGuide(playlist.id) } }
            }
        }
    }

    // MARK: Derived state

    var isLoading: Bool { !loadingPlaylists.isEmpty }
    var isGuideLoading: Bool { !guideLoading.isEmpty }
    var hasGuide: Bool { _ = guideRevision; return !guides.isEmpty }

    /// Groups shown as chips: playlist order, hidden ones removed.
    var visibleGroups: [LiveGroup] { catalog.groups.filter { !hiddenGroups.contains($0.name) } }

    func playlist(_ id: String) -> LivePlaylist? { playlists.first { $0.id == id } }

    /// Whether an M3U link is already among the playlists.
    func hasPlaylist(at url: String) -> Bool {
        let host = URL(string: url)?.host
        return playlists.contains { $0.kind == .m3uURL && $0.host == host && secret(for: $0.id) == url }
    }

    /// Playlists whose last refresh failed, in display order.
    var failedPlaylists: [(playlist: LivePlaylist, error: LiveTVError)] {
        playlists.compactMap { p in playlistErrors[p.id].map { (p, $0) } }
    }

    /// Filtered channels, computed off the main thread (a 50k list takes a few milliseconds).
    func channels(for filter: LiveFilter, search: String) async -> [LiveChannel] {
        let catalog = catalog, favourites = favouriteOrder, recents = recentIDs, hidden = hiddenGroups
        if catalog.channels.count < 2000 {
            return catalog.filtered(filter, search: search, favourites: favourites, recents: recents, hidden: hidden)
        }
        return await Task.detached(priority: .userInitiated) {
            catalog.filtered(filter, search: search, favourites: favourites, recents: recents, hidden: hidden)
        }.value
    }

    private func rebuildCatalog() async {
        catalogGeneration += 1
        let generation = catalogGeneration
        let order = playlists.map(\.id).filter { activePlaylistID == nil || $0 == activePlaylistID }
        let source = channelsByPlaylist
        let built = await Task.detached(priority: .userInitiated) { LiveCatalog.build(order: order, channels: source) }.value
        guard generation == catalogGeneration else { return }
        catalog = built
        catalogRevision += 1
        guideKeyMemo.removeAll()
        guideMissMemo.removeAll()
    }

    func setActivePlaylist(_ id: String?) {
        guard id != activePlaylistID else { return }
        activePlaylistID = id
        saveState()
        Task { await rebuildCatalog() }
    }

    // MARK: Favourites, recents, hidden groups

    func isFavourite(_ channel: LiveChannel) -> Bool { favouriteIDs.contains(channel.id) }

    func toggleFavourite(_ channel: LiveChannel) {
        if favouriteIDs.remove(channel.id) != nil {
            favouriteOrder.removeAll { $0 == channel.id }
        } else {
            favouriteIDs.insert(channel.id)
            favouriteOrder.append(channel.id)
        }
        favouritesRevision += 1
        saveState()
    }

    private func noteWatched(_ channel: LiveChannel) {
        recentIDs.removeAll { $0 == channel.id }
        recentIDs.insert(channel.id, at: 0)
        if recentIDs.count > Self.maxRecents { recentIDs.removeLast(recentIDs.count - Self.maxRecents) }
        saveState()
    }

    func clearRecents() {
        recentIDs = []
        saveState()
    }

    func isHidden(_ group: String) -> Bool { hiddenGroups.contains(group) }

    func setGroup(_ group: String, hidden: Bool) {
        if hidden { hiddenGroups.insert(group) } else { hiddenGroups.remove(group) }
        catalogRevision += 1
        saveState()
    }

    func showAllGroups() {
        guard !hiddenGroups.isEmpty else { return }
        hiddenGroups = []
        catalogRevision += 1
        saveState()
    }

    private func saveState() {
        Storage.save(SavedState(favourites: favouriteOrder, recents: recentIDs, hiddenGroups: hiddenGroups.sorted(),
                                layout: layout, activePlaylistID: activePlaylistID), to: Files.state)
    }

    private func savePlaylists() { Storage.save(playlists, to: Files.playlists) }

    // MARK: Playlists

    /// Validates the draft by actually loading it. Throws a `LiveTVError` describing what went wrong.
    @discardableResult
    func addPlaylist(_ draft: LivePlaylistDraft) async throws -> LivePlaylist {
        let id = UUID().uuidString.lowercased()
        let made = try Self.makePlaylist(id: id, from: draft, existing: nil, existingSecret: nil)
        var playlist = made.0
        let secret = made.1
        if draft.kind == .m3uFile {
            guard let data = draft.fileData, !data.isEmpty else { throw LiveTVError.fileUnreadable }
            try? data.write(to: Storage.url(Files.source(id)), options: .atomic)
        }
        do {
            let loaded = try await Self.load(playlist, secret: secret)
            loaded.apply(to: &playlist)
            if let secret {
                LiveTVKeychain.set(secret, for: id)
                secrets[id] = secret
            }
            playlists.append(playlist)
            savePlaylists()
            await install(loaded.channels, for: id)
            Task { await self.refreshGuide(id, force: true) }
            return playlist
        } catch {
            Storage.remove(Files.source(id))
            throw LiveTVError.wrap(error)
        }
    }

    /// Applies edits. Connection details are re-validated; a blank password keeps the saved one.
    func updatePlaylist(_ id: String, with draft: LivePlaylistDraft) async throws {
        guard let existing = playlist(id) else { return }
        let oldSecret = secret(for: id)
        let made = try Self.makePlaylist(id: id, from: draft, existing: existing, existingSecret: oldSecret)
        var playlist = made.0
        let secret = made.1
        let sourceChanged = secret != oldSecret || playlist.server != existing.server || playlist.username != existing.username
            || (draft.kind == .m3uFile && draft.fileData != nil)
        let guideChanged = playlist.epgURL != existing.epgURL

        if sourceChanged {
            let sourceFile = Storage.url(Files.source(id))
            let previousFile = draft.kind == .m3uFile ? try? Data(contentsOf: sourceFile) : nil
            if draft.kind == .m3uFile, let data = draft.fileData { try? data.write(to: sourceFile, options: .atomic) }
            do {
                let loaded = try await Self.load(playlist, secret: secret)
                loaded.apply(to: &playlist)
                if let secret {
                    LiveTVKeychain.set(secret, for: id)
                    secrets[id] = secret
                }
                replace(playlist)
                playlistErrors[id] = nil
                await install(loaded.channels, for: id)
            } catch {
                if let previousFile { try? previousFile.write(to: sourceFile, options: .atomic) }
                throw LiveTVError.wrap(error)
            }
        } else {
            replace(playlist)
        }
        if sourceChanged || guideChanged { Task { await self.refreshGuide(id, force: true) } }
    }

    // MARK: Linked devices

    /// Channels of one playlist, whichever are showing; nil until they have been loaded.
    func loadedChannels(_ playlistID: String) -> [LiveChannel]? { channelsByPlaylist[playlistID] }

    /// A playlist with everything needed to sign in to it.
    func sharedDraft(_ id: String) -> LivePlaylistDraft? {
        guard let playlist = playlist(id), playlist.kind != .m3uFile, let secret = secret(for: id) else { return nil }
        var draft = LivePlaylistDraft()
        draft.kind = playlist.kind
        draft.name = playlist.name
        draft.epgURL = playlist.epgURL ?? ""
        if playlist.kind == .xtream {
            draft.server = playlist.server ?? ""
            draft.username = playlist.username ?? ""
            draft.password = secret
        } else {
            draft.url = secret
        }
        return draft
    }

    /// Adds or changes a playlist that already works on a linked device. Its channels load in their own time, so a
    /// provider that is down for a moment doesn't lose it.
    func adopt(_ draft: LivePlaylistDraft, as held: String?) {
        let id = held ?? UUID().uuidString.lowercased()
        guard let made = try? Self.makePlaylist(id: id, from: draft, existing: held.flatMap(playlist), existingSecret: nil) else { return }
        if let secret = made.1 {
            LiveTVKeychain.set(secret, for: id)
            secrets[id] = secret
        }
        if held == nil {
            playlists.append(made.0)
            savePlaylists()
        } else {
            replace(made.0)
        }
        Task { await refresh(id, forceGuide: true) }
    }

    func removePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        savePlaylists()
        channelsByPlaylist[id] = nil
        guides[id] = nil
        secrets[id] = nil
        playlistErrors[id] = nil
        guideErrors[id] = nil
        LiveTVKeychain.remove(id)
        Storage.remove(Files.channels(id))
        Storage.remove(Files.guide(id))
        Storage.remove(Files.source(id))
        let prefix = id + "::"
        favouriteOrder.removeAll { $0.hasPrefix(prefix) }
        favouriteIDs = Set(favouriteOrder)
        favouritesRevision += 1
        recentIDs.removeAll { $0.hasPrefix(prefix) }
        shortGuide = shortGuide.filter { !$0.key.hasPrefix(prefix) }
        if activePlaylistID == id { activePlaylistID = nil }
        saveState()
        guideDidChange()
        Task { await rebuildCatalog() }
    }

    /// Reloads one playlist. Returns false when it failed; the reason is in `playlistErrors`.
    /// The guide follows in the background: always when `forceGuide` is set, otherwise only if it is stale.
    @discardableResult
    func refresh(_ id: String, forceGuide: Bool = false) async -> Bool {
        guard var playlist = playlist(id), !loadingPlaylists.contains(id) else { return false }
        loadingPlaylists.insert(id)
        defer { loadingPlaylists.remove(id) }
        do {
            let loaded = try await Self.load(playlist, secret: secret(for: id))
            // The playlist may have been edited or removed while loading.
            guard let current = self.playlist(id) else { return false }
            playlist = current
            loaded.apply(to: &playlist)
            replace(playlist)
            playlistErrors[id] = nil
            await install(loaded.channels, for: id)
            Task { await self.refreshGuide(id, force: forceGuide) }
            return true
        } catch {
            playlistErrors[id] = LiveTVError.wrap(error)
            return false
        }
    }

    /// Pull to refresh: every playlist (or just the active one), then their guides.
    func refreshAll() async {
        let ids = playlists.map(\.id).filter { activePlaylistID == nil || $0 == activePlaylistID }
        await withTaskGroup(of: Void.self) { group in
            for id in ids { group.addTask { await self.refresh(id, forceGuide: true) } }
        }
    }

    private func replace(_ playlist: LivePlaylist) {
        guard let i = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[i] = playlist
        savePlaylists()
    }

    private func install(_ channels: [LiveChannel], for id: String) async {
        channelsByPlaylist[id] = channels
        Task.detached(priority: .utility) { Storage.save(ChannelCache(channels: channels), to: Files.channels(id)) }
        await rebuildCatalog()
    }

    private func secret(for id: String) -> String? {
        if let s = secrets[id] { return s }
        let s = LiveTVKeychain.get(id)
        secrets[id] = s
        return s
    }

    /// Turns form input into a playlist record plus the secret that belongs in the Keychain.
    private static func makePlaylist(id: String, from draft: LivePlaylistDraft, existing: LivePlaylist?,
                                     existingSecret: String?) throws -> (LivePlaylist, String?) {
        var playlist = existing ?? LivePlaylist(id: id, name: "", kind: draft.kind)
        playlist.kind = existing?.kind ?? draft.kind
        var secret: String?
        let name = draft.name.trimmingCharacters(in: .whitespaces)

        switch playlist.kind {
        case .m3uURL:
            let raw = draft.url.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty, let existingSecret {
                secret = existingSecret
            } else {
                guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                      let host = url.host, !host.isEmpty else { throw LiveTVError.invalidURL }
                playlist.host = host
                secret = url.absoluteString
            }
            playlist.name = name.isEmpty ? (playlist.host ?? "Playlist") : name
        case .xtream:
            let password = draft.password.isEmpty ? (existingSecret ?? "") : draft.password
            guard let creds = XtreamClient.credentials(server: draft.server, username: draft.username, password: password) else {
                throw draft.server.trimmingCharacters(in: .whitespaces).isEmpty || URLComponents(string: draft.server) == nil
                    ? LiveTVError.xtreamNotServer : LiveTVError.missingCredentials
            }
            playlist.server = creds.base
            playlist.username = creds.username
            secret = creds.password
            playlist.name = name.isEmpty ? (URLComponents(string: creds.base)?.host ?? "Xtream") : name
        case .m3uFile:
            if let fileName = draft.fileName { playlist.fileName = fileName }
            playlist.name = name.isEmpty ? (playlist.fileName.map { ($0 as NSString).deletingPathExtension } ?? "Imported playlist") : name
        }

        let guide = draft.epgURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if guide.isEmpty {
            playlist.epgURL = nil
        } else {
            guard let url = URL(string: guide), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  url.host != nil else { throw LiveTVError.invalidURL }
            playlist.epgURL = url.absoluteString
        }
        return (playlist, secret)
    }

    private struct Loaded: Sendable {
        var channels: [LiveChannel]
        var epgURLs: [String] = []
        var streamBase: String?
        var container: String?

        func apply(to playlist: inout LivePlaylist) {
            playlist.channelCount = channels.count
            playlist.detectedEPGURLs = epgURLs
            playlist.fetchedAt = Date()
            if let streamBase { playlist.streamBase = streamBase }
            if let container { playlist.container = container }
        }
    }

    /// Downloads and parses a playlist. Everything heavy happens off the main actor.
    private nonisolated static func load(_ playlist: LivePlaylist, secret: String?) async throws -> Loaded {
        let id = playlist.id
        switch playlist.kind {
        case .m3uURL:
            guard let secret, let url = URL(string: secret) else { throw LiveTVError.missingCredentials }
            let file = try await LiveTVNet.download(url, accept: "application/x-mpegurl, audio/x-mpegurl, text/plain, */*")
            defer { try? FileManager.default.removeItem(at: file) }
            let result = try await Task.detached(priority: .userInitiated) { () throws -> M3UParseResult in
                var data = try Data(contentsOf: file, options: .alwaysMapped)
                if Gzip.isGzipped(data) { data = try Gzip.inflate(data) }
                return M3UParser.parse(data, playlistID: id, baseURL: url)
            }.value
            guard !result.channels.isEmpty else { throw result.looksLikeHTML ? LiveTVError.notAPlaylist : LiveTVError.noChannels }
            var epg = result.epgURLs
            if epg.isEmpty { epg = Array(M3UParser.derivedEPGURLs(fromPlaylistURL: secret).prefix(1)) }
            return Loaded(channels: result.channels, epgURLs: epg)
        case .m3uFile:
            let file = Storage.url(Files.source(id))
            let result = try await Task.detached(priority: .userInitiated) { () throws -> M3UParseResult in
                guard var data = try? Data(contentsOf: file, options: .alwaysMapped) else { throw LiveTVError.fileUnreadable }
                if Gzip.isGzipped(data) { data = try Gzip.inflate(data) }
                return M3UParser.parse(data, playlistID: id)
            }.value
            guard !result.channels.isEmpty else { throw result.looksLikeHTML ? LiveTVError.notAPlaylist : LiveTVError.noChannels }
            return Loaded(channels: result.channels, epgURLs: result.epgURLs)
        case .xtream:
            guard let server = playlist.server, let username = playlist.username, let secret,
                  let creds = XtreamClient.credentials(server: server, username: username, password: secret) else {
                throw LiveTVError.missingCredentials
            }
            let account = try await XtreamClient.login(creds)
            let channels = try await Task.detached(priority: .userInitiated) {
                try await XtreamClient.liveChannels(creds, playlistID: id)
            }.value
            guard !channels.isEmpty else { throw LiveTVError.noChannels }
            return Loaded(channels: channels, streamBase: account.streamBase, container: account.container)
        }
    }

    // MARK: Guide

    /// Downloads the XMLTV guide for one playlist. Skipped when the cached copy is younger than 6 hours unless forced.
    func refreshGuide(_ id: String, force: Bool = false) async {
        guard let playlist = playlist(id), !guideLoading.contains(id) else { return }
        if !force, let fetched = playlist.epgFetchedAt, Date().timeIntervalSince(fetched) < Self.guideMaxAge, guides[id] != nil { return }
        let urls = guideURLs(for: playlist)
        guard !urls.isEmpty else {
            guideErrors[id] = nil
            return
        }
        guideLoading.insert(id)
        defer { guideLoading.remove(id) }
        let channels = channelsByPlaylist[id] ?? []
        // A typed address is the only source; advertised ones are merged; derived ones are tried until one works.
        let stopAtFirst = playlist.epgURL == nil && playlist.detectedEPGURLs.isEmpty
        do {
            let index = try await Self.loadGuide(urls: urls, channels: channels, stopAtFirst: stopAtFirst)
            guard var current = self.playlist(id) else { return }
            guides[id] = index
            guideErrors[id] = index.byChannel.isEmpty ? .guideUnavailable : nil
            current.epgFetchedAt = Date()
            current.epgProgrammeCount = index.programmeCount
            replace(current)
            guideDidChange()
            Task.detached(priority: .utility) { Storage.save(index, to: Files.guide(id)) }
        } catch {
            // Xtream panels without XMLTV still answer per-channel requests, so this is only worth
            // reporting when the user asked for a specific guide or nothing else can fill the gap.
            guideErrors[id] = playlist.kind == .xtream && playlist.epgURL == nil ? nil : LiveTVError.wrap(error)
        }
    }

    /// Refreshes every guide now (Settings → Refresh guide).
    func refreshAllGuides() async {
        let ids = playlists.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for id in ids { group.addTask { await self.refreshGuide(id, force: true) } }
        }
    }

    private func guideURLs(for playlist: LivePlaylist) -> [URL] {
        if let typed = playlist.epgURL, let url = URL(string: typed) { return [url] }
        if !playlist.detectedEPGURLs.isEmpty { return playlist.detectedEPGURLs.prefix(4).compactMap(URL.init(string:)) }
        if playlist.kind == .xtream, let server = playlist.server, let username = playlist.username,
           let password = secret(for: playlist.id),
           let creds = XtreamClient.credentials(server: server, username: username, password: password),
           let url = XtreamClient.xmltvURL(creds).flatMap(URL.init(string:)) {
            return [url]
        }
        return []
    }

    private nonisolated static func loadGuide(urls: [URL], channels: [LiveChannel], stopAtFirst: Bool) async throws -> EPGIndex {
        try await Task.detached(priority: .utility) { () throws -> EPGIndex in
            let filter = XMLTVChannelFilter(channels: channels)
            var merged = XMLTVResult()
            var firstError: Error?
            for url in urls {
                do {
                    let file = try await LiveTVNet.download(url, accept: "application/xml, text/xml, application/gzip, */*")
                    defer { try? FileManager.default.removeItem(at: file) }
                    let result = try XMLTVParser.parse(fileAt: file, filter: filter)
                    merged.merge(result)
                    if stopAtFirst, result.programmeCount > 0 { break }
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            if merged.programmeCount == 0, let firstError { throw firstError }
            return EPGIndex.build(programmes: merged.programmes, displayNames: merged.displayNames, fetchedAt: Date())
        }.value
    }

    private func guideDidChange() {
        guideKeyMemo.removeAll()
        guideMissMemo.removeAll()
        guideRevision += 1
    }

    /// Every known programme for a channel inside the cached window (2 h back, 36 h ahead), in time order.
    func programmes(for channel: LiveChannel) -> [EPGProgramme] {
        _ = guideRevision
        if let guide = guides[channel.playlistID] {
            if let key = guideKeyMemo[channel.id] {
                if let list = guide.byChannel[key] { return list }
            } else if !guideMissMemo.contains(channel.id) {
                if let key = guide.key(for: channel) {
                    guideKeyMemo[channel.id] = key
                    if let list = guide.byChannel[key] { return list }
                } else {
                    guideMissMemo.insert(channel.id)
                }
            }
        }
        return shortGuide[channel.id] ?? []
    }

    /// What is on now and what follows, in one lookup.
    func schedule(for channel: LiveChannel, at date: Date = Date()) -> (now: EPGProgramme?, next: EPGProgramme?) {
        let list = programmes(for: channel)
        guard !list.isEmpty else { return (nil, nil) }
        let found = EPGIndex.locate(list, at: Int(date.timeIntervalSince1970))
        return (found.current.map { list[$0] }, found.next.map { list[$0] })
    }

    func now(for channel: LiveChannel, at date: Date = Date()) -> EPGProgramme? { schedule(for: channel, at: date).now }
    func next(for channel: LiveChannel, at date: Date = Date()) -> EPGProgramme? { schedule(for: channel, at: date).next }

    /// How far through the current programme the channel is, 0...1. Nil when nothing is known.
    func progress(for channel: LiveChannel, at date: Date = Date()) -> Double? {
        now(for: channel, at: date)?.progress(at: date)
    }

    /// Xtream accounts without an XMLTV guide: asks the panel for the next few programmes of one channel.
    /// Rows call this as they appear; requests are debounced, capped at four at a time and cached for 30 minutes.
    func loadShortGuideIfNeeded(for channel: LiveChannel) async {
        guard let streamID = channel.streamID, let playlist = playlist(channel.playlistID), playlist.kind == .xtream,
              !guideLoading.contains(playlist.id) else { return }
        if let asked = shortGuideRequested[channel.id], Date().timeIntervalSince(asked) < 1800 { return }
        if let guide = guides[playlist.id], guide.key(for: channel) != nil { return }
        guard let server = playlist.server, let username = playlist.username, let password = secret(for: playlist.id),
              let creds = XtreamClient.credentials(server: server, username: username, password: password) else { return }

        // Let fast scrolling pass by before spending a request.
        try? await Task.sleep(for: .milliseconds(350))
        while shortGuideInFlight >= 4, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled, shortGuideRequested[channel.id].map({ Date().timeIntervalSince($0) >= 1800 }) ?? true else { return }
        shortGuideRequested[channel.id] = Date()
        shortGuideInFlight += 1
        let list = await XtreamClient.shortEPG(creds, streamID: streamID)
        shortGuideInFlight -= 1
        guard !list.isEmpty else { return }
        shortGuide[channel.id] = list
        scheduleGuideBump()
    }

    /// Coalesces bursts of per-channel results into one view update.
    private func scheduleGuideBump() {
        guard !guideBumpScheduled else { return }
        guideBumpScheduled = true
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            self.guideBumpScheduled = false
            self.guideRevision += 1
        }
    }

    // MARK: Playback

    /// The playable address for a channel. Xtream URLs are assembled here from the Keychain password.
    func streamURL(for channel: LiveChannel) -> URL? {
        if let streamID = channel.streamID, channel.url.isEmpty {
            guard let playlist = playlist(channel.playlistID), let username = playlist.username,
                  let base = playlist.streamBase ?? playlist.server, let password = secret(for: playlist.id) else { return nil }
            return XtreamClient.streamURL(base: base, username: username, password: password, streamID: streamID,
                                          container: playlist.container ?? "m3u8")
        }
        if let url = URL(string: channel.url) { return url }
        return channel.url.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }

    /// Starts playback. `list` is what the user is browsing; up to 200 channels around the tapped one
    /// are handed to the player so it can zap up and down.
    func play(_ channel: LiveChannel, in list: [LiveChannel]) {
        if TVRemoteCasting.shared.play(channel) { return noteWatched(channel) }
        guard let url = streamURL(for: channel) else {
            playbackError = channel.streamID != nil ? .missingCredentials : .invalidURL
            return
        }
        let now = Date()
        let position = list.firstIndex { $0.id == channel.id }
        var neighbours: [PlaybackChannel] = []
        var index = 0
        if let position {
            let lower = max(0, position - 100), upper = min(list.count, position + 100)
            neighbours.reserveCapacity(upper - lower)
            for candidate in list[lower..<upper] {
                guard let candidateURL = candidate.id == channel.id ? url : streamURL(for: candidate) else { continue }
                if candidate.id == channel.id { index = neighbours.count }
                neighbours.append(PlaybackChannel(id: candidate.id, name: candidate.name, logo: candidate.logoURL,
                                                  url: candidateURL, headers: candidate.headers,
                                                  nowPlaying: self.now(for: candidate, at: now)?.title))
            }
        } else {
            neighbours = [PlaybackChannel(id: channel.id, name: channel.name, logo: channel.logoURL, url: url,
                                          headers: channel.headers, nowPlaying: self.now(for: channel, at: now)?.title)]
        }
        noteWatched(channel)
        PlayerPresenter.shared.play(PlaybackRequest(
            url: url, headers: channel.headers, title: channel.name,
            subtitle: self.now(for: channel, at: now)?.title, artwork: channel.logoURL,
            isLive: true, channelNeighbors: neighbours, channelIndex: index))
    }

    // MARK: Cache

    /// Bytes used by cached channel lists and guides.
    func cacheSize() -> Int64 {
        var total: Int64 = 0
        for p in playlists {
            for name in [Files.channels(p.id), Files.guide(p.id)] {
                let size = (try? FileManager.default.attributesOfItem(atPath: Storage.url(name).path)[.size]) as? NSNumber
                total += size?.int64Value ?? 0
            }
        }
        return total + ChannelLogoCache.shared.diskUsage
    }

    /// Deletes cached channels, guides and logos, then downloads everything again. Playlists and favourites stay.
    func clearCache() async {
        for p in playlists {
            Storage.remove(Files.channels(p.id))
            Storage.remove(Files.guide(p.id))
        }
        ChannelLogoCache.shared.clear()
        guides.removeAll()
        shortGuide.removeAll()
        shortGuideRequested.removeAll()
        for i in playlists.indices {
            playlists[i].epgFetchedAt = nil
            playlists[i].epgProgrammeCount = 0
        }
        savePlaylists()
        guideDidChange()
        let ids = playlists.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for id in ids { group.addTask { await self.refresh(id, forceGuide: true) } }
        }
    }
}
