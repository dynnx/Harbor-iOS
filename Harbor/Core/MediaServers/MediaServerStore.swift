import Foundation
import Observation

/// The user's home media servers: sign-in, browsing and playback with progress reported back.
@MainActor
@Observable
final class MediaServerStore: PlaybackReporting {
    static let shared = MediaServerStore()

    private static let fileName = "media-servers.json"
    /// `MediaRef.metaId` prefix that marks playback as coming from a media server.
    static let mediaPrefix = "mediaserver:"

    private(set) var connections: [MediaServerConnection] = []
    /// Bumped when playback ends, so open screens refresh watched state.
    private(set) var revision = 0

    private struct Session {
        var client: MediaServerClient
        var item: MediaServerItem
        var versionId: String
        var lastReport = Date.distantPast
    }

    @ObservationIgnored private var tokens: [String: String] = [:]
    @ObservationIgnored private var sessions: [String: Session] = [:]
    /// Whoever was receiving player progress before us (the library store).
    @ObservationIgnored private weak var downstream: PlaybackReporting?

    private init() {
        connections = Storage.load([MediaServerConnection].self, from: Self.fileName) ?? []
    }

    // MARK: Connections

    func connection(_ id: String) -> MediaServerConnection? { connections.first { $0.id == id } }

    private func token(for connection: MediaServerConnection) -> String? {
        if let t = tokens[connection.id] { return t }
        let t = MediaServerKeychain.get(connection.id)
        tokens[connection.id] = t
        return t
    }

    func client(for connection: MediaServerConnection) throws -> MediaServerClient {
        guard let token = token(for: connection) else { throw MediaServerError.missingToken }
        return MediaServerClient(connection, token: token)
    }

    /// Signs in and saves the server. `secret` is the password (Jellyfin / Emby) or the X-Plex-Token;
    /// only the resulting access token is kept, in the Keychain.
    @discardableResult
    func add(provider: MediaServerProvider, address: String, username: String, secret: String) async throws -> MediaServerConnection {
        let candidates = MediaServerClient.candidateOrigins(address, provider: provider)
        guard !candidates.isEmpty else { throw MediaServerError.badAddress }
        var lastError: Error = MediaServerError.badAddress
        for origin in candidates {
            let probe = MediaServerClient(provider: provider, origin: origin)
            do {
                let auth = provider == .plex
                    ? try await probe.authenticatePlex(token: secret.trimmingCharacters(in: .whitespacesAndNewlines))
                    : try await probe.authenticate(username: username.trimmingCharacters(in: .whitespaces), password: secret)
                let host = URL(string: origin)?.host ?? origin
                let connection = MediaServerConnection(id: UUID().uuidString, provider: provider,
                                                       name: auth.serverName?.nilIfEmpty ?? host, origin: origin,
                                                       userId: auth.userId, userName: auth.userName)
                guard MediaServerKeychain.set(auth.token, for: connection.id) else { throw MediaServerError.missingToken }
                tokens[connection.id] = auth.token
                // Signing in to the same server again replaces the old entry.
                for old in connections where old.origin == origin && old.provider == provider && old.userId == auth.userId {
                    remove(old.id)
                }
                connections.append(connection)
                save()
                return connection
            } catch let error as MediaServerError {
                // The server answered: wrong credentials won't get better on another address.
                if case .unauthorized = error { throw error }
                lastError = error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    func remove(_ id: String) {
        MediaServerKeychain.remove(id)
        tokens[id] = nil
        connections.removeAll { $0.id == id }
        sessions = sessions.filter { $0.value.client.connectionId != id }
        save()
    }

    private func save() { Storage.save(connections, to: Self.fileName) }

    // MARK: Playback

    /// Builds a direct-play request for a movie or episode. `siblings` are the show's episodes in
    /// order, used to chain into the next one.
    func playbackRequest(for item: MediaServerItem, siblings: [MediaServerItem] = []) async throws -> PlaybackRequest {
        guard let connection = connection(item.connectionId) else { throw MediaServerError.missingToken }
        let client = try client(for: connection)
        // Lists don't carry file details or fresh progress; ask for the item itself.
        var full = (try? await client.item(item.id)) ?? item
        full.seriesId = full.seriesId ?? item.seriesId
        full.seriesTitle = item.seriesTitle ?? full.seriesTitle
        full.imdbId = item.kind == .episode ? item.imdbId : (full.imdbId ?? item.imdbId)
        guard let version = full.versions.first, let url = client.streamURL(item: full, version: version) else {
            throw MediaServerError.noPlayableVersion
        }

        let metaId = Self.mediaPrefix + connection.id + ":" + full.id
        var req = PlaybackRequest(url: url, headers: client.playbackHeaders, title: full.seriesTitle ?? full.title)
        if full.kind == .episode {
            req.subtitle = [full.episodeTag, full.title].compactMap { $0 }.joined(separator: " — ").nilIfEmpty
        } else {
            req.subtitle = [full.year.map(String.init), "\(connection.provider.name) · \(connection.name)"]
                .compactMap { $0 }.joined(separator: " · ")
        }
        // Jellyfin and Emby serve artwork without sign-in; Plex artwork needs the token, so it is skipped here.
        let publicArt = connection.provider != .plex
        if publicArt { req.artwork = (full.backdropPath ?? full.posterPath).flatMap(client.url) }
        if AppSettings.shared.resumePlayback, !full.played, full.positionMs > 15_000, full.fraction < 0.95 {
            req.resumeAt = full.positionMs / 1000
        }
        req.media = MediaRef(metaId: metaId, type: full.kind == .episode ? "series" : "movie", videoId: metaId,
                             name: full.seriesTitle ?? full.title,
                             poster: publicArt ? full.posterPath.flatMap(client.url)?.absoluteString : nil,
                             background: nil, season: full.season, episode: full.episode,
                             episodeTitle: full.kind == .episode ? full.title : nil, imdbId: full.imdbId)
        if publicArt {
            req.externalSubtitles = version.subtitles.compactMap { s in
                guard let u = client.url(s.path) else { return nil }
                return SubtitleTrack(id: "server-\(s.id)", url: u.absoluteString, lang: s.language ?? "und", label: s.title)
            }
        }
        if let i = siblings.firstIndex(where: { $0.id == item.id }), i + 1 < siblings.count {
            let next = siblings[i + 1]
            req.nextEpisode = { try? await MediaServerStore.shared.playbackRequest(for: next, siblings: siblings) }
        }

        installReporter()
        sessions[metaId] = Session(client: client, item: full, versionId: version.id)
        let startMs = (req.resumeAt ?? 0) * 1000
        Task { await client.reportStart(item: full, versionId: version.id, positionMs: startMs) }
        return req
    }

    // MARK: Progress (PlaybackReporting)

    /// Puts this store in front of the app's progress reporter. Server playback is reported to the
    /// server; everything else is passed straight through.
    private func installReporter() {
        let presenter = PlayerPresenter.shared
        guard presenter.reporter !== self else { return }
        downstream = presenter.reporter
        presenter.reporter = self
    }

    func playbackProgress(media: MediaRef, position: Double, duration: Double) {
        guard media.metaId.hasPrefix(Self.mediaPrefix) else {
            downstream?.playbackProgress(media: media, position: position, duration: duration)
            return
        }
        guard var session = sessions[media.metaId], Date().timeIntervalSince(session.lastReport) >= 10 else { return }
        session.lastReport = Date()
        sessions[media.metaId] = session
        let s = session
        Task { await s.client.reportProgress(item: s.item, versionId: s.versionId, positionMs: position * 1000, durationMs: duration * 1000) }
    }

    func playbackEnded(media: MediaRef, position: Double, duration: Double, finished: Bool) {
        guard media.metaId.hasPrefix(Self.mediaPrefix) else {
            downstream?.playbackEnded(media: media, position: position, duration: duration, finished: finished)
            return
        }
        guard let s = sessions.removeValue(forKey: media.metaId) else { return }
        let done = finished || (duration > 0 && position / duration >= 0.9)
        Task {
            await s.client.reportProgress(item: s.item, versionId: s.versionId, positionMs: position * 1000,
                                          durationMs: duration * 1000, stopped: true)
            if done { await s.client.setWatched(item: s.item, watched: true) }
            revision += 1
        }
    }
}
