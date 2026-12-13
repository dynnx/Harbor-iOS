import SwiftUI
import UIKit

final class HarnessAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PlayerOrientation.mask ?? .allButUpsideDown
    }
}

@main
struct HarnessApp: App {
    @UIApplicationDelegateAdaptor(HarnessAppDelegate.self) private var delegate
    @State private var presenter = PlayerPresenter.shared

    init() {
        MPVPlayerEngine.verboseLogging = ProcessInfo.processInfo.environment["HARNESS_MPV_LOG"] == "1"
        PlayerPresenter.shared.reporter = HarnessReporter.shared
    }

    var body: some Scene {
        WindowGroup {
            HarnessList()
                .fullScreenCover(item: $presenter.current) { PlayerScreen(request: $0) }
                .preferredColorScheme(.dark)
                .task { await HarnessScript.runFromEnvironment() }
        }
    }
}

func hlog(_ text: String) {
    NSLog("[harness] %@", text)
}

@MainActor
final class HarnessReporter: PlaybackReporting {
    static let shared = HarnessReporter()
    func playbackProgress(media: MediaRef, position: Double, duration: Double) {
        hlog(String(format: "progress %@ %.1f/%.1f", media.videoId, position, duration))
    }
    func playbackEnded(media: MediaRef, position: Double, duration: Double, finished: Bool) {
        hlog(String(format: "ended %@ %.1f/%.1f finished=%@", media.videoId, position, duration, finished ? "true" : "false"))
    }
}

struct HarnessList: View {
    var body: some View {
        NavigationStack {
            List(HarnessStreams.keys, id: \.self) { key in
                Button(HarnessStreams.title(key)) {
                    if let request = HarnessStreams.request(key) { PlayerPresenter.shared.play(request) }
                }
            }
            .navigationTitle("Player Harness")
        }
    }
}
