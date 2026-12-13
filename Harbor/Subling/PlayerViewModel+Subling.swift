import Foundation
import UIKit

/// Subling in the player: the overlay comes and goes with the setting, and what Subling asks of
/// the player (pause for a line, replay it, jump to another) goes through here.
extension PlayerViewModel {
    /// Subling can run over this video: the setting is on and it isn't live TV (nothing to read there).
    var sublingWanted: Bool { settings.sublingEnabled && !isLive && started && !closed && engine != nil }

    /// Creates or removes the overlay to match the setting. Cheap to call again.
    func updateSubling() {
        if sublingWanted {
            if subling == nil { subling = SublingOverlay(vm: self) }
        } else if let overlay = subling {
            subling = nil
            overlay.tearDown()
            SublingRuntime.shutdownIfIdle()
        }
    }

    /// The switch in the player's More panel: takes effect at once, playback carries on.
    func setSublingEnabled(_ on: Bool) {
        settings.sublingEnabled = on
        updateSubling()
        Haptics.select()
        showToast(on ? "Subling on" : "Subling off")
    }

    /// Subling pauses and resumes on its own (after a line, while a word is looked up): the same as
    /// the play button, without bringing Harbor's controls up over Subling's card.
    func sublingSetPaused(_ paused: Bool) {
        guard isReady, paused != isPaused || hasEnded else { return }
        if paused {
            isPaused = true
            engine?.set("pause", true)
            syncPiP()
            updateNowPlaying(force: true)
            reportProgress(force: true)
            UIApplication.shared.isIdleTimerDisabled = false
        } else {
            play()
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }

    func sublingSeek(to seconds: Double) {
        guard canSeek else { return }
        seek(to: seconds)
    }
}
