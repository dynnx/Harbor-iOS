import CoreVideo
import Foundation
import UIKit
import Libmpv

/// Metal layer mpv renders into through MoltenVK (same workarounds as MPVKit's iOS demo).
final class MPVVideoLayer: CAMetalLayer {
    // MoltenVK sets the drawable size to 1x1 to force-complete a presentation, which flickers and can
    // leave the layer stuck at 1x1 (mpv-player/mpv#13651).
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 { super.drawableSize = newValue }
        }
    }

    // EDR only engages when this is flipped on the main thread; mpv's render thread sets it for
    // `target-colorspace-hint`.
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.sync { super.wantsExtendedDynamicRangeContent = newValue }
            }
        }
    }
}

/// Context handed to mpv's wakeup callback. Retained for as long as the mpv handle lives, so a late
/// callback can never touch a freed engine.
private final class MPVWakeupBox {
    weak var engine: MPVPlayerEngine?
}

/// Thin, UI-free wrapper around one libmpv handle.
///
/// Threading: every public method is called on the main thread and never blocks on mpv (commands and
/// property writes are asynchronous). Events are drained on a private serial queue and published to
/// `onEvent` on the main thread. `shutdown()` destroys the handle on that same queue, after the
/// wakeup callback has been cleared.
final class MPVPlayerEngine {
    struct Configuration {
        var hardwareDecoding = true
        var hdrPassthrough = true
        var isLive = false
        var audioLanguages: [String] = []
        var subtitleLanguages: [String] = []
        var subtitleScale = 1.0
        var subtitleBackground = false
        var volume = 100.0
        var speed = 1.0
        var subtitleColor = "#FFFFFF"
        var subtitleBold = false
        var subtitleOutline = 3.0
        var assOverride = "scale"
        var hideSDH = false
        var stereoDownmix = false
        var toneMapping = "auto"
        /// 0 small, 1 normal, 2 large read-ahead buffer.
        var bufferLevel = 1
    }

    /// Set before creating an engine to mirror mpv's log to the console (used by the test harness).
    static var verboseLogging = false

    /// Engines that were told to stop and still hold the sound and the picture (main thread only).
    private(set) static var closing = 0

    let layer: MPVVideoLayer
    /// Delivered on the main thread.
    var onEvent: ((MPVEvent) -> Void)?

    private let handle: OpaquePointer
    private let queue = DispatchQueue(label: "harbor.mpv.events", qos: .userInitiated)
    private let box = MPVWakeupBox()
    private var alive = true            // main thread only
    private var destroyed = false       // event queue only
    private var lastTimePos = Date.distantPast
    private var lastCacheTime = Date.distantPast
    private var recentErrors: [String] = []   // event queue only
    private var aspectPinned = false
    private let hardwareDecoding: Bool
    private var videoEnabled = true     // main thread only
    private let frames = MPVFrameOutput()
    /// True while mpv renders into pixel buffers (picture in picture) instead of the Metal layer.
    private(set) var isFrameOutput = false   // main thread only

    private static let observed: [(String, mpv_format)] = [
        ("time-pos", MPV_FORMAT_DOUBLE),
        ("duration", MPV_FORMAT_DOUBLE),
        ("pause", MPV_FORMAT_FLAG),
        ("paused-for-cache", MPV_FORMAT_FLAG),
        ("core-idle", MPV_FORMAT_FLAG),
        ("eof-reached", MPV_FORMAT_FLAG),
        ("seekable", MPV_FORMAT_FLAG),
        ("demuxer-cache-time", MPV_FORMAT_DOUBLE),
        ("demuxer-cache-duration", MPV_FORMAT_DOUBLE),
        ("cache-buffering-state", MPV_FORMAT_INT64),
        ("track-list", MPV_FORMAT_NODE),
        ("chapter-list", MPV_FORMAT_NODE),
        ("aid", MPV_FORMAT_STRING),
        ("sid", MPV_FORMAT_STRING),
        ("speed", MPV_FORMAT_DOUBLE),
        ("volume", MPV_FORMAT_DOUBLE),
        ("mute", MPV_FORMAT_FLAG),
        ("sub-delay", MPV_FORMAT_DOUBLE),
        ("audio-delay", MPV_FORMAT_DOUBLE),
        ("video-params/sig-peak", MPV_FORMAT_DOUBLE),
        ("video-params/w", MPV_FORMAT_INT64),
        ("video-params/h", MPV_FORMAT_INT64),
        ("video-params/aspect", MPV_FORMAT_DOUBLE),
        ("dwidth", MPV_FORMAT_INT64),
        ("dheight", MPV_FORMAT_INT64),
        ("vo-configured", MPV_FORMAT_FLAG),
        // The subtitle line on screen, with its timings (read by Subling's overlay; Harbor/Subling).
        ("sub-text", MPV_FORMAT_STRING),
        ("sub-start", MPV_FORMAT_DOUBLE),
        ("sub-end", MPV_FORMAT_DOUBLE),
    ]

    init?(configuration c: Configuration) {
        guard let mpv = mpv_create() else { return nil }
        handle = mpv
        hardwareDecoding = c.hardwareDecoding
        layer = MPVVideoLayer()
        layer.framebufferOnly = true
        layer.backgroundColor = UIColor.black.cgColor

        mpv_request_log_messages(mpv, Self.verboseLogging ? "v" : "warn")

        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid)

        var options: [(String, String)] = [
            // Rendering
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            ("hwdec", c.hardwareDecoding ? "videotoolbox" : "no"),
            ("video-rotate", "no"),
            ("osd-level", "0"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            // Streaming
            ("cache", "yes"),
            ("demuxer-max-bytes", c.isLive ? "48MiB" : ["64MiB", "150MiB", "400MiB"][min(max(c.bufferLevel, 0), 2)]),
            ("demuxer-max-back-bytes", c.isLive ? "16MiB" : ["24MiB", "50MiB", "100MiB"][min(max(c.bufferLevel, 0), 2)]),
            ("demuxer-readahead-secs", c.isLive ? "12" : ["20", "60", "180"][min(max(c.bufferLevel, 0), 2)]),
            // A live server that went quiet is asked again soon: waiting longer only empties the buffer.
            ("network-timeout", c.isLive ? "10" : "30"),
            // iOS closes the connection while the app sleeps in the background. Without these, FFmpeg takes the
            // dropped connection for the end of the file and mpv jumps to the end.
            ("stream-lavf-o", c.isLive ? "" : "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=8"),
            ("hls-bitrate", "max"),
            ("keep-open", "yes"),
            ("idle", "yes"),
            ("audio-device", "auto"),
            // Tracks: a new file picks its tracks afresh; volume, speed and aspect stay for the session.
            ("reset-on-next-file", "aid,sid,secondary-sid,sub-delay,audio-delay,pause,video-aspect-override"),
            ("sub-auto", "fuzzy"),
            ("sub-scale", String(format: "%.2f", c.subtitleScale)),
            ("sub-color", c.subtitleColor),
            ("sub-bold", c.subtitleBold ? "yes" : "no"),
            ("sub-border-size", String(format: "%.1f", c.subtitleOutline)),
            ("secondary-sub-visibility", "yes"),
            ("sub-ass-override", c.assOverride),
            ("sub-filter-sdh", c.hideSDH ? "yes" : "no"),
            ("volume", String(format: "%.0f", c.volume)),
            ("volume-max", "100"),
            ("speed", String(format: "%.2f", c.speed)),
        ]
        if !c.audioLanguages.isEmpty { options.append(("alang", c.audioLanguages.joined(separator: ","))) }
        if c.subtitleLanguages.isEmpty {
            // Subtitles off: keep only what mpv shows for forced tracks.
            options += [("subs-match-os-language", "no"), ("subs-fallback", "no")]
        } else {
            options += [("slang", c.subtitleLanguages.joined(separator: ",")),
                        ("subs-match-os-language", "yes"), ("subs-fallback", "yes")]
        }
        // Has to be set before init; mpv cannot switch it at runtime.
        if c.hdrPassthrough { options.append(("target-colorspace-hint", "yes")) }
        if c.toneMapping != "auto" { options.append(("tone-mapping", c.toneMapping)) }
        if c.stereoDownmix { options.append(("audio-channels", "stereo")) }
        options += Self.subtitleBoxOptions(c.subtitleBackground)

        for (name, value) in options {
            let status = mpv_set_option_string(mpv, name, value)
            if status < 0, Self.verboseLogging {
                NSLog("[mpv] option %@=%@ rejected: %@", name, value, String(cString: mpv_error_string(status)))
            }
        }

        guard mpv_initialize(mpv) >= 0 else {
            alive = false       // deinit must not destroy the handle a second time
            mpv_terminate_destroy(mpv)
            return nil
        }

        for (index, (name, format)) in Self.observed.enumerated() {
            mpv_observe_property(mpv, UInt64(index + 1), name, format)
        }

        box.engine = self
        mpv_set_wakeup_callback(mpv, { context in
            guard let context else { return }
            Unmanaged<MPVWakeupBox>.fromOpaque(context).takeUnretainedValue().engine?.drain()
        }, Unmanaged.passUnretained(box).toOpaque())
    }

    deinit {
        // Safety net; the owner normally calls `shutdown()` first.
        if alive { teardown(fromDeinit: true, completion: nil) }
    }

    // MARK: Lifecycle

    /// Stops playback and destroys the mpv handle off the main thread. Safe to call more than once.
    func shutdown(completion: (() -> Void)? = nil) {
        guard alive else { completion?(); return }
        onEvent = nil
        Self.closing += 1
        teardown(fromDeinit: false) {
            Self.closing -= 1
            completion?()
        }
    }

    private func teardown(fromDeinit: Bool, completion: (() -> Void)?) {
        alive = false
        box.engine = nil
        // No wakeups from here on. A callback already running only finds a box with no engine.
        mpv_set_wakeup_callback(handle, nil, nil)
        let handle = handle, box = box, layer = layer
        let frames = frames
        // During deinit no drain block can be running (they hold the engine strongly while they do),
        // so there is nothing to flag; otherwise the block keeps the engine alive until mpv is gone.
        let owner = fromDeinit ? nil : self
        queue.async {
            owner?.destroyed = true
            // The render context has to go before the handle.
            frames.invalidate()
            mpv_terminate_destroy(handle)
            // Keep the callback context and the render target alive until mpv is completely gone.
            withExtendedLifetime((box, layer)) {}
            if let completion { DispatchQueue.main.async(execute: completion) }
        }
    }

    // MARK: Commands

    /// Loads a URL, replacing whatever is playing. `sound` is played along with it; `start` resumes at that many seconds.
    func load(url: URL, sound: URL? = nil, start: Double? = nil, headers: [String: String] = [:], paused: Bool = false) {
        applyHeaders(headers)
        aspectPinned = false
        var args = ["loadfile", url.absoluteString, "replace"]
        var fileOptions: [String] = []
        if let start, start > 1 { fileOptions.append(String(format: "start=%.3f", start)) }
        if paused { fileOptions.append("pause=yes") }
        // Counted, so that nothing in the address is read as another option.
        if let sound = sound?.absoluteString { fileOptions.append("audio-file=%\(sound.utf8.count)%\(sound)") }
        if !fileOptions.isEmpty {
            // mpv ≥ 0.38 takes an insertion index before the per-file options.
            if mpv_client_api_version() >= (2 << 16 | 3) { args.append("-1") }
            args.append(fileOptions.joined(separator: ","))
        }
        command(args)
    }

    func stop() { command(["stop"]) }

    func command(_ args: [String]) {
        guard alive else { return }
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        mpv_command_async(handle, 0, &cargs)
        for pointer in cargs { free(UnsafeMutablePointer(mutating: pointer)) }
    }

    func set(_ name: String, _ value: String) {
        guard alive else { return }
        value.withCString { cstr in
            var pointer: UnsafePointer<CChar>? = cstr
            _ = mpv_set_property_async(handle, 0, name, MPV_FORMAT_STRING, &pointer)
        }
    }

    func set(_ name: String, _ value: Bool) { set(name, value ? "yes" : "no") }
    func set(_ name: String, _ value: Double) { set(name, String(format: "%.4f", value)) }

    func seek(to seconds: Double, exact: Bool = true) {
        command(["seek", String(format: "%.3f", max(0, seconds)), exact ? "absolute+exact" : "absolute+keyframes"])
    }

    func seek(by seconds: Double) {
        command(["seek", String(format: "%.3f", seconds), "relative+exact"])
    }

    /// `vid=no` while backgrounded avoids a black surface on return; `auto` brings video back.
    func setVideoEnabled(_ enabled: Bool) {
        videoEnabled = enabled
        set("vid", enabled ? "auto" : "no")
    }

    /// Switches between the on-screen Metal output and software-rendered pixel buffers (the only
    /// thing picture in picture can show). `handler` runs on a private queue, once per frame, with a
    /// BGRA buffer at most 960 px wide. mpv only builds its video output together with the video
    /// track, so the track is switched off and on again; sound keeps playing.
    func setFrameOutput(_ on: Bool, handler: ((CVPixelBuffer) -> Void)? = nil) {
        guard alive, on != isFrameOutput else { return }
        if on {
            // `vo=libmpv` fails to start without a render context, so this one call waits for it.
            guard frames.start(handle: handle, handler: handler) else { return }
        } else {
            frames.stop()
        }
        isFrameOutput = on
        if on { videoEnabled = true }
        if hardwareDecoding {
            // The software renderer cannot read VideoToolbox surfaces directly.
            set("hwdec", on ? "videotoolbox-copy" : "videotoolbox")
        }
        set("vo", on ? "libmpv" : "gpu-next")
        set("vid", "no")
        if videoEnabled { set("vid", "auto") }
    }

    /// 0 = fit, 1 = fill.
    var panscan = 0.0 {
        didSet { set("panscan", panscan) }
    }

    /// Call after the layer's pixel size changed (rotation, split view) with the picture's display
    /// aspect. MPVKit's MoltenVK context has no resize event: mpv only reads the drawable size when
    /// the video output is reconfigured, so the swapchain follows the layer but mpv keeps laying the
    /// picture out for the old size. Flipping `video-aspect-override` between "container" and the
    /// same aspect written out as a number changes nothing visible but forces that reconfigure.
    func outputSizeChanged(displayAspect: Double) {
        guard displayAspect > 0 else { return }
        aspectPinned.toggle()
        set("video-aspect-override", aspectPinned ? String(format: "%.5f", displayAspect) : "no")
    }

    func setSubtitleBackground(_ on: Bool) {
        for (name, value) in Self.subtitleBoxOptions(on) { set(name, value) }
    }

    func addSubtitle(url: String, title: String, lang: String, select: Bool = true) {
        command(["sub-add", url, select ? "select" : "auto", title, lang])
    }

    /// Reads properties as strings without blocking the caller. Missing ones are left out.
    func read(_ names: [String], completion: @escaping ([String: String]) -> Void) {
        guard alive else { return }
        queue.async { [weak self] in
            guard let self, !self.destroyed else { return }
            var out: [String: String] = [:]
            for name in names {
                if let cstr = mpv_get_property_string(self.handle, name) {
                    out[name] = String(cString: cstr)
                    mpv_free(cstr)
                }
            }
            DispatchQueue.main.async { completion(out) }
        }
    }

    // MARK: Options

    private static func subtitleBoxOptions(_ on: Bool) -> [(String, String)] {
        on ? [("sub-border-style", "background-box"), ("sub-back-color", "#B3000000"), ("sub-shadow-offset", "0")]
           : [("sub-border-style", "outline-and-shadow"), ("sub-back-color", "#00000000"), ("sub-shadow-offset", "1")]
    }

    /// `User-Agent` and `Referer` have dedicated mpv options; everything else goes into
    /// `http-header-fields`, a comma-separated list where a literal comma is written `\,`.
    static func headerOptions(_ headers: [String: String]) -> [(String, String)] {
        var fields: [String] = []
        var userAgent = defaultUserAgent
        var referrer = ""
        for (key, value) in headers {
            let clean = value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            switch key.lowercased() {
            case "user-agent": userAgent = clean
            case "referer", "referrer": referrer = clean
            default:
                fields.append("\(key): \(clean)".replacingOccurrences(of: ",", with: "\\,"))
            }
        }
        return [("user-agent", userAgent), ("referrer", referrer),
                ("http-header-fields", fields.sorted().joined(separator: ","))]
    }

    private func applyHeaders(_ headers: [String: String]) {
        for (name, value) in Self.headerOptions(headers) { set(name, value) }
    }

    private static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    // MARK: Events

    private func drain() {
        queue.async { [weak self] in
            guard let self, !self.destroyed else { return }
            while let event = mpv_wait_event(self.handle, 0) {
                if event.pointee.event_id == MPV_EVENT_NONE { break }
                self.process(event.pointee)
            }
        }
    }

    private func publish(_ event: MPVEvent) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
    }

    private func process(_ event: mpv_event) {
        switch event.event_id {
        case MPV_EVENT_PROPERTY_CHANGE:
            guard let data = event.data else { return }
            let property = data.assumingMemoryBound(to: mpv_event_property.self).pointee
            let name = String(cString: property.name)
            if name == "dwidth" || name == "dheight" {
                let value = Self.value(of: property).int ?? 0
                frames.setDisplay(width: name == "dwidth" ? value : nil, height: name == "dheight" ? value : nil)
                return
            }
            // Position and cache updates arrive per frame; the UI needs a few per second.
            if name == "time-pos" {
                let now = Date()
                if now.timeIntervalSince(lastTimePos) < 0.2 { return }
                lastTimePos = now
            } else if name == "demuxer-cache-time" || name == "demuxer-cache-duration" {
                let now = Date()
                if now.timeIntervalSince(lastCacheTime) < 0.5 { return }
                lastCacheTime = now
            }
            publish(.property(name: name, value: Self.value(of: property)))
        case MPV_EVENT_START_FILE:
            recentErrors.removeAll()
            publish(.startFile)
        case MPV_EVENT_FILE_LOADED:
            publish(.fileLoaded)
        case MPV_EVENT_PLAYBACK_RESTART:
            // Deliver the exact position first so the UI lands on the seek target immediately.
            var position = 0.0
            if mpv_get_property(handle, "time-pos", MPV_FORMAT_DOUBLE, &position) >= 0 {
                lastTimePos = Date()
                publish(.property(name: "time-pos", value: .double(position)))
            }
            publish(.playbackRestart)
        case MPV_EVENT_END_FILE:
            guard let data = event.data else { return }
            let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
            if end.reason == MPV_END_FILE_REASON_ERROR {
                var message = String(cString: mpv_error_string(end.error))
                if !recentErrors.isEmpty { message += "|" + recentErrors.joined(separator: " ") }
                publish(.endFileError(message))
            } else if end.reason == MPV_END_FILE_REASON_EOF {
                publish(.endFile)
            }
        case MPV_EVENT_LOG_MESSAGE:
            guard let data = event.data else { return }
            let log = data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
            let text = String(cString: log.text).trimmingCharacters(in: .whitespacesAndNewlines)
            if log.log_level.rawValue <= MPV_LOG_LEVEL_WARN.rawValue, !text.isEmpty {
                recentErrors.append(text)
                if recentErrors.count > 8 { recentErrors.removeFirst() }
            }
            if Self.verboseLogging {
                NSLog("[mpv] [%@] %@: %@", String(cString: log.prefix), String(cString: log.level), text)
            }
        default:
            break
        }
    }

    private static func value(of property: mpv_event_property) -> MPVValue {
        guard let data = property.data else { return .none }
        switch property.format {
        case MPV_FORMAT_FLAG:
            return .flag(data.assumingMemoryBound(to: Int32.self).pointee != 0)
        case MPV_FORMAT_INT64:
            return .int(data.assumingMemoryBound(to: Int64.self).pointee)
        case MPV_FORMAT_DOUBLE:
            return .double(data.assumingMemoryBound(to: Double.self).pointee)
        case MPV_FORMAT_STRING:
            guard let cstr = data.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee else { return .none }
            return .string(String(cString: cstr))
        case MPV_FORMAT_NODE:
            return convert(data.assumingMemoryBound(to: mpv_node.self).pointee).map(MPVValue.node) ?? .none
        default:
            return .none
        }
    }

    private static func convert(_ node: mpv_node) -> Any? {
        switch node.format {
        case MPV_FORMAT_STRING:
            return node.u.string.map { String(cString: $0) }
        case MPV_FORMAT_FLAG:
            return node.u.flag != 0
        case MPV_FORMAT_INT64:
            return node.u.int64
        case MPV_FORMAT_DOUBLE:
            return node.u.double_
        case MPV_FORMAT_NODE_ARRAY:
            guard let list = node.u.list?.pointee, let values = list.values else { return [Any]() }
            return (0..<Int(list.num)).compactMap { convert(values[$0]) }
        case MPV_FORMAT_NODE_MAP:
            guard let list = node.u.list?.pointee, let values = list.values, let keys = list.keys else {
                return [String: Any]()
            }
            var map: [String: Any] = [:]
            for index in 0..<Int(list.num) {
                guard let key = keys[index] else { continue }
                map[String(cString: key)] = convert(values[index])
            }
            return map
        default:
            return nil
        }
    }
}

/// Software-rendered frames for picture in picture: owns the render context and a pixel buffer pool.
/// Lives apart from the engine so teardown can finish after the engine itself is gone.
private final class MPVFrameOutput {
    private let queue = DispatchQueue(label: "harbor.mpv.frames", qos: .userInteractive)
    // Queue only.
    private var renderer: MPVSoftwareRenderer?
    private var handler: ((CVPixelBuffer) -> Void)?
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)
    private var display = (width: 0, height: 0)
    private var dead = false
    private let scratch = UnsafeMutableRawPointer.allocate(byteCount: 16 * 16 * 4, alignment: 16)
    /// The picture-in-picture window is never wider than this many pixels.
    private static let maxWidth = 960

    deinit { scratch.deallocate() }

    /// Creates the render context on first use. Returns false when mpv refuses.
    func start(handle: OpaquePointer, handler: ((CVPixelBuffer) -> Void)?) -> Bool {
        queue.sync {
            guard !dead else { return false }
            if renderer == nil {
                guard let created = MPVSoftwareRenderer(handle: handle, queue: queue) else { return false }
                created.onFrame = { [weak self] in self?.draw() }
                renderer = created
            }
            self.handler = handler
            return true
        }
    }

    func stop() {
        queue.async { self.handler = nil }
    }

    func setDisplay(width: Int?, height: Int?) {
        queue.async {
            if let width { self.display.width = width }
            if let height { self.display.height = height }
        }
    }

    /// Blocks until the render context is freed. Call before `mpv_terminate_destroy`.
    func invalidate() {
        queue.sync {
            dead = true
            handler = nil
            renderer?.invalidate()
            renderer = nil
            pool = nil
        }
    }

    private func draw() {
        guard let renderer else { return }
        // mpv waits for every frame to be drawn, wanted or not.
        guard let handler, display.width > 1, display.height > 1 else {
            renderer.draw(into: scratch, width: 16, height: 16, stride: 64)
            return
        }
        let width = min(display.width, Self.maxWidth) & ~1
        let height = max(Int((Double(width) * Double(display.height) / Double(display.width)).rounded()) & ~1, 2)
        if pool == nil || poolSize != (width, height) {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 3] as CFDictionary,
                                    attributes as CFDictionary, &created)
            pool = created
            poolSize = (width, height)
        }
        var buffer: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess,
              let base = CVPixelBufferGetBaseAddress(buffer) else {
            renderer.draw(into: scratch, width: 16, height: 16, stride: 64)
            return
        }
        let drawn = renderer.draw(into: base, width: width, height: height, stride: CVPixelBufferGetBytesPerRow(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        if drawn { handler(buffer) }
    }
}
