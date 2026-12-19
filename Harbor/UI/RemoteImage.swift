import SwiftUI
import ImageIO
import UIKit

/// Downsampling image pipeline with a memory cache; disk caching rides on URLCache.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()
    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    /// Addresses that answered "not found", and when. Left alone for ten minutes, then asked again.
    private var missing: [URL: Date] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 400 << 20, diskPath: "harbor-images")
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 10
        return URLSession(configuration: c)
    }()

    private init() { cache.totalCostLimit = 120 << 20 }

    private func key(_ url: URL, _ px: Int) -> String { "\(url.absoluteString)#\(px)" }

    func cached(_ url: URL, maxPixel: Int) -> UIImage? { cache.object(forKey: key(url, maxPixel) as NSString) }

    func image(_ url: URL, maxPixel: Int) async -> UIImage? {
        let k = key(url, maxPixel)
        if let hit = cache.object(forKey: k as NSString) { return hit }
        let task = task(for: k, url: url, maxPixel: maxPixel)
        let result = await task.value
        finish(k)
        return result
    }

    private func isMissing(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return missing[url].map { Date().timeIntervalSince($0) < 600 } ?? false
    }

    private func noteMissing(_ url: URL) {
        lock.lock(); missing[url] = Date(); lock.unlock()
    }

    private func finish(_ k: String) {
        lock.lock(); inflight[k] = nil; lock.unlock()
    }

    private func task(for k: String, url: URL, maxPixel: Int) -> Task<UIImage?, Never> {
        lock.lock()
        defer { lock.unlock() }
        if let t = inflight[k] { return t }
        let task = Task<UIImage?, Never>.detached(priority: .userInitiated) { [self] in
            guard !isMissing(url), let img = await load(url, maxPixel: maxPixel) else { return nil }
            cache.setObject(img, forKey: k as NSString, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4))
            return img
        }
        inflight[k] = task
        return task
    }

    /// The disk cache keeps failed replies too, so only a kept picture is believed. A busy server or a dropped connection gets a second try.
    private func load(_ url: URL, maxPixel: Int) async -> UIImage? {
        var request = URLRequest(url: url)
        let kept = session.configuration.urlCache?.cachedResponse(for: request)?.response
        if let kept, !Self.isGood(kept) { request.cachePolicy = .reloadIgnoringLocalCacheData }
        for attempt in 0..<2 {
            if attempt > 0 {
                try? await Task.sleep(for: .seconds(1))
                request.cachePolicy = .reloadIgnoringLocalCacheData
            }
            do {
                let (data, reply) = try await session.data(for: request)
                if Self.isGood(reply) {
                    if let img = Self.downsample(data, maxPixel: maxPixel) { return img }
                } else if let code = (reply as? HTTPURLResponse)?.statusCode, (400..<500).contains(code), code != 408, code != 429 {
                    noteMissing(url)
                    return nil
                }
            } catch {
                if let code = (error as? URLError)?.code, [.timedOut, .notConnectedToInternet, .cancelled].contains(code) { return nil }
            }
        }
        return nil
    }

    private static func isGood(_ reply: URLResponse) -> Bool {
        (reply as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? true
    }

    private static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts) else { return UIImage(data: data) }
        let thumb = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                     kCGImageSourceShouldCacheImmediately: true,
                     kCGImageSourceCreateThumbnailWithTransform: true,
                     kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }
}

/// Async image with fade-in, downsampling and a neutral placeholder. Fills its frame.
struct RemoteImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    /// Longest edge in points the image will be shown at (drives downsampling).
    var maxPoints: CGFloat = 400
    /// Loaded when `url` fails (e.g. the normal poster behind an RPDB rating poster).
    var fallback: URL? = nil
    /// Asked for another picture when `url` is missing or fails.
    var another: (@Sendable () async -> URL?)? = nil
    /// The first of these that loads is shown dimmed when nothing else does.
    var lastResort: [URL] = []
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var failed = false
    @State private var shownFor: URL?
    @State private var dimmed = false
    @Environment(\.displayScale) private var scale

    private var maxPixel: Int { Int(maxPoints * min(scale, 3)) }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .filling(contentMode == .fill)
                    .opacity(dimmed ? 0.45 : 1)
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            if let url, let hit = ImagePipeline.shared.cached(url, maxPixel: maxPixel) { image = hit; shownFor = url; dimmed = false; return }
            // A stand-in stays up while its row scrolls back in.
            if shownFor != url { image = nil }
            guard let url else {
                if another != nil || !lastResort.isEmpty { await standIn() }
                return
            }
            var loaded = await ImagePipeline.shared.image(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            if loaded == nil, another != nil || !lastResort.isEmpty { await standIn(); return }
            if let fallback, fallback != url {
                // Only rating posters carry a fallback; tell RPDB how it went so a bad key stops being retried.
                if loaded != nil {
                    await MainActor.run { RPDB.record(success: true) }
                } else {
                    loaded = await ImagePipeline.shared.image(fallback, maxPixel: maxPixel)
                    guard !Task.isCancelled else { return }
                    // Counts against RPDB only when the normal poster did load (so being offline doesn't).
                    if loaded != nil { await MainActor.run { RPDB.record(success: false) } }
                }
            }
            shownFor = url
            dimmed = false
            withAnimation(.easeOut(duration: 0.22)) { image = loaded }
            failed = loaded == nil
        }
    }

    private func standIn() async {
        var loaded: UIImage?, last = false
        if let other = await another?() { loaded = await ImagePipeline.shared.image(other, maxPixel: maxPixel) }
        for url in lastResort where loaded == nil {
            loaded = await ImagePipeline.shared.image(url, maxPixel: maxPixel)
            last = true
        }
        guard !Task.isCancelled else { return }
        dimmed = last
        shownFor = url
        withAnimation(.easeOut(duration: 0.22)) { image = loaded }
        failed = loaded == nil
    }
}

extension View {
    /// Keeps a picture that fills at the size it was offered. Without this a wide picture in an upright card reports its
    /// own width, the card grows with it, and its name lands on top of the one before.
    @ViewBuilder func filling(_ on: Bool = true) -> some View {
        if on { frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity) } else { self }
    }
}

extension RemoteImage where Placeholder == Color {
    init(url: URL?, contentMode: ContentMode = .fill, maxPoints: CGFloat = 400,
         another: (@Sendable () async -> URL?)? = nil, lastResort: [URL] = []) {
        self.init(url: url, contentMode: contentMode, maxPoints: maxPoints, another: another, lastResort: lastResort) { Color.elevated }
    }
}

extension RemoteImage {
    init(_ string: String?, contentMode: ContentMode = .fill, maxPoints: CGFloat = 400,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.init(url: string.flatMap(URL.init(string:)), contentMode: contentMode, maxPoints: maxPoints, placeholder: placeholder)
    }
}
