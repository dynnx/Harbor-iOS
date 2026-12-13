import Foundation

@MainActor
enum HarnessStreams {
    static let keys = ["hls", "mp4", "mkv", "series", "live", "channels", "bad", "badsource"]

    static let hls = URL(string: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8")!
    static let mp4 = URL(string: "https://media.w3.org/2010/05/sintel/trailer.mp4")!
    static let mkv = URL(string: "https://github.com/ietf-wg-cellar/matroska-test-files/raw/master/test_files/test5.mkv")!
    static let live = URL(string: "https://ireplay.tv/test/blender.m3u8")!
    static let live2 = URL(string: "https://ntv1.akamaized.net/hls/live/2014075/NASA-NTV1-HLS/master.m3u8")!
    static let bad = URL(string: "https://test-streams.mux.dev/does-not-exist/nothing.m3u8")!
    static let art = URL(string: "https://peach.blender.org/wp-content/uploads/title_anouncement.jpg")

    static func title(_ key: String) -> String {
        switch key {
        case "hls": "HLS — Big Buck Bunny"
        case "mp4": "MP4 — Sintel trailer"
        case "mkv": "MKV — multiple audio + subtitles"
        case "series": "Series episode (next, sources, subtitles, skip)"
        case "live": "Live HLS"
        case "channels": "Live with channel list"
        case "bad": "Broken URL"
        case "badsource": "Broken URL with sources"
        default: key
        }
    }

    /// A local SRT with a cue every two seconds, so external subtitles can be checked offline.
    static let subtitleFile: URL = {
        var text = ""
        func stamp(_ s: Int) -> String { String(format: "%02d:%02d:%02d,000", s / 3600, (s % 3600) / 60, s % 60) }
        for i in 0..<400 {
            text += "\(i + 1)\n\(stamp(i * 2)) --> \(stamp(i * 2 + 2))\nHarness subtitle line \(i + 1)\n\n"
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("harness.srt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }()

    static var subtitles: [SubtitleTrack] {
        [SubtitleTrack(id: "h-en-1", url: subtitleFile.absoluteString, lang: "eng", label: "Harness English"),
         SubtitleTrack(id: "h-es-1", url: "https://example.invalid/missing.srt", lang: "spa"),
         SubtitleTrack(id: "h-fr-1", url: "https://example.invalid/missing-fr.srt", lang: "fre")]
    }

    static func sources(current: String) -> [PlaybackSource] {
        [PlaybackSource(id: "hls", title: "1080p · HLS", detail: "Mux test stream · adaptive", isCurrent: current == "hls") {
            try await Task.sleep(for: .milliseconds(600))
            return (hls, [:])
        },
         PlaybackSource(id: "mp4", title: "480p · MP4", detail: "W3C · Sintel trailer", isCurrent: current == "mp4") {
            (mp4, ["X-Harness": "a,b"])
        },
         PlaybackSource(id: "dead", title: "4K · Dead link", detail: "Resolves, then 404s", isCurrent: false) {
            (bad, [:])
        },
         PlaybackSource(id: "throws", title: "720p · Resolver error", detail: "resolve() throws", isCurrent: false) {
            throw URLError(.badServerResponse)
        }]
    }

    static func episode(_ number: Int) -> PlaybackRequest {
        let media = MediaRef(metaId: "tt0903747", type: "series", videoId: "tt0903747:1:\(number)",
                             name: "Breaking Bad", season: 1, episode: number, episodeTitle: "Episode \(number)")
        var request = PlaybackRequest(url: number % 2 == 1 ? hls : mp4, title: "Breaking Bad",
                                      subtitle: "S1 · E\(number) — Episode \(number)")
        request.artwork = art
        request.media = media
        request.externalSubtitles = subtitles
        request.sources = sources(current: number % 2 == 1 ? "hls" : "mp4")
        if number < 4 {
            request.nextEpisode = {
                try? await Task.sleep(for: .milliseconds(400))
                return episode(number + 1)
            }
        }
        return request
    }

    static var channels: [PlaybackChannel] {
        [PlaybackChannel(id: "blender", name: "Blender Live", logo: nil, url: live, nowPlaying: "Test card loop"),
         PlaybackChannel(id: "bunny", name: "Bunny TV", logo: art, url: hls, nowPlaying: "Big Buck Bunny marathon"),
         PlaybackChannel(id: "dead", name: "Dead Channel", logo: nil, url: bad, nowPlaying: "Off air")]
    }

    static func request(_ key: String) -> PlaybackRequest? {
        switch key {
        case "hls":
            var r = PlaybackRequest(url: hls, title: "Big Buck Bunny", subtitle: "HLS test stream")
            r.artwork = art
            r.media = MediaRef(metaId: "tt1254207", type: "movie", videoId: "tt1254207", name: "Big Buck Bunny")
            return r
        case "mp4":
            var r = PlaybackRequest(url: mp4, title: "Sintel", subtitle: "Trailer")
            r.media = MediaRef(metaId: "tt1727587", type: "movie", videoId: "tt1727587", name: "Sintel")
            r.externalSubtitles = subtitles
            return r
        case "mkv":
            var r = PlaybackRequest(url: mkv, title: "Matroska test 5", subtitle: "Multiple audio and subtitle tracks")
            r.externalSubtitles = subtitles
            r.resumeAt = 12
            return r
        case "series":
            return episode(1)
        case "live":
            return PlaybackRequest(url: live, title: "Blender Live", subtitle: "Test card loop", isLive: true)
        case "channels":
            var r = PlaybackRequest(url: live, title: "Blender Live", subtitle: "Test card loop", isLive: true)
            r.channelNeighbors = channels
            r.channelIndex = 0
            return r
        case "bad":
            return PlaybackRequest(url: bad, title: "Broken stream", subtitle: "This should fail")
        case "badsource":
            var r = PlaybackRequest(url: bad, title: "Broken stream", subtitle: "With alternatives")
            r.sources = sources(current: "dead")
            return r
        default:
            return nil
        }
    }
}
