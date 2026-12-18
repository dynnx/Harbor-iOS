import SwiftUI

/// Picks a quality for a movie or an episode, or for more of a season at once.
struct DownloadSheet: View {
    let route: StreamRoute
    @State private var model: StreamPickerModel
    @State private var scope = Scope.one
    @State private var working: String?
    @State private var problem: String?
    @State private var showsAll = false
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    private let store = DownloadStore.shared

    private enum Scope: Hashable { case one, next, season }

    init(route: StreamRoute) {
        self.route = route
        _model = State(initialValue: StreamPickerModel(meta: route.meta, video: route.video))
    }

    /// The episodes a quality is picked for; empty for a movie.
    private func episodes(_ scope: Scope) -> [Video] {
        guard let video = route.video else { return [] }
        let season = route.meta.episodes(in: video.season ?? 1).filter { v in
            v.hasAired && store.item(metaId: route.meta.id, videoId: v.id).map { $0.state == .failed } ?? true
        }
        switch scope {
        case .one: return [video]
        case .next:
            guard let i = season.firstIndex(where: { $0.id == video.id }) else { return [video] }
            return Array(season[i...].prefix(5))
        case .season: return season
        }
    }

    private var scopes: [(Scope, String)] {
        let next = episodes(.next).count, season = episodes(.season).count
        var out: [(Scope, String)] = [(.one, "This episode")]
        if next > 1, next < season { out.append((.next, "Next \(next)")) }
        out.append((.season, "Season (\(season))"))
        return out
    }

    var body: some View {
        let choices = DownloadChoice.all(from: model.ranked.all, minutes: DownloadChoice.minutes(route.meta, route.video))
        let eligible = model.ranked.all.filter { DownloadStore.isEligible($0.stream) }
        NavigationStack {
            List {
                if route.video != nil, episodes(.season).count > 1 {
                    Section {
                        HarborSegments("Episodes", selection: $scope, options: scopes)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    if choices.isEmpty { waiting } else { ForEach(choices) { row($0) } }
                } header: {
                    SettingsHeader("Quality")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.isLoading, !choices.isEmpty { Text("Still asking other addons…") }
                        if let problem { Text(problem).foregroundStyle(Color.danger) }
                        if store.wifiOnly, store.onExpensiveNetwork { Text("You're on mobile data, so this waits for Wi-Fi. You can change that in Settings, under Data & downloads.") }
                        if scope != .one { Text("Sizes are for this episode. The others are picked to match.") }
                        Text("\(store.freeSpace.byteString) free on this device")
                    }
                }
                .harborRows()
                if scope == .one, eligible.count > choices.count {
                    Section {
                        DisclosureGroup("Every stream (\(eligible.count))", isExpanded: $showsAll) {
                            ForEach(eligible.prefix(60)) { s in
                                Button { start(s) } label: { label(s.headline, s.detailLine, nil, busy: working == s.id) }
                            }
                        }
                    }
                    .harborRows()
                }
            }
            .harborList()
            .contentMargins(.top, 8, for: .scrollContent)
            .disabled(working != nil)
            .navigationTitle(route.video?.episodeTag.map { "Download \($0)" } ?? "Download")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.canvas)
        .task { await model.load() }
    }

    private func row(_ c: DownloadChoice) -> some View {
        Button { start(c.stream, at: c.resolution) } label: {
            label(c.resolution.label, c.note, c.stream.parsed.size?.byteString, busy: working == c.stream.id)
        }
    }

    private func label(_ title: String, _ detail: String, _ size: String?, busy: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Studio.on ? .studio(Studio.bodySize, .medium) : .system(size: 16, weight: .semibold)).foregroundStyle(Color.ink)
                Text(detail).font(Studio.on ? .studio(Studio.metaSize) : .system(size: 13)).foregroundStyle(Color.inkMuted).lineLimit(2)
            }
            Spacer(minLength: 8)
            if let size { Text(size).font(Studio.on ? .studio(Studio.metaSize) : .system(size: 14)).monospacedDigit().foregroundStyle(Color.inkMuted) }
            if busy { ProgressView().controlSize(.small) } else {
                Image(systemName: Studio.on ? "arrow.down" : "arrow.down.circle").font(.system(size: Studio.on ? 15 : 19, weight: .medium))
                    .foregroundStyle(Studio.on ? Color.inkMuted : Color.accent).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var waiting: some View {
        if !AddonStore.shared.hasAnyStreamAddon, model.hasLoaded {
            VStack(alignment: .leading, spacing: 10) {
                Text("Downloads come from your stream addons, and none is installed yet.").foregroundStyle(Color.inkMuted)
                Button("Open Addons") {
                    dismiss()
                    router.sheet = .addons
                }
                .modifier(WhitePill())
            }
        } else if model.hasLoaded {
            VStack(alignment: .leading, spacing: 10) {
                Text(!model.ranked.rejected.isEmpty && model.ranked.all.isEmpty ? "Everything your addons found looks fake or like another title, so nothing is offered."
                     : model.ranked.all.isEmpty ? "None of your addons has a stream for this." : "There are streams for this, but none that can be saved. Only direct video files can, such as debrid links.")
                    .foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                Button("Try again") { Task { await model.load() } }
                    .modifier(WhitePill())
            }
        } else {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Looking for files…").foregroundStyle(Color.inkMuted)
            }
            .frame(minHeight: 44)
        }
    }

    /// The episode on show takes the stream that was tapped; the others take one like it.
    private func start(_ s: ScoredStream, at resolution: Resolution? = nil) {
        Haptics.tap()
        problem = nil
        working = s.id
        // Before this episode gets its download: the list leaves out what has one.
        let others = scope == .one ? [] : episodes(scope).filter { $0.id != route.video?.id }
        Task {
            defer { working = nil }
            do {
                if store.item(for: route).map({ $0.state == .failed }) ?? true {
                    try await store.enqueue(meta: route.meta, video: route.video, stream: s.stream, quality: s.headline,
                                            sizeHint: s.parsed.size, subtitles: model.subtitles)
                }
                store.enqueue(others, of: route.meta, resolution: resolution ?? s.parsed.resolution)
                Haptics.success()
                dismiss()
            } catch is CancellationError {
            } catch {
                Haptics.warn()
                problem = error.localizedDescription
            }
        }
    }
}

/// The white pill in Studio, the list's own link button in the classic look.
private struct WhitePill: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if Studio.on { content.buttonStyle(.studio(.primary, size: .small)).padding(.vertical, 4) } else { content }
    }
}

/// What a title's download is doing, as the symbol and words its buttons show.
@MainActor
struct DownloadStatus {
    let item: DownloadItem?
    let isPreparing: Bool

    init(_ route: StreamRoute) {
        item = DownloadStore.shared.item(for: route)
        isPreparing = route.video.map { DownloadStore.shared.preparing.contains($0.id) } ?? false
    }

    var symbol: String {
        switch item?.state {
        case .completed: "checkmark.circle.fill"
        case .downloading: "arrow.down.circle.dotted"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.circle"
        case nil: isPreparing ? "arrow.down.circle.dotted" : "arrow.down.circle"
        }
    }
    var title: String {
        switch item?.state {
        case .completed: "Downloaded"
        case .downloading: item.map { $0.bytesReceived > 0 ? "Downloading · \(Int($0.fraction * 100))%" : "Starting download…" } ?? ""
        case .paused: "Download paused"
        case .failed: "Download failed"
        case nil: isPreparing ? "Finding a file…" : "Download"
        }
    }
}

/// Starts a download, then shows how it is going and what can be done about it.
struct DownloadButton<Label: View>: View {
    let route: StreamRoute
    /// Titles compare by id alone, so without this SwiftUI would keep the bare one a page opens with.
    private let details: Int
    private let label: (DownloadStatus) -> Label
    @State private var picking = false

    init(route: StreamRoute, @ViewBuilder label: @escaping (DownloadStatus) -> Label) {
        self.route = route
        self.label = label
        var h = Hasher()
        h.combine(route.meta.name)
        h.combine(route.meta.poster)
        h.combine(route.meta.runtime)
        h.combine(route.meta.videos?.count)
        details = h.finalize()
    }

    var body: some View {
        let status = DownloadStatus(route), store = DownloadStore.shared
        Group {
            if let item = status.item {
                Menu {
                    switch item.state {
                    case .completed:
                        Button { if let r = try? store.playbackRequest(for: item) { PlayerPresenter.shared.play(r) } } label: { SwiftUI.Label("Play", systemImage: "play.fill") }
                    case .downloading: Button { store.pause(item.id) } label: { SwiftUI.Label("Pause", systemImage: "pause.fill") }
                    case .paused: Button { store.resume(item.id) } label: { SwiftUI.Label("Resume", systemImage: "arrow.down.circle") }
                    case .failed:
                        if let error = item.error { Text(error) }
                        Button { store.resume(item.id) } label: { SwiftUI.Label("Try again", systemImage: "arrow.clockwise") }
                        Button { picking = true } label: { SwiftUI.Label("Pick another file", systemImage: "list.bullet") }
                    }
                    Button(role: .destructive) { store.delete(item.id) } label: {
                        SwiftUI.Label(item.state == .completed ? "Delete download" : "Cancel download", systemImage: "trash")
                    }
                } label: { label(status) }
            } else if status.isPreparing {
                Menu { Button("Stop looking", role: .destructive) { store.stopPreparing() } } label: { label(status) }
            } else {
                Button {
                    Haptics.tap()
                    picking = true
                } label: { label(status) }
            }
        }
        .sheet(isPresented: $picking) { DownloadSheet(route: route) }
        .accessibilityLabel([status.title, route.video?.episodeTag].compactMap { $0 }.joined(separator: ", "))
    }
}
