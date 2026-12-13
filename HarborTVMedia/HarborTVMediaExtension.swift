import ExtensionFoundation
import Foundation
import NowPlaying
import Observation

/// Puts what Harbor plays on the Apple TV on the iPhone's lock screen, and sends the buttons back to the TV.
/// The system runs this on its own, also while the Harbor app is closed.
@main
struct HarborTVMediaExtension: RemoteMediaSessionExtension {
    var configuration: RemoteMediaSessionExtensionConfiguration<Self> {
        RemoteMediaSessionExtensionConfiguration(extension: self)
    }

    func session(_ attributes: TVMediaAttributes) async throws -> TVMediaSession {
        TVMediaSession(attributes)
    }
}

@MainActor
@Observable
final class TVMediaSession: RemoteMediaSessionRepresentable {
    let id: String
    private var tvName: String
    private var state: TVRemoteState
    @ObservationIgnored private var follow: Task<Void, Never>?

    init(_ attributes: TVMediaAttributes) {
        id = attributes.id
        tvName = attributes.tvName
        state = attributes.state
        startFollowing()
    }

    deinit { follow?.cancel() }

    func update(_ attributes: TVMediaAttributes) {
        tvName = attributes.tvName
        state = attributes.state
        startFollowing()
    }

    // MARK: What the lock screen shows

    var content: (any MediaContentRepresentable)? {
        guard let player = state.player else { return nil }
        let artwork = player.artworkURL.map { url in
            Artwork(id: url.absoluteString) { _ in
                let (data, _) = try await URLSession.shared.data(from: url)
                return try ArtworkRepresentation(data: data)
            }
        }
        return GenericContent(id: player.videoId ?? player.sessionId, title: player.title, subtitle: player.subtitle,
                              type: .video, duration: player.live ? .live : .finite(player.duration), artwork: artwork)
    }

    var playbackSnapshot: MediaPlaybackSnapshot? {
        guard let player = state.player else { return MediaPlaybackSnapshot(state: .stopped) }
        let playback: MediaPlaybackSnapshot.PlaybackState = player.paused ? .paused
            : player.buffering == true ? .buffering : .playing(rate: Float(player.rate ?? 1))
        return MediaPlaybackSnapshot(state: playback, elapsedTime: player.position, timestamp: state.sampled)
    }

    var devices: [MediaDevice] {
        [MediaDevice(id: id, name: tvName, type: .setTopBox, capabilities: [])]
    }

    var commands: [MediaCommand] {
        guard let player = state.player else { return [] }
        var list: [MediaCommand] = [
            .play { try await self.send("play") },
            .pause { try await self.send("pause") },
            .togglePlayPause { try await self.send("toggle") },
        ]
        if !player.live {
            list.append(.skipBackward(preferredIntervals: [10]) { try await self.send("skip", -$0) })
            list.append(.skipForward(preferredIntervals: [10]) { try await self.send("skip", $0) })
            list.append(.seekToPosition { try await self.send("seek", $0) })
        }
        if player.hasNext == true { list.append(.next { try await self.send("next") }) }
        return list
    }

    // MARK: Talking to the TV

    private func send(_ command: String, _ value: Double? = nil) async throws {
        guard let target = TVRemoteVault.load(), target.id == id else { throw TVRemoteError.notPaired }
        do {
            state = try await TVRemoteAPI(target).command(command, value: value)
        } catch TVRemoteError.nothingPlaying {
            state.player = nil
        }
        startFollowing()
    }

    /// Keeps up with the Siri Remote for as long as the system leaves this process running.
    private func startFollowing() {
        follow?.cancel()
        follow = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled, failures < 5 {
                guard let id = self?.id, let since = self?.state.rev,
                      let target = TVRemoteVault.load(), target.id == id else { return }
                do {
                    let next = try await TVRemoteAPI(target).state(since: since)
                    guard !Task.isCancelled else { return }
                    self?.state = next
                    failures = 0
                    if next.player == nil { return }
                } catch is CancellationError {
                    return
                } catch {
                    failures += 1
                    try? await Task.sleep(for: .seconds(Double(failures) * 2))
                }
            }
        }
    }
}
