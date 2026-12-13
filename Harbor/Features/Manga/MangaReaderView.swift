import SwiftUI
import UIKit
import Observation

/// One reading session: the title's chapter list, the open chapter's pages, and where the reader is.
@Observable
@MainActor
final class MangaReaderModel {
    let manga: MangaSummary
    private(set) var chapters: [MangaChapter] = []
    private(set) var index = 0
    private(set) var pages: [URL] = []
    private(set) var isLoading = true
    private(set) var error: String?
    /// Zero-based page being read.
    private(set) var page = 0
    /// Bumped for every chapter load so the page views start fresh.
    private(set) var loadToken = 0
    /// Page the views should scroll to (on open, slider, tap zones); `jumpTick` changes with each request.
    private(set) var jumpPage = 0
    private(set) var jumpTick = 0
    /// Width ÷ height of pages that have loaded, so the strip keeps its layout while scrolling back.
    var aspects: [URL: CGFloat] = [:]

    /// The open chapter lives on a publisher's site.
    private(set) var external: URL?

    @ObservationIgnored private var isRenewing = false
    @ObservationIgnored private var renewedAt = Date.distantPast
    @ObservationIgnored private var completed = false
    @ObservationIgnored private var requestedChapterId: String?
    private let store = MangaStore.shared

    init(manga: MangaSummary) { self.manga = manga }

    var chapter: MangaChapter? { chapters.indices.contains(index) ? chapters[index] : nil }
    var hasNext: Bool { index + 1 < chapters.count }
    var hasPrevious: Bool { index > 0 }
    var nextChapter: MangaChapter? { hasNext ? chapters[index + 1] : nil }

    func start(chapterId: String?) async {
        requestedChapterId = chapterId
        isLoading = true
        error = nil
        do {
            chapters = try await store.chapters(for: manga)
        } catch {
            self.error = error.localizedDescription
            isLoading = false
            return
        }
        guard !chapters.isEmpty else {
            error = "The source lists no chapters for this title."
            isLoading = false
            return
        }
        var target = 0
        if let chapterId, let i = chapters.firstIndex(where: { $0.id == chapterId }) {
            target = i
        } else if let e = store.progressEntry(manga.id), let i = chapters.firstIndex(where: { $0.id == e.chapterId }) {
            // Resume: the chapter in progress, or the one after it when that was finished.
            target = e.completed == true ? min(i + 1, chapters.count - 1) : i
        } else if let i = chapters.firstIndex(where: { !store.isRead(manga.id, $0) }) {
            target = i
        }
        await open(target)
    }

    func retry() async {
        if chapters.isEmpty { await start(chapterId: requestedChapterId) } else { await open(index) }
    }

    func open(_ i: Int) async {
        guard chapters.indices.contains(i) else { return }
        index = i
        let chapter = chapters[i]
        isLoading = true
        error = nil
        pages = []
        completed = false
        external = chapter.externalURL.flatMap(URL.init(string:))
        if external != nil {
            error = "\(chapter.label) is on \(chapter.externalSite ?? "the publisher's site"), not here."
            isLoading = false
            return
        }
        do {
            let urls = try await fetchPages(chapter)
            guard index == i else { return }
            guard !urls.isEmpty else {
                error = "This chapter has no pages. The source may have removed it."
                isLoading = false
                return
            }
            // Where this device left off, else where the server says another device did.
            var resume = store.resumePage(mangaId: manga.id, chapterId: chapter.id)
                ?? ((!chapter.serverRead ? chapter.serverPage : nil) ?? 0)
            resume = min(max(0, resume), urls.count - 1)
            pages = urls
            page = resume
            jumpPage = resume
            loadToken += 1
            isLoading = false
            record()
        } catch {
            guard index == i else { return }
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    private func fetchPages(_ chapter: MangaChapter) async throws -> [URL] {
        if let saved = MangaDownloads.shared.pages(chapter.id) { return saved }
        guard let client = store.client(owning: manga) else { throw MangaDexError(message: "The source this title came from is turned off.") }
        return try await client.pageUrls(chapter.id).compactMap(URL.init(string:))
    }

    /// Page addresses from MangaDex expire after a while. Asks for new ones without losing the place.
    func renewPages() async {
        guard !isRenewing, let chapter, Date().timeIntervalSince(renewedAt) > 20 else { return }
        isRenewing = true
        defer { isRenewing = false }
        renewedAt = Date()
        guard let urls = try? await fetchPages(chapter), urls.count == pages.count, self.chapter?.id == chapter.id else { return }
        for (old, new) in zip(pages, urls) where aspects[new] == nil { aspects[new] = aspects[old] }
        pages = urls
    }

    /// The views report the page now in front. In paged mode showing the last page finishes the chapter
    /// (desktop's rule); the vertical strip finishes it when its end is reached.
    func setPage(_ p: Int, paged: Bool) {
        guard pages.indices.contains(p) else { return }
        let finishes = paged && p >= pages.count - 1 && !completed
        guard p != page || finishes else { return }
        page = p
        if finishes { completed = true }
        record()
    }

    func reachedEnd() {
        guard !pages.isEmpty, !completed else { return }
        completed = true
        page = pages.count - 1
        record()
    }

    private func record() {
        guard let chapter, !pages.isEmpty else { return }
        store.record(manga: manga, chapter: chapter, page: page + 1, totalPages: pages.count, completed: completed)
    }

    func jump(to p: Int) {
        guard !pages.isEmpty else { return }
        jumpPage = min(max(0, p), pages.count - 1)
        jumpTick += 1
    }

    /// Skipped chapters and publisher sites are the reader's decision, so those wait for a tap.
    var opensNextByItself: Bool {
        guard store.prefs.autoNextChapter, let nextChapter else { return false }
        return nextChapter.externalURL == nil && nextChapter.gap(after: chapter?.chapter.flatMap(Double.init)) == nil
    }

    func next() { if hasNext { Task { await open(index + 1) } } }
    func previous() { if hasPrevious { Task { await open(index - 1) } } }
}

/// Full-screen reader: a vertical strip or one page at a time, pinch to zoom, tap to show the controls.
struct MangaReaderView: View {
    let request: MangaReaderRequest

    @State private var model: MangaReaderModel
    @State private var chrome = true
    @State private var scrub: Double = 0
    @State private var isScrubbing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    private let store = MangaStore.shared

    init(request: MangaReaderRequest) {
        self.request = request
        _model = State(initialValue: MangaReaderModel(manga: request.manga))
    }

    private var background: Color {
        let v = store.prefs.bg.hex
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            content
            if chrome || model.isLoading || model.error != nil {
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    if !model.pages.isEmpty { bottomBar }
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(!chrome)
        .persistentSystemOverlays(chrome ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .task { await model.start(chapterId: request.chapterId) }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = store.prefs.keepAwake }
        .onChange(of: store.prefs.keepAwake) { UIApplication.shared.isIdleTimerDisabled = store.prefs.keepAwake }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            store.flush()
        }
        .onChange(of: model.page) { if !isScrubbing { scrub = Double(model.page) } }
    }

    private func toggleChrome() { withAnimation(.easeInOut(duration: 0.18)) { chrome.toggle() } }

    @ViewBuilder
    private var content: some View {
        if let error = model.error {
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(.white.opacity(0.7))
                Text(error).font(.system(size: 15)).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center)
                if let url = model.external {
                    Link("Open it there", destination: url).buttonStyle(GlassPillStyle())
                    if model.hasNext { Button("Next chapter") { model.next() }.buttonStyle(GlassPillStyle()) }
                } else {
                    Button("Try again") { Task { await model.retry() } }.buttonStyle(GlassPillStyle())
                }
            }
            .padding(32)
        } else if model.isLoading {
            ProgressView().tint(.white)
        } else {
            // Pages are drawn at up to 1.5× the screen width so a pinch stays readable without holding
            // full-size scans in memory.
            GeometryReader { geo in
                let px = Int(min(geo.size.width * displayScale * 1.5, 2000))
                Group {
                    switch store.prefs.mode {
                    case .long: MangaLongStrip(model: model, pixelWidth: px, onTap: toggleChrome)
                    case .paged: MangaPagedStrip(model: model, pixelWidth: px, onTap: toggleChrome)
                    }
                }
                .id("\(model.loadToken)-\(store.prefs.mode.rawValue)")
            }
            .ignoresSafeArea()
        }
    }

    // MARK: Controls

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close reader")
            VStack(alignment: .leading, spacing: 1) {
                Text(model.manga.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if let c = model.chapter {
                    Text(c.subtitle.map { "\(c.label) · \($0)" } ?? c.label)
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            settingsMenu
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial.opacity(0.96), ignoresSafeAreaEdges: .top)
        .environment(\.colorScheme, .dark)
    }

    private var settingsMenu: some View {
        @Bindable var store = store
        return Menu {
            Picker("Layout", selection: $store.prefs.mode) {
                ForEach(MangaReaderMode.allCases) { m in Label(m.title, systemImage: m.symbol).tag(m) }
            }
            Picker("Background", selection: $store.prefs.bg) {
                ForEach(MangaReaderBackground.allCases) { b in Text(b.title).tag(b) }
            }
            Toggle("Right to left (paged)", isOn: $store.prefs.rtl)
            Toggle("Open next chapter at the end", isOn: $store.prefs.autoNextChapter)
            Toggle("Keep screen awake", isOn: $store.prefs.keepAwake)
        } label: {
            Image(systemName: "textformat.size").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Reader settings")
    }

    private var bottomBar: some View {
        let last = max(model.pages.count - 1, 1)
        let flipped = store.prefs.mode == .paged && store.prefs.rtl
        return HStack(spacing: 8) {
            Button { model.previous() } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
            }
            .disabled(!model.hasPrevious)
            .opacity(model.hasPrevious ? 1 : 0.35)
            .accessibilityLabel("Previous chapter")
            Slider(value: $scrub, in: 0...Double(last), step: 1) { editing in
                isScrubbing = editing
                if !editing { model.jump(to: Int(scrub)) }
            }
            .tint(Color.accent)
            .disabled(model.pages.count < 2)
            .environment(\.layoutDirection, flipped ? .rightToLeft : .leftToRight)
            .accessibilityLabel("Page")
            .accessibilityValue("\(Int(scrub) + 1) of \(model.pages.count)")
            Text("\((isScrubbing ? Int(scrub) : model.page) + 1) / \(model.pages.count)")
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .frame(minWidth: 58)
            Button { model.next() } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
            }
            .disabled(!model.hasNext)
            .opacity(model.hasNext ? 1 : 0.35)
            .accessibilityLabel("Next chapter")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .background(.ultraThinMaterial.opacity(0.96), ignoresSafeAreaEdges: .bottom)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Vertical strip

/// Desktop's "long" mode: every page stacked in one scroll. Pinch (or double-tap) widens the strip, which
/// then also scrolls sideways.
struct MangaLongStrip: View {
    let model: MangaReaderModel
    let pixelWidth: Int
    var onTap: () -> Void

    @State private var position: Int?
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width * zoom
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.pages.enumerated()), id: \.offset) { i, url in
                        MangaStripPage(model: model, url: url, width: width, pixelWidth: pixelWidth)
                            .id(i)
                    }
                    MangaChapterEnd(model: model, autoAdvance: false)
                        .frame(width: geo.size.width)
                        .padding(.top, 40)
                        .padding(.bottom, 130)      // clear of the page bar
                        .id(-1)
                        .onAppear { model.reachedEnd() }
                }
                .frame(width: width)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $position, anchor: .top)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollIndicators(.hidden)
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { v in zoom = min(3, max(1, zoomBase * v.magnification)) }
                    .onEnded { _ in zoomBase = zoom }
            )
            .onTapGesture(count: 2) {
                withAnimation(.harbor(0.3)) { zoom = zoom > 1.01 ? 1 : 2 }
                zoomBase = zoom
            }
            .onTapGesture { onTap() }
            .onChange(of: position) {
                guard let p = position, p >= 0 else { return }
                model.setPage(p, paged: false)
                prefetch(around: p)
            }
            .onChange(of: model.jumpTick) { position = model.jumpPage }
            .task {
                prefetch(around: model.jumpPage)
                guard model.jumpPage > 0 else { return }
                // Let the first layout pass finish before asking for the resume page.
                try? await Task.sleep(for: .milliseconds(80))
                position = model.jumpPage
            }
        }
    }

    private func prefetch(around p: Int) {
        let urls = (p + 1...p + 3).filter { model.pages.indices.contains($0) }.map { model.pages[$0] }
        MangaImageLoader.shared.prefetch(urls, widthPx: pixelWidth)
    }
}

struct MangaStripPage: View {
    let model: MangaReaderModel
    let url: URL
    let width: CGFloat
    let pixelWidth: Int

    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        // Until a page has loaded, assume a common manga page shape so the strip does not collapse.
        let aspect = model.aspects[url] ?? 0.7
        ZStack {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high)
            } else if failed {
                MangaPageFailure { retry() }
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(width: width, height: width / aspect)
        .task(id: "\(attempt)|\(url.absoluteString)") {
            guard image == nil else { return }
            failed = false
            if let hit = MangaImageLoader.shared.cached(url, widthPx: pixelWidth) { show(hit); return }
            let loaded = await MangaImageLoader.shared.image(url, widthPx: pixelWidth)
            guard !Task.isCancelled else { return }
            if let loaded { show(loaded) } else { failed = true }
        }
    }

    private func retry() {
        Task { await model.renewPages(); failed = false; attempt += 1 }
    }

    private func show(_ img: UIImage) {
        image = img
        guard img.size.height > 0 else { return }
        let a = img.size.width / img.size.height
        if model.aspects[url] != a { model.aspects[url] = a }
    }
}

struct MangaPageFailure: View {
    var retry: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.badge.exclamationmark").font(.system(size: 26)).foregroundStyle(.white.opacity(0.6))
            Text("This page didn't load").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
            Button("Retry", action: retry).buttonStyle(GlassPillStyle())
        }
    }
}

/// What follows the last page: the way into the next chapter, or the end of what is out.
struct MangaChapterEnd: View {
    let model: MangaReaderModel
    /// Paged mode moves on by itself when this page is reached and the preference is on.
    var autoAdvance: Bool

    var body: some View {
        VStack(spacing: 12) {
            if let group = model.chapter?.group {
                Text("Translated by \(group)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            }
            if let next = model.nextChapter {
                Text("End of \(model.chapter?.label ?? "chapter")")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
                let gap = next.gap(after: model.chapter?.chapter.flatMap(Double.init))
                if let gap { Text(gap).font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center) }
                if autoAdvance, model.opensNextByItself {
                    ProgressView().tint(.white)
                    Text("Opening \(next.label)…").font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                } else {
                    Button { model.next() } label: { Label("Next: \(next.label)", systemImage: "arrow.right") }
                        .buttonStyle(PrimaryPillStyle(tint: .white, foreground: .black))
                }
            } else {
                Image(systemName: "checkmark.circle").font(.system(size: 30)).foregroundStyle(.white.opacity(0.7))
                Text("You're caught up").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                Text("That was the latest chapter this source has.")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Paged

/// Desktop's "paged" mode: one page per screen, swiped sideways (right-to-left by default, as manga reads),
/// each page with its own pinch and double-tap zoom.
struct MangaPagedStrip: View {
    let model: MangaReaderModel
    let pixelWidth: Int
    var onTap: () -> Void

    @State private var position: Int?
    private let store = MangaStore.shared

    var body: some View {
        let rtl = store.prefs.rtl
        GeometryReader { geo in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(model.pages.enumerated()), id: \.offset) { i, url in
                        MangaZoomPage(model: model, url: url, pixelWidth: pixelWidth) { x in tapped(x, rtl: rtl) }
                            .frame(width: geo.size.width, height: geo.size.height)
                            .environment(\.layoutDirection, .leftToRight)
                            .id(i)
                    }
                    MangaChapterEnd(model: model, autoAdvance: true)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { onTap() }
                        .environment(\.layoutDirection, .leftToRight)
                        .id(-1)
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .onChange(of: position) {
                guard let p = position else { return }
                if p == -1 {
                    model.reachedEnd()
                    if model.opensNextByItself { model.next() }
                } else {
                    model.setPage(p, paged: true)
                    prefetch(around: p)
                }
            }
            .onChange(of: model.jumpTick) { position = model.jumpPage }
            .task {
                prefetch(around: model.jumpPage)
                if model.jumpPage > 0 {
                    try? await Task.sleep(for: .milliseconds(80))
                    position = model.jumpPage
                } else {
                    model.setPage(0, paged: true)
                }
            }
        }
    }

    /// Tap the outer quarters to turn the page, the middle to show the controls.
    private func tapped(_ x: CGFloat, rtl: Bool) {
        let current = position ?? model.page
        if x < 0.25 || x > 0.75 {
            let forward = (x > 0.75) != rtl
            let target = current + (forward ? 1 : -1)
            guard target >= 0 else { return }
            withAnimation(.harbor(0.3)) { position = target < model.pages.count ? target : -1 }
        } else {
            onTap()
        }
    }

    private func prefetch(around p: Int) {
        let urls = [p + 1, p + 2, p - 1].filter { model.pages.indices.contains($0) }.map { model.pages[$0] }
        MangaImageLoader.shared.prefetch(urls, widthPx: pixelWidth)
    }
}

struct MangaZoomPage: View {
    let model: MangaReaderModel
    let url: URL
    let pixelWidth: Int
    /// Tap position across the page, 0 (left edge) to 1 (right edge).
    var onTap: (CGFloat) -> Void

    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let image {
                MangaZoomableImage(image: image, onTap: onTap)
            } else {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { onTap(0.5) }
                if failed {
                    MangaPageFailure { Task { await model.renewPages(); failed = false; attempt += 1 } }
                } else {
                    ProgressView().tint(.white)
                }
            }
        }
        .task(id: "\(attempt)|\(url.absoluteString)") {
            guard image == nil else { return }
            failed = false
            if let hit = MangaImageLoader.shared.cached(url, widthPx: pixelWidth) { image = hit; return }
            let loaded = await MangaImageLoader.shared.image(url, widthPx: pixelWidth)
            guard !Task.isCancelled else { return }
            if let loaded { image = loaded } else { failed = true }
        }
    }
}

/// A page inside a zooming scroll view: pinch up to 4×, double-tap to zoom in on a spot and back out.
/// At rest it does not scroll, so sideways swipes pass through to the pager around it.
struct MangaZoomableImage: UIViewRepresentable {
    let image: UIImage
    var onTap: (CGFloat) -> Void

    final class ZoomView: UIScrollView {
        let imageView = UIImageView()
        override func layoutSubviews() {
            super.layoutSubviews()
            if zoomScale <= minimumZoomScale + 0.001 {
                imageView.frame = CGRect(origin: .zero, size: bounds.size)
                contentSize = bounds.size
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onTap: (CGFloat) -> Void
        init(onTap: @escaping (CGFloat) -> Void) { self.onTap = onTap }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? ZoomView)?.imageView }

        @objc func singleTap(_ g: UITapGestureRecognizer) {
            guard let v = g.view, v.bounds.width > 0 else { return }
            onTap(g.location(in: v).x / v.bounds.width)
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let v = g.view as? ZoomView else { return }
            if v.zoomScale > v.minimumZoomScale + 0.01 {
                v.setZoomScale(v.minimumZoomScale, animated: true)
            } else {
                let scale: CGFloat = 2.5
                let p = g.location(in: v.imageView)
                let size = CGSize(width: v.bounds.width / scale, height: v.bounds.height / scale)
                v.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height),
                       animated: true)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    func makeUIView(context: Context) -> ZoomView {
        let v = ZoomView()
        v.delegate = context.coordinator
        v.minimumZoomScale = 1
        v.maximumZoomScale = 4
        v.bouncesZoom = true
        v.showsVerticalScrollIndicator = false
        v.showsHorizontalScrollIndicator = false
        v.contentInsetAdjustmentBehavior = .never
        v.backgroundColor = .clear
        v.imageView.contentMode = .scaleAspectFit
        v.imageView.image = image
        v.addSubview(v.imageView)
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap(_:)))
        single.require(toFail: double)
        v.addGestureRecognizer(double)
        v.addGestureRecognizer(single)
        return v
    }

    func updateUIView(_ v: ZoomView, context: Context) {
        context.coordinator.onTap = onTap
        if v.imageView.image !== image { v.imageView.image = image }
    }
}
