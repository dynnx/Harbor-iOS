import Foundation
import Observation

// Shared playback contract between the features that start playback (detail, live TV,
// continue watching) and the player screen. Nothing in here knows about mpv.

/// What is being played, for progress tracking, subtitles and skip-intro lookups.
struct MediaRef: Hashable, Codable {
    var metaId: String          // "tt0111161" or an addon-native id
    var type: String            // "movie" | "series" | "tv" | "channel" ...
    var videoId: String         // movie: same as metaId; series: "tt...:1:3"
    var name: String            // show or movie name
    var poster: String?
    var background: String?
    var season: Int?
    var episode: Int?
    var episodeTitle: String?
    var imdbId: String?
    var isAnime: Bool = false

    var isEpisode: Bool { season != nil && episode != nil }
}

/// One alternative source shown in the in-player stream switcher.
struct PlaybackSource: Identifiable {
    var id: String
    var title: String           // "4K · DV · HEVC"
    var detail: String          // "Torrentio · 14.2 GB · RD+"
    var isCurrent: Bool = false
    /// Resolves to a playable URL + request headers (may hit the network).
    var resolve: () async throws -> (url: URL, headers: [String: String])
}

struct PlaybackRequest: Identifiable {
    let id = UUID()
    var url: URL
    var headers: [String: String] = [:]
    /// Where the sound is, by the address of the picture, for sites that keep the two apart.
    var sounds: [URL: URL] = [:]
    var title: String
    var subtitle: String? = nil             // "S1 · E3 — Pilot"
    var artwork: URL? = nil                 // backdrop shown while loading
    var isLive: Bool = false
    var resumeAt: Double? = nil             // seconds
    var media: MediaRef? = nil
    var externalSubtitles: [SubtitleTrack] = []
    var sources: [PlaybackSource] = []
    /// Builds the request for the next episode, or nil at the end of the series.
    var nextEpisode: (() async -> PlaybackRequest?)? = nil
    /// The whole show, for the player's episode list.
    var episodes: [PlaybackEpisode] = []
    /// Live TV only: neighbouring channels for swipe / channel list. Index of the current one in `channelNeighbors`.
    var channelNeighbors: [PlaybackChannel] = []
    var channelIndex: Int = 0
}

/// One row of the player's episode list.
struct PlaybackEpisode: Identifiable {
    var id: String
    var season: Int
    var title: String
    var detail: String?
    var isCurrent: Bool
    var load: () async -> PlaybackRequest?
}

/// A lightweight channel entry for the in-player channel switcher.
struct PlaybackChannel: Identifiable, Hashable {
    var id: String
    var name: String
    var logo: URL?
    var url: URL
    var headers: [String: String] = [:]
    var nowPlaying: String? = nil
}

/// Receives progress from the player. Implemented by the library store.
@MainActor
protocol PlaybackReporting: AnyObject {
    func playbackProgress(media: MediaRef, position: Double, duration: Double)
    func playbackEnded(media: MediaRef, position: Double, duration: Double, finished: Bool)
}

/// Global entry point: `PlayerPresenter.shared.play(request)` presents the full-screen player.
@MainActor
@Observable
final class PlayerPresenter {
    static let shared = PlayerPresenter()
    var current: PlaybackRequest?
    weak var reporter: PlaybackReporting?

    func play(_ request: PlaybackRequest) { current = request }
    func dismiss() { current = nil }
}
