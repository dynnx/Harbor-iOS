import SwiftUI
import Observation

@MainActor
@Observable
final class StreamPickerModel {
    let meta: MetaItem
    let video: Video?

    private(set) var ranked: RankedStreams = .empty
    private(set) var answered = 0
    private(set) var total = 0
    private(set) var isLoading = false
    private(set) var failures: [String] = []
    private(set) var subtitles: [SubtitleTrack] = []
    private(set) var hasLoaded = false
    @ObservationIgnored private var raw: [AddonStream] = []

    init(meta: MetaItem, video: Video?) { self.meta = meta; self.video = video }

    var pendingAddons: Int { max(total - answered, 0) }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        failures = []; answered = 0
        let target = PlaybackBuilder.streamTarget(meta: meta, video: video)
        total = AddonStore.shared.streamAddons(type: target.type, id: target.id).count
        raw = PlaybackBuilder.embeddedStreams(meta: meta, video: video)
        if !raw.isEmpty { ranked = await PlaybackBuilder.rank(raw, meta: meta, video: video) }

        async let subs = AddonStore.shared.subtitles(type: target.type, id: target.id)
        for await batch in AddonStore.shared.streams(type: target.type, id: target.id) {
            answered += 1
            if let e = batch.error { failures.append("\(batch.addon.manifest.name): \(e)") }
            guard !batch.streams.isEmpty else { continue }
            raw += batch.streams
            let result = await PlaybackBuilder.rank(raw, meta: meta, video: video)
            guard !Task.isCancelled else { return }
            withAnimation(.harbor(0.3)) { ranked = result }
        }
        subtitles = await subs
        isLoading = false
        hasLoaded = true
    }
}

struct StreamPickerView: View {
    let route: StreamRoute
    @State private var model: StreamPickerModel
    @State private var tier: StreamTier?
    @State private var showRejected = false
    @State private var resolvingId: String?
    @State private var alert: String?
    @State private var didAutoPlay = false
    @State private var startOver = false
    @State private var downloadNotice: StreamDownloadNotice?
    @Environment(\.openURL) private var openURL
    @Environment(AppRouter.self) private var router

    init(route: StreamRoute) {
        self.route = route
        _model = State(initialValue: StreamPickerModel(meta: route.meta, video: route.video))
    }

    private var visible: [ScoredStream] {
        guard let tier else { return model.ranked.all }
        return model.ranked.all.filter { $0.tier == tier }
    }

    var body: some View {
        let store = AddonStore.shared
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                header
                if !store.hasAnyStreamAddon && model.ranked.all.isEmpty {
                    EmptyStateView(symbol: "puzzlepiece.extension", title: "No stream addons yet",
                                   message: "Harbor ships no sources of its own. Install a stream addon you're authorized to use and its streams will show up here.",
                                   actionTitle: "Open Addons") { router.sheet = .addons }
                        .frame(minHeight: 380)
                } else if model.ranked.all.isEmpty && model.isLoading {
                    ForEach(0..<6, id: \.self) { _ in Skeleton().frame(height: 86) }
                } else if model.ranked.all.isEmpty && model.hasLoaded {
                    EmptyStateView(symbol: "exclamationmark.magnifyingglass", title: "No streams found",
                                   message: emptyMessage, actionTitle: "Try again") { Task { await model.load() } }
                        .frame(minHeight: 340)
                } else {
                    if model.ranked.byTier.count > 1 { tierBar }
                    if let resumeAt {
                        Picker("Start", selection: $startOver) {
                            Text("Resume at \(resumeAt.clockString)").tag(false)
                            Text("Start over").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    if tier == nil, let best = model.ranked.primary {
                        StreamRow(stream: best, isBest: true, isResolving: resolvingId == best.id) { play(best) }
                            .streamDownloadMenu(best, media: route, play: { play(best) }, download: { download(best) })
                    }
                    ForEach(visible.filter { tier != nil || $0.id != model.ranked.primary?.id }) { s in
                        StreamRow(stream: s, isBest: false, isResolving: resolvingId == s.id) { play(s) }
                            .streamDownloadMenu(s, media: route, play: { play(s) }, download: { download(s) })
                    }
                }
                if !model.ranked.rejected.isEmpty { rejectedSection }
                if !model.failures.isEmpty && model.hasLoaded {
                    Text(model.failures.joined(separator: "\n"))
                        .font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                        .padding(.top, 6)
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 28)
        }
        .harborBackground()
        .navigationTitle("Streams")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .onChange(of: model.hasLoaded) { _, loaded in if loaded { autoPlayIfWanted() } }
        .alert("Can't play this stream", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            if alert?.contains("streaming server") == true {
                Button("Open Settings") { router.sheet = .settings }
            }
            Button("OK", role: .cancel) {}
        } message: { Text(alert ?? "") }
        .streamDownloadNotice($downloadNotice)
    }

    /// Saves a direct stream for offline viewing (long-press → Download).
    private func download(_ s: ScoredStream) {
        Haptics.tap()
        downloadNotice = StreamDownloadNotice(text: "Preparing download…", isWorking: true)
        Task {
            do {
                try await DownloadStore.shared.enqueue(meta: route.meta, video: route.video, stream: s.stream,
                                                       quality: s.headline, sizeHint: s.parsed.size,
                                                       subtitles: model.subtitles)
                Haptics.success()
                downloadNotice = StreamDownloadNotice(text: "Download started. Find it in Downloads.")
            } catch is CancellationError {
                downloadNotice = nil
            } catch {
                Haptics.warn()
                downloadNotice = StreamDownloadNotice(text: error.localizedDescription, isFailure: true)
            }
        }
    }

    private var emptyMessage: String {
        if model.ranked.rejected.isEmpty {
            return "None of your addons returned a stream for this title. It may not be released yet, or your addons don't cover it."
        }
        return "Every result was filtered out as a fake or mismatch. You can review the hidden results below."
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(route.meta.name)
                .font(.display(24, weight: .medium)).foregroundStyle(Color.ink).lineLimit(2)
            if let v = route.video {
                Text([v.episodeTag, v.title].compactMap { $0 }.joined(separator: " — "))
                    .font(.system(size: 15)).foregroundStyle(Color.inkMuted).lineLimit(2)
            }
            HStack(spacing: 8) {
                if model.isLoading {
                    ProgressView().controlSize(.small).tint(.inkMuted)
                    Text(model.total == 0 ? "Checking addons…" : "\(model.answered) of \(model.total) addons answered")
                } else if model.hasLoaded {
                    let n = model.ranked.all.count
                    Text("\(n) stream\(n == 1 ? "" : "s"), best first")
                }
            }
            .font(.system(size: 13)).foregroundStyle(Color.inkSubtle)
            .padding(.top, 2)
            .frame(minHeight: 20)
        }
        .padding(.top, 8).padding(.bottom, 4)
    }

    private var tierBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(title: "All", isSelected: tier == nil) { withAnimation(.harbor()) { tier = nil } }
                ForEach(model.ranked.byTier, id: \.tier) { group in
                    Chip(title: "\(group.tier.label) · \(group.streams.count)", isSelected: tier == group.tier) {
                        withAnimation(.harbor()) { tier = group.tier }
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var rejectedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.harbor()) { showRejected.toggle() }
            } label: {
                HStack {
                    Image(systemName: "shield.lefthalf.filled")
                    Text("\(model.ranked.rejected.count) hidden as fake or mismatched")
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(showRejected ? 180 : 0))
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.inkMuted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showRejected {
                ForEach(model.ranked.rejected) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.reason).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.danger)
                        Text(r.parsed.stream.fullText)
                            .font(.system(size: 12)).foregroundStyle(Color.inkSubtle).lineLimit(3)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .harborCard(radius: Radius.md)
                }
            }
        }
        .padding(.top, 10)
    }

    /// Where this title was left, when it can be resumed.
    private var resumeAt: Double? {
        guard AppSettings.shared.resumePlayback else { return nil }
        let media = PlaybackBuilder.mediaRef(meta: route.meta, video: route.video)
        return LibraryStore.shared.resumePoint(metaId: route.meta.id, videoId: media.videoId)?.position
    }

    private func autoPlayIfWanted() {
        guard route.autoPlay, AppSettings.shared.autoPlayBestStream, !didAutoPlay,
              let best = model.ranked.primary, PlaybackBuilder.canPlay(best.stream) else { return }
        didAutoPlay = true
        play(best, automatic: true)
    }

    private func play(_ s: ScoredStream, automatic: Bool = false) {
        guard resolvingId == nil else { return }
        resolvingId = s.id
        Haptics.tap()
        Task {
            defer { resolvingId = nil }
            do {
                let req = try await PlaybackBuilder.request(meta: route.meta, video: route.video, pick: s,
                                                            ranked: model.ranked, subtitles: model.subtitles, automatic: automatic,
                                                            startOver: startOver)
                PlayerPresenter.shared.play(req)
            } catch StreamResolveError.external(let url) {
                openURL(url)
            } catch {
                Haptics.warn()
                alert = error.localizedDescription
            }
        }
    }
}

struct StreamRow: View {
    let stream: ScoredStream
    var isBest: Bool
    var isResolving: Bool
    var action: () -> Void

    private var playable: Bool { PlaybackBuilder.canPlay(stream.stream) || stream.stream.ytId != nil || stream.stream.externalUrl != nil }

    private var tierTint: Color {
        switch stream.tier {
        case .uhdDv, .uhdHdr, .uhd: .accent
        case .p1080Hdr, .p1080: .ink
        case .rough: .danger
        default: .inkMuted
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 2) {
                    Text(stream.parsed.resolution.label)
                        .font(.system(size: 15, weight: .heavy)).foregroundStyle(tierTint)
                    if let hdr = stream.parsed.hdr {
                        Text(hdr.label).font(.system(size: 9.5, weight: .bold)).foregroundStyle(Color.inkMuted)
                    }
                }
                .frame(width: 58, height: 52)
                .background(Color.elevated, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    if isBest {
                        Label("Best match", systemImage: "sparkles")
                            .font(.system(size: 11.5, weight: .bold)).foregroundStyle(Color.accent)
                    }
                    FlowBadges(badges: stream.badges)
                    Text(stream.detailLine)
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.inkMuted).lineLimit(2)
                    if let name = (stream.stream.behaviorHints?.filename ?? stream.stream.title ?? stream.stream.description)?
                        .split(separator: "\n").first.map(String.init), !name.isEmpty {
                        Text(name).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle).lineLimit(2)
                    }
                    if !playable {
                        Label("Needs a streaming server", systemImage: "externaldrive.badge.exclamationmark")
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.inkSubtle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Group {
                    if isResolving {
                        ProgressView().tint(.ink)
                    } else {
                        Image(systemName: stream.isCached ? "bolt.fill" : (playable ? "play.fill" : "lock.fill"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(stream.isCached ? Color.accent : Color.inkMuted)
                    }
                }
                .frame(width: 28, height: 52)
            }
            .padding(12)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(isBest ? Color.accent.opacity(0.6) : Color.edgeSoft, lineWidth: isBest ? 1.5 : 1))
            .opacity(playable ? 1 : 0.6)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(isBest ? "Best match. " : "")\(stream.headline). \(stream.detailLine)\(stream.isCached ? ". Instant" : "")")
        .accessibilityAddTraits(.isButton)
    }
}

/// Badges on one line, clipped rather than wrapped (keeps row heights stable).
struct FlowBadges: View {
    let badges: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(badges.prefix(7).enumerated()), id: \.offset) { _, b in Badge(text: b) }
            }
        }
        .scrollDisabled(true)
        .frame(height: 20)
    }
}
