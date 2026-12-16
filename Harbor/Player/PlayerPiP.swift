import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// Picture in picture for Harbor's own player.
///
/// The vendored libmpv (0.41) has no video output that draws into an `AVSampleBufferDisplayLayer`,
/// and picture in picture accepts nothing else. So while PiP is up the engine switches from its Metal
/// output to mpv's software renderer (`MPVPlayerEngine.setFrameOutput`) and the frames are enqueued
/// on a sample-buffer layer that sits behind the Metal surface in the player. Leaving PiP switches
/// back. Sound, subtitles, tracks and the position are untouched by either switch.
@MainActor
final class PlayerPiPController: NSObject {
    static let autoStartKey = "autoPictureInPicture"
    static var autoStartEnabled: Bool {
        UserDefaults.standard.object(forKey: autoStartKey) == nil || UserDefaults.standard.bool(forKey: autoStartKey)
    }
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    static var verboseLogging = UserDefaults.standard.bool(forKey: "pipLog")

    let displayLayer = AVSampleBufferDisplayLayer()
    private weak var vm: PlayerViewModel?
    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var timebase: CMTimebase?
    private var placeholderSize = CGSize.zero
    /// The PiP button was pressed and the window has not closed again yet.
    private var requested = false
    /// The user asked to go back to the full player (as opposed to closing the PiP window).
    private(set) var restoring = false
    /// Runs once, on the main thread, when the next frame has been enqueued.
    private var onNextFrame: (() -> Void)?
    private let frameLock = NSLock()
    nonisolated(unsafe) private var wantsFrameCallback = false
    /// What the PiP window asks about, readable from whatever thread AVKit calls on (under `frameLock`).
    nonisolated(unsafe) private var snapshot = (duration: 0.0, paused: true)

    init(vm: PlayerViewModel) {
        self.vm = vm
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        var created: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(),
                                        timebaseOut: &created)
        timebase = created
        displayLayer.controlTimebase = created

        let controller = AVPictureInPictureController(contentSource: makeSource())
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        // The system opens PiP by itself when a full-screen video's app is left. The only way to
        // honour "don't do that" is to leave the controller without a source until PiP is asked for.
        if !Self.autoStartEnabled { controller.contentSource = nil }
        self.controller = controller
        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            let possible = controller.isPictureInPicturePossible
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.log("possible = \(possible)")
                    self?.vm?.pipPossible = possible
                }
            }
        }
    }

    func invalidate() {
        possibleObservation?.invalidate()
        possibleObservation = nil
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
        controller?.delegate = nil
        controller = nil
        displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        vm = nil
    }

    var isActive: Bool { controller?.isPictureInPictureActive ?? false }

    private func makeSource() -> AVPictureInPictureController.ContentSource {
        .init(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
    }

    /// Attached: PiP can start (by the button, or by the system when the app is left).
    private func setSourceAttached(_ attached: Bool) {
        guard let controller, attached != (controller.contentSource != nil) else { return }
        if attached {
            controller.contentSource = makeSource()
        } else if !controller.isPictureInPictureActive {
            controller.contentSource = nil
        }
        log("source \(attached ? "attached" : "detached")")
    }

    func log(_ text: @autoclosure () -> String) {
        if Self.verboseLogging { NSLog("[pip] %@", text()) }
    }

    // MARK: State from the player

    /// Mirrors position, rate and whether automatic PiP may kick in. Cheap; called on every tick.
    func sync(position: Double, duration: Double, speed: Double, paused: Bool, ready: Bool) {
        frameLock.lock()
        snapshot = (duration, paused)
        frameLock.unlock()
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMTime(seconds: max(position, 0), preferredTimescale: 600))
            CMTimebaseSetRate(timebase, rate: paused ? 0 : speed)
        }
        let auto = Self.autoStartEnabled && ready && !paused
        if controller?.canStartPictureInPictureAutomaticallyFromInline != auto {
            controller?.canStartPictureInPictureAutomaticallyFromInline = auto
        }
        setSourceAttached(Self.autoStartEnabled || requested || isActive)
    }

    /// Pause state, duration or seekability changed: the PiP window's buttons need a refresh.
    func playbackStateChanged() {
        controller?.invalidatePlaybackState()
    }

    /// PiP takes its window shape from what the layer shows, so before any real frame exists the
    /// layer gets one black frame in the video's shape.
    func setVideoSize(_ size: CGSize) {
        guard size.width > 1, size.height > 1, size != placeholderSize, vm?.pipActive != true,
              vm?.engine?.isFrameOutput != true else { return }
        placeholderSize = size
        let scale = min(1, 480 / size.width)
        let width = max(Int(size.width * scale) & ~1, 2), height = max(Int(size.height * scale) & ~1, 2)
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary,
                                  &buffer) == kCVReturnSuccess, let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0, CVPixelBufferGetBytesPerRow(buffer) * height)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        enqueue(buffer)
    }

    // MARK: Frames

    /// Called by the engine on its render queue for every frame while PiP is up.
    nonisolated func enqueue(_ buffer: CVPixelBuffer) {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                     formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                 formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        // mpv already did the timing: show each frame the moment it arrives.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let renderer = displayLayer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)

        frameLock.lock()
        let notify = wantsFrameCallback
        wantsFrameCallback = false
        frameLock.unlock()
        if notify {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let callback = self.onNextFrame
                    self.onNextFrame = nil
                    callback?()
                }
            }
        }
    }

    /// Calls back once the next real frame is on the layer, or after `timeout` at the latest.
    func whenNextFrame(timeout: Double, _ action: @escaping () -> Void) {
        onNextFrame = action
        frameLock.lock()
        wantsFrameCallback = true
        frameLock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let callback = self.onNextFrame else { return }
                self.onNextFrame = nil
                callback()
            }
        }
    }

    // MARK: Start / stop

    /// The PiP button: makes PiP possible even when automatic PiP is switched off.
    func prepare() {
        requested = true
        setSourceAttached(true)
    }

    /// Opens the window. A freshly attached source needs a moment before PiP is possible, so this
    /// retries for up to 1.5 s before giving up.
    func start(attempt: Int = 0) {
        guard let controller, !controller.isPictureInPictureActive, vm?.pipStarting == true else { return }
        guard controller.isPictureInPicturePossible else {
            guard attempt < 15 else {
                log("start refused: not possible")
                requested = false
                vm?.pipFailedToStart()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                MainActor.assumeIsolated { self?.start(attempt: attempt + 1) }
            }
            return
        }
        restoring = false
        controller.startPictureInPicture()
    }

    /// PiP ended or never started: forget the button press.
    func finished() {
        requested = false
    }

    func stop() {
        guard let controller, controller.isPictureInPictureActive else { return }
        controller.stopPictureInPicture()
    }
}

extension PlayerPiPController: AVPictureInPictureControllerDelegate {
    /// AVKit calls its delegates on the main thread in practice, but does not promise to.
    nonisolated private func onMain(_ work: @escaping @MainActor (PlayerPiPController) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work(self) }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { work(self) } }
        }
    }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        onMain {
            $0.log("will start")
            $0.restoring = false
            $0.vm?.pipWillStart()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        onMain { $0.log("did start") }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        let reason = error.localizedDescription
        onMain {
            $0.log("failed to start: \(reason)")
            $0.vm?.pipFailedToStart()
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
                                                completionHandler: @escaping (Bool) -> Void) {
        // The player is still on screen underneath, so there is nothing to rebuild.
        onMain {
            $0.log("restore")
            $0.restoring = true
            completionHandler(true)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        onMain {
            $0.log("did stop (restoring=\($0.restoring))")
            $0.vm?.pipDidStop(restored: $0.restoring)
            $0.restoring = false
        }
    }
}

extension PlayerPiPController: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        onMain {
            $0.log("set playing \(playing)")
            playing ? $0.vm?.play() : $0.vm?.pause()
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        frameLock.lock()
        let duration = snapshot.duration
        frameLock.unlock()
        guard duration > 0 else {
            // An unbounded range makes the window show its live layout (no skip buttons, no bar).
            return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
        }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        frameLock.lock()
        defer { frameLock.unlock() }
        return snapshot.paused
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                                completion completionHandler: @escaping () -> Void) {
        let seconds = skipInterval.seconds
        onMain {
            $0.log("skip \(seconds)")
            $0.vm?.seek(by: seconds)
            completionHandler()
        }
    }

    nonisolated func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ controller: AVPictureInPictureController) -> Bool {
        false
    }
}

// MARK: - View model glue

extension PlayerViewModel {
    /// PiP exists on this device and there is a picture to show.
    var canUsePiP: Bool { pip != nil && phase == .playing && videoSize.width > 1 && videoSize.height > 1 }

    func setUpPiP() {
        guard pip == nil, PlayerPiPController.isSupported else {
            if PlayerPiPController.verboseLogging { NSLog("[pip] not supported on this device") }
            return
        }
        pip = PlayerPiPController(vm: self)
        pipLayer = pip?.displayLayer
    }

    func syncPiP() {
        pip?.sync(position: position, duration: isLive ? 0 : duration, speed: speed, paused: isPaused || hasEnded,
                  ready: isReady && canUsePiP)
    }

    /// The PiP button. Frames are switched to the software renderer first, so the window opens on a
    /// moving picture instead of a black one.
    func togglePiP() {
        guard let pip else { return }
        Haptics.tap()
        if pipActive || pipStarting {
            pip.stop()
            if pipStarting, !pip.isActive { pipFailedToStart() }
            return
        }
        guard canUsePiP else {
            showToast("Picture in picture isn't available right now")
            return
        }
        pipStarting = true
        panel = nil
        pip.prepare()
        beginFrameOutput()
        pip.whenNextFrame(timeout: 1.5) { [weak self] in
            guard let self, self.pipStarting, !self.pipActive, !self.closed else { return }
            self.pip?.start()
        }
    }

    private func beginFrameOutput() {
        guard let engine, let pip, !engine.isFrameOutput else { return }
        surfaceHidden = true
        surfaceRevealTask?.cancel()
        engine.setFrameOutput(true) { [weak pip] buffer in pip?.enqueue(buffer) }
    }

    private func endFrameOutput() {
        guard let engine, engine.isFrameOutput else {
            surfaceHidden = false
            return
        }
        engine.setFrameOutput(false)
        // The Metal layer still holds the frame from before PiP. Keep it hidden (the last PiP frame
        // shows through from behind) until mpv's Metal output is drawing again.
        awaitingSurface = true
        surfaceRevealTask?.cancel()
        surfaceRevealTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.revealSurface()
        }
    }

    /// mpv reported its video output (re)configured.
    func videoOutputConfigured() {
        guard awaitingSurface, engine?.isFrameOutput == false else { return }
        awaitingSurface = false
        surfaceRevealTask?.cancel()
        surfaceRevealTask = Task { [weak self] in
            // Configured is one step before the first frame is presented.
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.revealSurface()
        }
    }

    private func revealSurface() {
        awaitingSurface = false
        guard engine?.isFrameOutput != true else { return }
        surfaceHidden = false
    }

    func pipWillStart() {
        pipStarting = false
        pipActive = true
        panel = nil
        endScrub(commit: false)
        beginFrameOutput()
        pip?.playbackStateChanged()
    }

    func pipFailedToStart() {
        let wasStarting = pipStarting || pipActive
        pipStarting = false
        pipActive = false
        pip?.finished()
        syncPiP()
        endFrameOutput()
        if wasStarting, !inBackground { showToast("Picture in picture couldn't start") }
        if inBackground { applyBackgroundPolicy() }
    }

    /// PiP is gone: either the user came back to the player, or closed the little window.
    func pipDidStop(restored: Bool) {
        pipStarting = false
        pipActive = false
        pip?.finished()
        syncPiP()
        if inBackground {
            // Closed from outside the app. Closing the window means "stop watching".
            if !restored { pause() }
            engine?.setVideoEnabled(false)
            endFrameOutput()
        } else {
            endFrameOutput()
            showControls()
        }
    }

    /// What the player does in the background when PiP is not carrying the picture.
    func applyBackgroundPolicy() {
        guard inBackground, !pipActive else { return }
        if !settings.backgroundAudio {
            pause()
            pausedWhileAway = true
        }
        engine?.setVideoEnabled(false)
    }
}

// MARK: - Views

/// Hosts the sample-buffer layer PiP is attached to. It sits behind the Metal surface.
struct PiPLayerHost: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.attach(layer)
        return view
    }

    func updateUIView(_ view: HostView, context: Context) { view.attach(layer) }

    final class HostView: UIView {
        private weak var hosted: CALayer?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func attach(_ layer: CALayer) {
            guard hosted !== layer else { return }
            hosted?.removeFromSuperlayer()
            hosted = layer
            self.layer.addSublayer(layer)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hosted?.frame = bounds
            CATransaction.commit()
        }
    }
}

/// Shown in the player while the picture is in the PiP window.
struct PlayerPiPPlaceholder: View {
    let vm: PlayerViewModel

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "pip")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(Color.inkMuted)
                .accessibilityHidden(true)
            Text("Playing in picture in picture")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.ink)
            Button {
                vm.togglePiP()
            } label: {
                Text("Back to full screen")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .playerGlass(in: Capsule(), interactive: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .contentShape(Rectangle())
        // This covers the gesture layer, so it has to bring the controls back itself.
        .onTapGesture { vm.toggleControls() }
        .ignoresSafeArea()
    }
}

/// Settings row for automatic picture in picture. Stored in UserDefaults under
/// "autoPictureInPicture" (default on).
struct AutoPiPSettingRow: View {
    @AppStorage(PlayerPiPController.autoStartKey) private var enabled = true

    var body: some View {
        if PlayerPiPController.isSupported {
            SettingToggle(title: "Picture in picture when leaving Harbor",
                          detail: "Keeps the video in a floating window when you go to the Home Screen or another app while it plays.",
                          isOn: $enabled)
        }
    }
}

/// Ready-made settings section for both player extras (seek-bar thumbnails, automatic PiP).
struct PlayerPictureSettingsSection: View {
    var body: some View {
        Section {
            SeekPreviewSettingRow()
            AutoPiPSettingRow()
        } header: {
            Text("Previews & picture in picture")
        }
        .listRowBackground(Color.surface)
    }
}
