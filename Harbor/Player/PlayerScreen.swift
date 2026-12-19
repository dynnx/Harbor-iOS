import SwiftUI

/// The full-screen player. Present with
/// `.fullScreenCover(item: $presenter.current) { PlayerScreen(request: $0) }`.
struct PlayerScreen: View {
    @State private var vm: PlayerViewModel
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(request: PlaybackRequest) {
        _vm = State(wrappedValue: PlayerViewModel(request: request))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Behind the Metal surface: picture in picture can only take its picture from this layer.
            if let layer = vm.pipLayer {
                PiPLayerHost(layer: layer)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }

            if let layer = vm.surfaceLayer {
                PlayerSurface(layer: layer) { [vm] in vm.surfaceResized() }
                    .ignoresSafeArea()
                    .opacity(vm.surfaceHidden ? 0 : 1)
                    .accessibilityHidden(true)
            }

            PlayerGestureLayer(vm: vm)
                .ignoresSafeArea()

            if vm.pipActive {
                PlayerPiPPlaceholder(vm: vm)
                    .transition(.opacity)
            }

            if vm.phase == .loading {
                PlayerLoadingView(vm: vm, close: close)
                    .transition(.opacity)
            }

            PlayerFeedbackOverlay(vm: vm)

            if vm.controlsVisible && !vm.isLocked {
                PlayerControls(vm: vm, close: close)
                    .transition(.opacity)
            }

            // Subling's subtitles, bar and cards: over the controls, which take every touch that
            // isn't on one of Subling's own parts.
            if let overlay = vm.subling {
                SublingOverlayLayer(vm: vm, overlay: overlay)
                    .ignoresSafeArea()
            }

            PlayerPromptOverlay(vm: vm)
            TogetherChatOverlay(controlsVisible: vm.controlsVisible && !vm.isLocked)

            if vm.showStats {
                PlayerStatsOverlay(vm: vm)
                    .transition(.opacity)
            }

            if vm.isLocked {
                PlayerLockOverlay(vm: vm)
            }

            if case .failed(let message) = vm.phase {
                PlayerErrorView(vm: vm, message: message, close: close)
                    .transition(.opacity)
            }

            PlayerPanelHost(vm: vm)
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .harbor(0.3), value: vm.controlsVisible)
        .animation(.easeInOut(duration: 0.35), value: vm.phase)
        .animation(.easeInOut(duration: 0.2), value: vm.isLocked)
        .animation(.easeInOut(duration: 0.2), value: vm.showStats)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(action: handleKey)
        .onAppear {
            // SwiftUI can bring back the same view after taking it away. Its player is closed by then and stays so.
            if vm.closed, let request = PlayerPresenter.shared.current { vm = vm.successor(for: request) }
            PlayerOrientation.enter()
            vm.start()
            focused = true
        }
        .onDisappear {
            vm.close()
            // Another player that is coming up has already asked for its own orientation.
            if PlayerPresenter.shared.current == nil { PlayerOrientation.leave() }
        }
    }

    private func close() {
        if case .failed = vm.phase { PlayerPresenter.shared.lastFailed = true }
        vm.close()
        PlayerOrientation.leave()
        PlayerPresenter.shared.dismiss()
    }

    /// Hardware keyboard (iPad): space, arrows, F fill, M mute, Esc.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard !vm.isLocked else { return .ignored }
        switch press.key {
        case .space:
            vm.togglePlay()
        case .leftArrow:
            vm.stepSeek(forward: false)
        case .rightArrow:
            vm.stepSeek(forward: true)
        case .upArrow:
            vm.setVolume(vm.volume + 5)
        case .downArrow:
            vm.setVolume(vm.volume - 5)
        case .escape:
            if vm.panel != nil { vm.closePanel() } else { close() }
        default:
            switch press.characters.lowercased() {
            case "f": vm.cycleAspect()
            case "m": vm.toggleMute()
            default: return .ignored
            }
        }
        vm.showControls()
        return .handled
    }
}
