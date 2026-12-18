import CryptoKit
import SwiftUI
import UIKit

/// A picture for each chapter. Sources have none, so it is one of the chapter's own pages: the one reading stopped at,
/// else an early one. Small copies are kept in Caches, so a title's pages are only asked for once.
@MainActor
final class MangaChapterPictures {
    static let shared = MangaChapterPictures()

    enum Shape: String {
        /// Beside a chapter's name: the liveliest part of the page.
        case wide
        /// In the grid: the whole page.
        case tall
        var aspect: CGFloat { self == .wide ? 11.0 / 7 : 2.0 / 3 }
    }

    /// Enough for the widest place a picture is drawn in, at three pixels to a point.
    private static let width = 420

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 60 << 20
        return c
    }()
    private var covers: [String: Task<[String: String], Never>] = [:]
    /// Chapters that gave no page a moment ago.
    private var failed: [String: Date] = [:]

    private init() { Task.detached(priority: .background) { Self.prune() } }

    /// What is in memory already, for drawing without a flash.
    func ready(_ chapter: MangaChapter, page: Int?, shape: Shape) -> UIImage? {
        cache.object(forKey: Self.key(chapter.id, page, shape) as NSString)
    }

    /// `page` counts from zero; nil picks an early one. nil comes back when the chapter has no page to show.
    func page(of chapter: MangaChapter, in manga: MangaSummary, page: Int?, shape: Shape) async -> UIImage? {
        guard chapter.externalURL == nil else { return nil }
        if let hit = ready(chapter, page: page, shape: shape) { return hit }
        let file = Self.file(chapter.id, page)
        if let whole = await Self.read(file) { return await shaped(whole, chapter.id, page, shape) }

        let saved = MangaDownloads.shared.pages(chapter.id)
        if saved == nil {
            guard OfflineMode.shared.allowsFetching, failed[chapter.id].map({ Date().timeIntervalSince($0) > 300 }) ?? true else { return nil }
            // Rows that only fly past are not worth a request.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, await enter() else { return nil }
        }
        defer { if saved == nil { leave() } }

        var pages = saved ?? []
        if saved == nil {
            guard let client = MangaStore.shared.client(owning: manga) else { return nil }
            if client is MangaDexClient { guard await mangaDexTurn() else { return nil } }
            do { pages = try await client.previewUrls(chapter.id).compactMap(URL.init(string:)) } catch {
                if !Task.isCancelled { failed[chapter.id] = Date() }
                return nil
            }
        }
        guard let whole = await Self.choose(from: pages, page: page) else {
            if !Task.isCancelled { failed[chapter.id] = Date() }
            return nil
        }
        Task.detached(priority: .utility) { try? whole.jpegData(compressionQuality: 0.8)?.write(to: file, options: .atomic) }
        return await shaped(whole, chapter.id, page, shape)
    }

    /// For chapters without a page of their own: the cover of their volume, else the title's.
    func cover(of chapter: MangaChapter, in manga: MangaSummary, shape: Shape) async -> UIImage? {
        var address = MangaDownloads.shared.cover(of: manga)
        if let volume = chapter.volume, let own = await volumeCovers(manga)[volume] { address = own }
        guard !Task.isCancelled, let address, let url = URL(string: address) else { return nil }
        let key = "\(address)|\(shape.rawValue)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let whole = await MangaImageLoader.shared.image(url, widthPx: Self.width) else { return nil }
        let cut = await Task.detached(priority: .userInitiated) { MangaPictureCut.cut(whole, to: shape.aspect, lively: false) }.value
        keep(cut, key)
        return cut
    }

    /// MangaDex has the covers of the printed volumes, by volume number.
    private func volumeCovers(_ manga: MangaSummary) async -> [String: String] {
        guard let (server, id) = SuwayomiID.decodeManga(manga.id).map({ ($0.sourceId, $0.mangaId) }), server == MangaDexClient.serverId,
              OfflineMode.shared.allowsFetching else { return [:] }
        if let t = covers[id] { return await t.value }
        let t = Task { (try? await MangaDexClient.shared.volumeCovers(id)) ?? [:] }
        covers[id] = t
        let found = await t.value
        if found.isEmpty { covers[id] = nil }
        return found
    }

    private func shaped(_ whole: UIImage, _ id: String, _ page: Int?, _ shape: Shape) async -> UIImage {
        let cut = await Task.detached(priority: .userInitiated) { MangaPictureCut.cut(whole, to: shape.aspect, lively: true) }.value
        keep(cut, Self.key(id, page, shape) as NSString)
        return cut
    }
    private func keep(_ image: UIImage, _ key: NSString) {
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
    }

    /// The page asked for. Without one: the third, past covers and credits, or the next that isn't nearly empty.
    private nonisolated static func choose(from pages: [URL], page: Int?) async -> UIImage? {
        guard !pages.isEmpty else { return nil }
        let first = page.map { min(max(0, $0), pages.count - 1) } ?? (pages.count > 4 ? 2 : pages.count / 2)
        var held: UIImage?
        for i in first..<min(pages.count, first + (page == nil ? 3 : 1)) {
            guard !Task.isCancelled, let image = await MangaImageLoader.shared.image(pages[i], widthPx: width, crop: true) else { continue }
            // Of a long strip only one screen's worth is kept.
            let whole = image.size.height > image.size.width * 2.4 ? MangaPictureCut.cut(image, to: Shape.tall.aspect, lively: true) : image
            if page != nil || !MangaPictureCut.isDull(whole) { return whole }
            held = held ?? whole
        }
        return held
    }

    // MARK: Taking turns

    private var running = 0
    private var waiting: [(id: UUID, go: CheckedContinuation<Bool, Never>)] = []

    /// Two chapters at a time, the row that came on screen last first. False when the row is gone before its turn.
    private func enter() async -> Bool {
        if running < 2 { running += 1; return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { go in
                if Task.isCancelled { go.resume(returning: false) } else { waiting.append((id, go)) }
            }
        } onCancel: {
            Task { @MainActor in
                guard let i = self.waiting.firstIndex(where: { $0.id == id }) else { return }
                self.waiting.remove(at: i).go.resume(returning: false)
            }
        }
    }
    private func leave() {
        if let next = waiting.popLast() { next.go.resume(returning: true) } else { running -= 1 }
    }

    /// MangaDex hands out pages forty times a minute, and the reader and downloads need their share of that:
    /// a screenful at once, then one every two or three seconds.
    private var turns = 14.0
    private var counted = Date()
    private func mangaDexTurn() async -> Bool {
        while !Task.isCancelled {
            let pace = MangaDownloads.shared.active.isEmpty ? 2.6 : 6
            turns = min(14, turns + Date().timeIntervalSince(counted) / pace)
            counted = Date()
            if turns >= 1 { turns -= 1; return true }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return false
    }

    // MARK: Files

    nonisolated static let folder: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MangaChapterPictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private static func key(_ id: String, _ page: Int?, _ shape: Shape) -> String { "\(id)|\(page ?? -1)|\(shape.rawValue)" }
    private static func file(_ id: String, _ page: Int?) -> URL {
        let name = SHA256.hash(data: Data(id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + (page.map { "-\($0)" } ?? "") + ".jpg")
    }
    private nonisolated static func read(_ file: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: file)).flatMap(UIImage.init(data:))
        }.value
    }

    /// Keeps the newest few thousand, well under 200 MB.
    private nonisolated static func prune() {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]), all.count > 3000 else { return }
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for old in all.map({ ($0, date($0)) }).sorted(by: { $0.1 > $1.1 }).dropFirst(2400) { try? fm.removeItem(at: old.0) }
    }
}

/// Cuts a page to the shape it is shown in.
enum MangaPictureCut {
    /// How much is drawn in each row of a small grey copy of the picture. Small enough that lettering blurs to grey
    /// and only drawing counts.
    private static func rows(_ cg: CGImage) -> [Double]? {
        let w = 48, h = min(1600, max(8, cg.height * w / max(1, cg.width)))
        var px = [UInt8](repeating: 0, count: w * h)
        let drawn = px.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return (0..<h).map { y in
            var sum = 0
            for x in 1..<w {
                let here = Int(px[y * w + x])
                sum += abs(here - Int(px[y * w + x - 1]))
                if y > 0 { sum += abs(here - Int(px[(y - 1) * w + x])) }
            }
            return Double(sum) / Double(w * 255)
        }
    }

    /// Nearly empty: a black page, a line of text on white.
    static func isDull(_ image: UIImage) -> Bool {
        guard let rows = image.cgImage.flatMap(rows), !rows.isEmpty else { return false }
        return rows.reduce(0, +) / Double(rows.count) < 0.035
    }

    /// Fills `aspect` (width over height). `lively` looks for the part with the most drawn in it; covers are cut near the top instead.
    static func cut(_ image: UIImage, to aspect: CGFloat, lively: Bool) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        var rect: CGRect
        if w / h > aspect {
            // Two facing pages: the right one is read first.
            let width = h * aspect
            rect = CGRect(x: w > h && lively && aspect < 1 ? w - width : (w - width) / 2, y: 0, width: width, height: h)
        } else {
            let height = w / aspect
            var top = (h - height) * 0.2
            if lively, let rows = rows(cg) {
                let window = min(rows.count, max(1, Int((height / h * CGFloat(rows.count)).rounded()))), last = rows.count - window
                if last > 0 {
                    var sum = rows[0..<window].reduce(0, +), best = (score: sum, at: 0)
                    for y in 1...last {
                        sum += rows[y + window - 1] - rows[y - 1]
                        // The top wins unless something further down clearly has more to show.
                        let score = sum * (1 - 0.15 * Double(y) / Double(last))
                        if score > best.score { best = (score, y) }
                    }
                    top = CGFloat(best.at) / CGFloat(rows.count) * h
                }
            }
            rect = CGRect(x: 0, y: min(max(0, top), max(0, h - height)), width: w, height: min(height, h))
        }
        // A sliver of margin is often left at a page's edge, and shows at this size.
        if lively, aspect > 1 { rect = rect.insetBy(dx: rect.width * 0.02, dy: rect.height * 0.02) }
        rect = rect.integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard rect.width >= 1, rect.height >= 1, let part = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: part)
    }
}

/// A chapter's picture, filling the frame it is given.
struct MangaChapterPicture: View {
    let manga: MangaSummary
    let chapter: MangaChapter
    /// Where reading stopped, from zero.
    var page: Int?
    let shape: MangaChapterPictures.Shape
    /// Off, every chapter has a cover: a page can give something away.
    @AppStorage(MangaChapterPicture.pagesKey) private var usesPages = true
    @State private var image: UIImage?

    static let pagesKey = "manga.chapterPages"
    private struct Job: Hashable { var id: String; var page: Int?; var shape: MangaChapterPictures.Shape; var usesPages, isSaved, isOffline: Bool }

    var body: some View {
        let shown = image ?? (usesPages ? MangaChapterPictures.shared.ready(chapter, page: page, shape: shape) : nil)
        Color.surface
            .overlay {
                if let shown { Image(uiImage: shown).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .accessibilityHidden(true)
            .task(id: Job(id: chapter.id, page: page, shape: shape, usesPages: usesPages, isSaved: MangaDownloads.shared.isSaved(chapter.id),
                          isOffline: OfflineMode.shared.isOn)) { await load() }
    }

    private func load() async {
        let pictures = MangaChapterPictures.shared
        // A page can be a while in coming; a cover holds its place.
        let holding = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, image == nil, let cover = await pictures.cover(of: chapter, in: manga, shape: shape) else { return }
            if !Task.isCancelled, image == nil { withAnimation(.easeOut(duration: 0.2)) { image = cover } }
        }
        defer { holding.cancel() }
        var found = usesPages ? await pictures.page(of: chapter, in: manga, page: page, shape: shape) : nil
        guard !Task.isCancelled else { return }
        if found == nil { found = await pictures.cover(of: chapter, in: manga, shape: shape) }
        guard !Task.isCancelled, let found, found !== image else { return }
        if image == nil, pictures.ready(chapter, page: page, shape: shape) === found { image = found } else { withAnimation(.easeOut(duration: 0.2)) { image = found } }
    }
}
