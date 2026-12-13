import Foundation
import UIKit

/// Drives the player without touch input: `HARNESS_SCRIPT="open:mkv,ready,wait:3,panel:tracks,state"`.
@MainActor
enum HarnessScript {
    static func runFromEnvironment() async {
        guard let script = ProcessInfo.processInfo.environment["HARNESS_SCRIPT"], !script.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(800))
        for step in script.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            await run(step)
        }
        hlog("script done")
    }

    private static var vm: PlayerViewModel? { PlayerViewModel.current }

    static func state(_ tag: String = "state") {
        guard let vm else { hlog("\(tag): no player"); return }
        let audio = vm.audioTracks.map { "\($0.id):\($0.lang ?? "-"):\($0.codec ?? "-"):\($0.channels ?? 0)\($0.isSelected ? "*" : "")" }
        let subs = vm.subtitleTracks.map { "\($0.id):\($0.lang ?? "-"):\($0.title ?? "-")\($0.isExternal ? ":ext" : "")\($0.isSelected ? "*" : "")" }
        hlog("\(tag): phase=\(vm.phase) title=\(vm.title) | \(vm.subtitle ?? "") pos=\(String(format: "%.1f", vm.position)) dur=\(String(format: "%.1f", vm.duration)) paused=\(vm.isPaused) ended=\(vm.hasEnded) buffering=\(vm.isBuffering) speed=\(vm.speed) vol=\(vm.volume) size=\(Int(vm.videoSize.width))x\(Int(vm.videoSize.height)) source=\(vm.currentSourceID ?? "-") next=\(vm.hasNext) upNext=\(String(describing: vm.upNext)) seg=\(vm.segments.map { "\($0.kind.rawValue)[\(Int($0.start))-\(Int($0.end))]\($0.source.rawValue)" }) active=\(vm.activeSegment?.kind.rawValue ?? "-") chapters=\(vm.chapters.count) audio=\(audio) subs=\(subs) toast=\(vm.toast ?? "-") channel=\(vm.channelIndex) retries=\(vm.reconnectAttempt)")
    }

    private static func run(_ step: String) async {
        let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
        let name = parts[0], arg = parts.count > 1 ? parts[1] : ""
        hlog("step \(step)")
        switch name {
        case "wait":
            try? await Task.sleep(for: .seconds(Double(arg) ?? 1))
        case "open":
            if let request = HarnessStreams.request(arg) { PlayerPresenter.shared.play(request) }
            try? await Task.sleep(for: .milliseconds(700))
        case "ready":
            for _ in 0..<300 {
                if let vm, vm.isReady || vm.phase != .loading { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            state("ready")
        case "close":
            vm?.close()
            PlayerOrientation.leave()
            PlayerPresenter.shared.dismiss()
            try? await Task.sleep(for: .milliseconds(900))
        case "state": state()
        case "shot":
            // The host script watches the log for this marker and takes a screenshot.
            try? await Task.sleep(for: .milliseconds(350))
            hlog("SHOT \(arg)")
            try? await Task.sleep(for: .milliseconds(1500))
        case "seek": vm?.seek(to: Double(arg) ?? 0)
        case "seekby": vm?.seek(by: Double(arg) ?? 0)
        case "nearend": if let vm { vm.seek(to: vm.duration - (Double(arg) ?? 8)) }
        case "pause": vm?.pause()
        case "play": vm?.play()
        case "toggle": vm?.togglePlay()
        case "step": vm?.stepSeek(forward: arg != "b")
        case "panel": if let panel = PlayerViewModel.Panel(rawValue: arg) { vm?.open(panel) } else { vm?.closePanel() }
        case "controls": if arg == "hide" { if vm?.controlsVisible == true { vm?.toggleControls() } } else { vm?.showControls() }
        case "sub":
            guard let vm else { return }
            if arg == "off" { vm.selectSubtitle(nil) }
            else if arg == "ext" { if let first = vm.externalSubtitles.first { vm.selectExternalSubtitle(first) } }
            else if arg == "extbad" { if vm.externalSubtitles.count > 1 { vm.selectExternalSubtitle(vm.externalSubtitles[1]) } }
            else if let id = Int(arg), let track = vm.subtitleTracks.first(where: { $0.id == id }) { vm.selectSubtitle(track) }
        case "addsubs":
            vm?.addSubtitles([SubtitleTrack(id: "late-de", url: "https://example.invalid/late.srt", lang: "ger", label: "Late German")])
        case "audio":
            if let vm, let id = Int(arg), let track = vm.audioTracks.first(where: { $0.id == id }) { vm.selectAudio(track) }
        case "source":
            if let vm, let source = vm.sources.first(where: { $0.id == arg }) { vm.switchSource(source) }
        case "next": vm?.playNext()
        case "dismissnext": vm?.dismissUpNext()
        case "skip": vm?.skipActiveSegment()
        case "speed": vm?.setSpeed(Double(arg) ?? 1)
        case "aspect": if let mode = AspectMode(rawValue: arg) { vm?.setAspect(mode) }
        case "lock": vm?.setLocked(arg != "off")
        case "stats": vm?.setStats(arg != "off")
        case "volume": vm?.setVolume(Double(arg) ?? 100)
        case "brightness": vm?.setBrightness(Double(arg) ?? 0.5)
        case "boost": if arg == "off" { vm?.endBoost() } else { vm?.beginBoost() }
        case "zap": vm?.zap(by: Int(arg) ?? 1)
        case "retry": vm?.retry()
        case "sleep": vm?.setSleepTimer(arg == "end" ? .endOfEpisode : .minutes(Int(arg) ?? 15))
        case "scrub":
            if let vm { vm.beginScrub(); vm.scrub(to: Double(arg) ?? 0) }
        case "endscrub": vm?.endScrub()
        case "subscale": vm?.setSubtitleScale(Double(arg) ?? 1)
        case "subbox": vm?.setSubtitleBackground(arg != "off")
        case "autoskip": AppSettings.shared.autoSkipIntro = arg != "off"
        case "autonext": AppSettings.shared.autoPlayNext = arg != "off"
        case "sublang": AppSettings.shared.subtitleLanguage = arg
        case "rotate":
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: arg == "portrait" ? .portrait : .landscape)) { _ in }
        default:
            hlog("unknown step \(step)")
        }
    }
}
