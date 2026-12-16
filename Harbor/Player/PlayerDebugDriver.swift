#if DEBUG
import Foundation
import UIKit

/// Scripted player actions for automated checks in the simulator, where nothing can touch the screen.
/// Launch with `-playerDebug "wait=2,scrub=120,wait=3,endscrub,pip,wait=5,state"`.
extension PlayerViewModel {
    func runDebugScriptIfNeeded() {
        guard !debugScriptStarted, let script = UserDefaults.standard.string(forKey: "playerDebug") else { return }
        debugScriptStarted = true
        Task { [weak self] in
            for step in script.split(separator: ",") {
                let parts = step.split(separator: "=", maxSplits: 1).map(String.init)
                let value = parts.count > 1 ? Double(parts[1]) ?? 0 : 0
                guard let self, !self.closed else { return }
                switch parts[0] {
                case "wait": try? await Task.sleep(for: .seconds(value))
                case "scrub":
                    self.showControls()
                    if !self.isScrubbing { self.beginScrub() }
                    self.scrub(to: value)
                case "endscrub": self.endScrub(commit: false)
                case "seek": self.seek(to: value)
                case "pause": self.pause()
                case "play": self.play()
                case "pip": self.togglePiP()
                case "controls": self.showControls()
                case "hide": if self.controlsVisible { self.toggleControls() }
                case "lock": self.setLocked(value != 0)
                case "panel": self.panel = parts.count > 1 ? Panel(rawValue: parts[1]) : nil
                case "subling": self.setSublingEnabled(value != 0)
                case "sid":
                    // 0 = off, n = the n-th subtitle track mpv knows (embedded and loaded files).
                    self.selectSubtitle(self.subtitleTracks.first { $0.id == Int(value) })
                case "extsub":
                    // The n-th of Harbor's own (addon) subtitles, loaded into mpv as when picked in the panel.
                    if self.externalSubtitles.indices.contains(Int(value)) { self.selectExternalSubtitle(self.externalSubtitles[Int(value)]) }
                case "slpress":
                    // slpress=<css selector>[@index]: a press inside Subling's overlay, e.g. slpress=.sl-primary .w@2
                    let bits = (parts.count > 1 ? parts[1] : "").components(separatedBy: "@")
                    let hit = await self.subling?.debugPress(bits[0], index: bits.count > 1 ? Int(bits[1]) ?? 0 : 0)
                    NSLog("[subling] press %@ -> %@", parts.count > 1 ? parts[1] : "", String(describing: hit))
                case "slpoint":
                    // slpoint=x:y → a press at that point of the overlay page.
                    let hit = await self.subling?.debugPress("@" + (parts.count > 1 ? parts[1] : "0:0").replacingOccurrences(of: ":", with: ","), index: 0)
                    NSLog("[subling] press at %@ -> %@", parts.count > 1 ? parts[1] : "", String(describing: hit))
                case "hit":
                    // hit=x:y → which view a touch at that point of the screen would go to.
                    let xy = (parts.count > 1 ? parts[1] : "").split(separator: ":").compactMap { Double($0) }
                    if xy.count == 2, let window = self.subling?.view.window ?? UIApplication.shared.connectedScenes
                        .compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) {
                        let view = window.hitTest(CGPoint(x: xy[0], y: xy[1]), with: nil)
                        var chain: [String] = []
                        var v = view
                        while let cur = v, chain.count < 4 { chain.append(String(describing: type(of: cur))); v = cur.superview }
                        NSLog("[subling] hit %@ -> %@", parts[1], chain.joined(separator: " < "))
                    }
                case "slstate":
                    let status = await self.subling?.status()
                    let text = status.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "none"
                    NSLog("[subling] state %@ | mpv subs %@", text, self.subtitleTracks.map { "\($0.id):\($0.lang ?? "?"):\($0.isSelected ? "sel" : "-")" }.joined(separator: ","))
                    if let dir = UserDefaults.standard.string(forKey: "sublingDebugDir") {
                        try? text.write(toFile: dir + "/state-\(Int(self.position)).json", atomically: true, encoding: .utf8)
                    }
                case "state": break
                case "background":
                    // As if iOS had just suspended and woken the app.
                    self.enteredBackground()
                    self.enteringForeground()
                case "fakeend":
                    // What mpv reports when the connection broke: the end of the file, long before the end.
                    self.playbackEnded()
                    NSLog("[pip] debug fakeend -> ended %d ready %d", self.hasEnded ? 1 : 0, self.isReady ? 1 : 0)
                default: break
                }
                NSLog("[pip] debug %@ -> pos %.1f paused %d pipActive %d starting %d possible %d surfaceHidden %d frameOutput %d preview %d bg %d",
                      String(step), self.position, self.isPaused ? 1 : 0, self.pipActive ? 1 : 0, self.pipStarting ? 1 : 0,
                      self.pipPossible ? 1 : 0, self.surfaceHidden ? 1 : 0, self.engine?.isFrameOutput == true ? 1 : 0,
                      self.scrubPreview == nil ? 0 : 1, self.inBackground ? 1 : 0)
            }
        }
    }
}
#endif
