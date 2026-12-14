import UIKit

/// Orientation handling for the player.
///
/// Rotating into landscape works with no help from the app. Holding an orientation (rotation lock,
/// and keeping an iPhone in landscape while the player is up) needs the app delegate to return
/// `PlayerOrientation.mask` from `application(_:supportedInterfaceOrientationsFor:)`:
///
///     func application(_ application: UIApplication,
///                      supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
///         PlayerOrientation.mask ?? .allButUpsideDown   // or whatever the app normally supports
///     }
@MainActor
enum PlayerOrientation {
    /// Non-nil while the player wants to restrict rotation.
    private(set) static var mask: UIInterfaceOrientationMask?

    /// True while the player is on screen (the app delegate widens the supported set).
    private(set) static var active = false

    private static var forcedLandscape = false

    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// Called when the player appears: an iPhone held in portrait is turned to landscape.
    static func enter() {
        active = true
        guard isPhone, let scene else { return }
        if AppSettings.shared.startInLandscape, scene.effectiveGeometry.interfaceOrientation.isPortrait {
            forcedLandscape = true
            // The app browses in portrait; make UIKit re-read the supported set before asking.
            refresh(scene)
            Task { @MainActor in
                // The cover is still being presented when this runs, and UIKit refuses a rotation
                // until it has re-read the supported set, so keep asking for a moment.
                for _ in 0..<8 {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard forcedLandscape, let scene = self.scene else { return }
                    if scene.effectiveGeometry.interfaceOrientation.isLandscape { return }
                    refresh(scene)
                    request(.landscape, on: scene)
                }
            }
        }
    }

    /// Called when the player goes away: drop any lock and let an iPhone return to portrait.
    static func leave() {
        active = false
        mask = nil
        guard let scene else { return }
        refresh(scene)
        // Only undo our own rotation; a phone the user turned sideways stays as it is.
        if isPhone, forcedLandscape { request(.portrait, on: scene) }
        forcedLandscape = false
    }

    /// True while the manga reader, which may turn with the phone, is open.
    private(set) static var reading = false

    static func readerOpened(rotates: Bool) {
        reading = rotates
        guard let scene else { return }
        refresh(scene)
        if isPhone, !rotates, scene.effectiveGeometry.interfaceOrientation.isLandscape { request(.portrait, on: scene) }
        guard rotates else { return }
        Task { @MainActor in
            // The cover is still coming up when this runs, and only counts once it is there.
            for wait in [400, 600, 1000] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard reading, let scene = self.scene else { return }
                refresh(scene)
            }
        }
    }

    static func readerClosed() { readerOpened(rotates: false) }

    /// Locks to the orientation the interface is in now, or unlocks.
    static func setLocked(_ locked: Bool) {
        guard let scene else { return }
        if locked {
            switch scene.effectiveGeometry.interfaceOrientation {
            case .landscapeLeft: mask = .landscapeLeft
            case .landscapeRight: mask = .landscapeRight
            case .portraitUpsideDown: mask = .portraitUpsideDown
            default: mask = .portrait
            }
        } else {
            mask = nil
        }
        refresh(scene)
    }

    /// The request is refused while the full-screen cover is still being presented (the presenting
    /// controller only reports portrait for a moment), so try again a few times.
    private static func request(_ orientations: UIInterfaceOrientationMask, on scene: UIWindowScene, attempt: Int = 0) {
        generation += 1
        let current = generation
        refresh(scene)
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                guard attempt < 6, current == generation else { return }
                request(orientations, on: scene, attempt: attempt + 1)
            }
        }
    }

    private static var generation = 0

    private static func refresh(_ scene: UIWindowScene) {
        for window in scene.windows {
            var controller = window.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
        }
    }
}
