import SwiftUI
import UIKit

/// Touch surface under the controls: tap, double-tap, pan, pinch and long-press on the video.
struct PlayerGestureLayer: UIViewRepresentable {
    let vm: PlayerViewModel

    func makeUIView(context: Context) -> PlayerGestureView { PlayerGestureView(vm: vm) }
    func updateUIView(_ view: PlayerGestureView, context: Context) {}
}

final class PlayerGestureView: UIView, UIGestureRecognizerDelegate {
    private enum PanMode { case undecided, scrub, volume, brightness, zap, ignored }

    private let vm: PlayerViewModel
    private var panMode = PanMode.undecided
    private var panStartValue = 0.0
    private var pinchFired = false
    private let singleTap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let pan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let longPress = UILongPressGestureRecognizer()

    init(vm: PlayerViewModel) {
        self.vm = vm
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = false

        singleTap.addTarget(self, action: #selector(handleSingleTap))
        doubleTap.addTarget(self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        singleTap.require(toFail: doubleTap)
        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pinch.addTarget(self, action: #selector(handlePinch(_:)))
        longPress.addTarget(self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        for recognizer in [singleTap, doubleTap, pan, pinch, longPress] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var gesturesEnabled: Bool {
        AppSettings.shared.gestureControls && !vm.isLocked && vm.panel == nil && vm.phase == .playing
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === singleTap { return true }
        guard gesturesEnabled else { return false }
        if recognizer === pan {
            // Leave the screen edges to the system (Control Centre, home indicator, back swipe).
            let point = pan.location(in: self)
            return bounds.insetBy(dx: 24, dy: 28).contains(point)
        }
        return true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }

    // MARK: Taps

    @objc private func handleSingleTap() {
        if vm.panel != nil {
            vm.closePanel()
        } else {
            vm.toggleControls()
        }
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        let x = recognizer.location(in: self).x
        let third = bounds.width / 3
        if vm.canSeek, x < third {
            vm.stepSeek(forward: false)
        } else if vm.canSeek, x > third * 2 {
            vm.stepSeek(forward: true)
        } else {
            vm.togglePlay()
        }
    }

    // MARK: Pan

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        switch recognizer.state {
        case .began:
            panMode = .undecided
        case .changed:
            if panMode == .undecided {
                guard abs(translation.x) > 10 || abs(translation.y) > 10 else { return }
                let start = CGPoint(x: recognizer.location(in: self).x - translation.x,
                                    y: recognizer.location(in: self).y - translation.y)
                if abs(translation.x) > abs(translation.y) {
                    if vm.canSeek {
                        panMode = .scrub
                        vm.beginScrub()
                        panStartValue = vm.position
                    } else {
                        panMode = .ignored
                    }
                } else if vm.isLive, vm.channels.count > 1 {
                    panMode = .zap
                } else if start.x > bounds.midX {
                    panMode = .volume
                    panStartValue = vm.isMuted ? 0 : vm.volume
                } else {
                    panMode = .brightness
                    panStartValue = vm.brightness
                }
                // Count the travel from where the direction was decided, so nothing jumps.
                recognizer.setTranslation(.zero, in: self)
                return
            }
            switch panMode {
            case .scrub:
                // A full-width swipe covers two minutes, or a quarter of a long film (max ten minutes).
                let span = min(max(vm.duration * 0.25, 120), 600)
                vm.scrub(to: panStartValue + Double(translation.x / max(bounds.width, 1)) * span)
            case .volume:
                vm.setVolume(panStartValue - Double(translation.y / max(bounds.height * 0.7, 1)) * 100)
            case .brightness:
                vm.setBrightness(panStartValue - Double(translation.y / max(bounds.height * 0.7, 1)))
            default:
                break
            }
        case .ended:
            switch panMode {
            case .scrub: vm.endScrub()
            case .zap:
                let velocity = recognizer.velocity(in: self).y
                if abs(translation.y) > 50 || abs(velocity) > 600 { vm.zap(by: translation.y < 0 ? 1 : -1) }
            default: break
            }
            panMode = .undecided
        case .cancelled, .failed:
            if panMode == .scrub { vm.endScrub(commit: false) }
            panMode = .undecided
        default:
            break
        }
    }

    // MARK: Pinch / long press

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pinchFired = false
        case .changed where !pinchFired:
            if recognizer.scale > 1.12 {
                pinchFired = true
                vm.pinch(zoomIn: true)
            } else if recognizer.scale < 0.9 {
                pinchFired = true
                vm.pinch(zoomIn: false)
            }
        default:
            break
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began: vm.beginBoost()
        case .ended, .cancelled, .failed: vm.endBoost()
        default: break
        }
    }
}
