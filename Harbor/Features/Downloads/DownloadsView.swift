import SwiftUI

/// Offline downloads, grouped by show. This is the entry point for watching without a connection.
struct DownloadsView: View {
    private var store: DownloadStore { DownloadStore.shared }
    @State private var alert: String?
    private var hasManga: Bool { !ParentalStore.shared.hidesAnime && (!MangaDownloads.shared.saved.isEmpty || MangaDownloads.shared.waiting > 0) }

    @State private var filter: DownloadFilter?
    private var speed: TransferSpeed { TransferSpeed.shared }

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var classic: some View {
        Group {
            if store.items.isEmpty, !hasManga {
                EmptyStateView(symbol: "arrow.down.circle", title: "No downloads yet",
                               message: "Tap Download on a movie, an episode or a manga to keep it on this device and watch or read it offline.")
            } else {
                list
            }
        }
        .harborBackground()
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Downloads", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(alert ?? "") }
    }

    private var list: some View {
        List {
            if store.waitingForWiFi {
                Section {
                    StatusLine(kind: .info, text: "Waiting for Wi-Fi. Downloads continue on their own once you're connected.")
                }
                .listRowBackground(Color.clear)
            }
            if let problem = store.planProblem {
                Section { StatusLine(kind: .info, text: problem) }.listRowBackground(Color.clear)
            }
            if hasManga {
                Section {
                    NavigationLink { MangaDownloadsView() } label: {
                        LabeledContent { Text(MangaDownloads.shared.totalBytes.byteString) } label: { Label("Manga chapters", systemImage: "book.pages") }
                    }
                }
                .harborRows()
            }
            ForEach(store.groups) { group in
                Section {
                    ForEach(group.items) { item in
                        DownloadRow(item: item, showsName: group.id == "movies") { activate(item) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    withAnimation(.harbor()) { store.delete(item.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .contextMenu { menu(for: item) }
                    }
                } header: {
                    Text(group.title)
                }
                .harborRows()
            }
            Section {
                Text("Using \(store.bytesUsed.byteString) · \(store.freeSpace.byteString) free on this device")
                    .font(.footnote).foregroundStyle(Color.inkSubtle)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .listRowBackground(Color.clear)
        }
        .harborList()
    }

    @ViewBuilder private func menu(for item: DownloadItem) -> some View {
        switch item.state {
        case .completed:
            Button { activate(item) } label: { Label("Play", systemImage: "play.fill") }
        case .downloading:
            Button { store.pause(item.id) } label: { Label("Pause", systemImage: "pause.fill") }
        case .paused:
            Button { store.resume(item.id) } label: { Label("Resume", systemImage: "arrow.down.circle") }
        case .failed:
            Button { store.resume(item.id) } label: { Label("Try again", systemImage: "arrow.clockwise") }
        }
        Button(role: .destructive) {
            withAnimation(.harbor()) { store.delete(item.id) }
        } label: {
            Label(item.state == .completed ? "Delete download" : "Cancel download", systemImage: "trash")
        }
    }

    // MARK: Studio

    private var studio: some View {
        Group {
            if store.items.isEmpty, !hasManga {
                VStack(spacing: 0) {
                    studioHeader.padding(.top, 8)
                    StudioEmpty(symbol: "arrow.down.circle", title: "No downloads yet",
                                message: "Tap Download on a movie, an episode or a manga to keep it on this device and watch or read it offline.")
                }
                .navigationTitle("")
                .toolbarTitleDisplayMode(.inline)
            } else {
                studioList
            }
        }
        .harborBackground()
        .task { await speed.watch() }
        .alert("Downloads", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(alert ?? "") }
    }

    private func count(_ f: DownloadFilter) -> Int { store.items.count { f.takes($0.state) } }
    /// What was picked, else what is running, else everything.
    private var shown: DownloadFilter { filter ?? (count(.active) > 0 ? .active : .all) }

    private var studioHeader: some View {
        StudioPageHeader(title: "Downloads", count: store.items.count,
                         caption: "Using \(store.bytesUsed.byteString) · \(store.freeSpace.byteString) free on this device") {
            DownloadOptionsMenu()
        }
    }

    private var studioFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DownloadFilter.allCases.filter { $0 != .failed || count(.failed) > 0 || shown == .failed }, id: \.self) { f in
                    let n = count(f)
                    Chip(title: n > 0 && f != .all ? "\(f.name) \(n)" : f.name, isSelected: shown == f) {
                        withAnimation(.studioBase) { filter = f }
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private var studioList: some View {
        List {
            studioHeader.padding(.top, 8).studioListRow()
            studioFilters.padding(.top, 6).padding(.bottom, 4).studioListRow()
            studioNotes
            studioManga
            if shown == .all || shown == .completed { studioGroups } else { studioTransfers }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .contentMargins(.bottom, 40, for: .scrollContent)
        .studioBarTitle("Downloads")
    }

    @ViewBuilder private var studioNotes: some View {
        if store.waitingForWiFi {
            studioNote("wifi", "Waiting for Wi-Fi. Downloads continue on their own once you're connected.")
        }
        if let problem = store.planProblem { studioNote("info.circle", problem) }
    }

    private func studioNote(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
            Text(text).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .studioGroup()
        .padding(.horizontal, Spacing.page).padding(.vertical, 6)
        .studioListRow()
    }

    @ViewBuilder private var studioManga: some View {
        let manga = MangaDownloads.shared
        if hasManga, shown == .active ? manga.waiting > 0 : shown != .failed {
            NavigationLink { MangaDownloadsView() } label: {
                StudioRow(title: "Manga chapters", detail: [manga.waiting > 0 ? "\(manga.waiting) still to save" : nil, manga.totalBytes.byteString]
                    .compactMap { $0 }.joined(separator: " · ")) {
                    StudioRowSymbol(symbol: "book.pages")
                }
            }
            .padding(.horizontal, Spacing.page)
            .studioListRow()
        }
    }

    @ViewBuilder private var studioTransfers: some View {
        let items = store.groups.flatMap(\.items).filter { shown.takes($0.state) }
        if items.isEmpty {
            if !(shown == .active && hasManga && MangaDownloads.shared.waiting > 0) { studioNone }
        } else {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in studioRow(item, named: true).studioRise(i) }
        }
    }

    @ViewBuilder private var studioGroups: some View {
        let groups = store.groups.compactMap { g in
            let items = g.items.filter { shown.takes($0.state) }
            return items.isEmpty ? nil : (id: g.id, title: g.title, items: items)
        }
        if groups.isEmpty, !hasManga { studioNone }
        ForEach(groups, id: \.id) { group in
            StudioSectionTitle(group.title, caption: group.id == "movies" ? "\(group.items.count)"
                               : group.items.count == 1 ? "1 episode" : "\(group.items.count) episodes")
                .padding(.top, 22).padding(.bottom, 4)
                .studioListRow()
            ForEach(group.items) { studioRow($0, named: group.id == "movies") }
        }
    }

    private var studioNone: some View {
        StudioEmpty(title: shown.emptyTitle, message: shown.emptyMessage).padding(.vertical, 70).studioListRow()
    }

    private func studioRow(_ item: DownloadItem, named: Bool) -> some View {
        StudioTransferRow(item: item, showsName: named, rate: speed.rates[item.id]) { activate(item) } menu: { menu(for: item) }
            .padding(.horizontal, Spacing.page)
            .studioListRow()
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    withAnimation(.harbor()) { store.delete(item.id) }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            .contextMenu { menu(for: item) }
    }

    private func activate(_ item: DownloadItem) {
        Haptics.tap()
        switch item.state {
        case .completed:
            do {
                PlayerPresenter.shared.play(try store.playbackRequest(for: item))
            } catch {
                Haptics.warn()
                alert = error.localizedDescription
            }
        case .downloading: store.pause(item.id)
        case .paused, .failed: store.resume(item.id)
        }
    }
}

private enum DownloadFilter: CaseIterable {
    case active, failed, completed, all

    var name: String { switch self { case .active: "Active"; case .failed: "Needs attention"; case .completed: "Completed"; case .all: "All" } }
    func takes(_ state: DownloadItem.State) -> Bool {
        switch self {
        case .active: state == .downloading || state == .paused
        case .failed: state == .failed
        case .completed: state == .completed
        case .all: true
        }
    }
    var emptyTitle: String {
        switch self { case .active: "Nothing is downloading"; case .failed: "Nothing needs attention"; case .completed: "Nothing finished yet"; case .all: "No movies or episodes" }
    }
    var emptyMessage: String {
        switch self {
        case .active: "New downloads show up here while they run."
        case .failed: "Downloads that stop with a problem show up here."
        case .completed: "Downloads you can watch offline show up here."
        case .all: "Tap Download on a movie or an episode to keep it on this device."
        }
    }
}

/// Where downloads may go and when, close at hand.
private struct DownloadOptionsMenu: View {
    @Bindable private var store = DownloadStore.shared
    @Bindable private var offline = OfflineMode.shared

    var body: some View {
        Menu {
            Toggle("Download on Wi-Fi only", isOn: $store.wifiOnly)
            Toggle("Offline mode", isOn: $offline.isForced)
        } label: { StudioIcon(symbol: "ellipsis") }
            // Menus draw their own check marks.
            .toggleStyle(.automatic)
            .accessibilityLabel("Download options")
    }
}

/// How fast each running download goes, read once a second from what has arrived while a page shows it.
@MainActor
@Observable
final class TransferSpeed {
    static let shared = TransferSpeed()
    /// Bytes a second, by download.
    private(set) var rates: [String: Double] = [:]
    @ObservationIgnored private var last: [String: (bytes: Int64, at: Date)] = [:]

    private init() {}

    func watch() async {
        while !Task.isCancelled {
            sample()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func sample() {
        let now = Date(), running = DownloadStore.shared.items.filter { $0.state == .downloading }
        guard !running.isEmpty || !rates.isEmpty else { return }
        var next: [String: Double] = [:]
        for item in running {
            guard let before = last[item.id] else { last[item.id] = (item.bytesReceived, now); continue }
            let gap = now.timeIntervalSince(before.at)
            // Two pages can be watching at once.
            guard gap > 0.8 else { next[item.id] = rates[item.id]; continue }
            last[item.id] = (item.bytesReceived, now)
            guard gap < 5, item.bytesReceived >= before.bytes else { continue }
            let rate = Double(item.bytesReceived - before.bytes) / gap
            next[item.id] = rates[item.id].map { $0 * 0.7 + rate * 0.3 } ?? rate
        }
        let ids = Set(running.map(\.id))
        last = last.filter { ids.contains($0.key) }
        if next != rates { rates = next }
    }
}

extension View {
    /// A row that brings its own spacing to a plain list.
    func studioListRow() -> some View {
        listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

/// A grey symbol where a row has no artwork.
struct StudioRowSymbol: View {
    let symbol: String
    var width: CGFloat = 44

    var body: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .regular)).foregroundStyle(Color.inkMuted)
            .frame(width: width, height: 44)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// One download in Studio: cover, name, how far and how fast, a thin line, and round buttons.
struct StudioTransferRow<MenuContent: View>: View {
    let item: DownloadItem
    /// Off under a heading with the show's name.
    var showsName = true
    var rate: Double? = nil
    let activate: () -> Void
    @ViewBuilder let menu: () -> MenuContent
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isRunning: Bool { item.state == .downloading || item.state == .paused }
    private var tag: String? { item.media.season.flatMap { s in item.media.episode.map { String(format: "S%02dE%02d", s, $0) } } }

    var body: some View {
        HStack(spacing: 14) {
            Button { if !isRunning { activate() } } label: { about }
                .buttonStyle(StudioDimStyle())
                .disabled(isRunning)
                .accessibilityLabel([title, detail].joined(separator: ". "))
                .accessibilityHint(item.state == .completed ? "Plays the download" : item.state == .failed ? "Tries the download again" : "")
            HStack(spacing: 0) {
                StudioIconButton(symbol: symbol, label: verb, size: 36, action: activate)
                Menu(content: menu) {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.inkMuted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("More")
            }
            .padding(.trailing, -12)
        }
        .padding(.vertical, 9)
    }

    private var about: some View {
        HStack(spacing: 14) {
            cover
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.studio(Studio.bodySize, .medium)).foregroundStyle(Color.ink).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                Text(detail).font(.studio(Studio.metaSize)).foregroundStyle(item.state == .failed ? Color.danger : Color.inkMuted)
                    .monospacedDigit().lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                if isRunning {
                    StudioProgressLine(fraction: item.fraction).opacity(item.state == .paused ? 0.45 : 1).padding(.top, 6)
                        .animation(.studioBase, value: item.fraction)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private var cover: some View {
        RemoteImage(url: DownloadStore.shared.poster(for: item), maxPoints: 120) {
            ZStack {
                Color.elevated
                Image(systemName: item.media.isEpisode ? "tv" : "film").font(.system(size: 15, weight: .regular)).foregroundStyle(Color.inkSubtle)
            }
        }
        .frame(width: 44, height: 66)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var title: String {
        if showsName || !item.media.isEpisode { return item.media.name }
        return item.media.episodeTitle?.nilIfEmpty ?? tag ?? item.displayTitle
    }

    private var detail: String {
        let name = item.media.isEpisode && title != tag ? tag : nil
        let parts: [String?]
        switch item.state {
        case .completed: parts = [name, item.bytesTotal > 0 ? item.bytesTotal.byteString : nil, item.quality]
        case .downloading: parts = [name, amount, pace, left]
        case .paused: parts = [name, amount, "Paused"]
        case .failed: parts = [item.error ?? "The download failed. Tap to try again."]
        }
        return parts.compactMap { $0?.nilIfEmpty }.joined(separator: " · ").nilIfEmpty ?? "Downloaded"
    }

    private var amount: String {
        if item.bytesReceived <= 0 { return "Starting" }
        return item.bytesTotal > 0 ? "\(item.bytesReceived.byteString) of \(item.bytesTotal.byteString)" : item.bytesReceived.byteString
    }
    private var pace: String? { rate.flatMap { $0 > 1024 ? Int64($0).byteString + "/s" : nil } }
    private var left: String? {
        guard let rate, rate > 1024, item.bytesTotal > item.bytesReceived, item.bytesReceived > 0 else { return nil }
        let minutes = Int((Double(item.bytesTotal - item.bytesReceived) / rate / 60).rounded(.up))
        return minutes >= 600 ? nil : minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min left" : "\(minutes) min left"
    }

    private var symbol: String {
        switch item.state { case .completed: "play.fill"; case .downloading: "pause.fill"; case .paused: "arrow.down"; case .failed: "arrow.clockwise" }
    }
    private var verb: String {
        switch item.state { case .completed: "Play"; case .downloading: "Pause"; case .paused: "Resume"; case .failed: "Try again" }
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    /// Movies show their own name; episodes sit under a show header and show the episode instead.
    var showsName: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RemoteImage(url: DownloadStore.shared.poster(for: item), maxPoints: 120) {
                    ZStack {
                        Color.elevated
                        Image(systemName: item.media.isEpisode ? "tv" : "film")
                            .font(.system(size: 16, weight: .medium)).foregroundStyle(Color.inkSubtle)
                    }
                }
                .frame(width: 46, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(showsName ? item.media.name : item.displayTitle)
                        .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                    Text(detail)
                        .font(.system(size: 12.5)).foregroundStyle(item.state == .failed ? Color.danger : Color.inkMuted)
                        .lineLimit(2)
                    if item.state == .downloading || item.state == .paused {
                        ProgressBar(fraction: item.fraction, track: Color.elevated)
                            .opacity(item.state == .paused ? 0.5 : 1)
                            .padding(.top, 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(item.state == .failed ? Color.danger : item.state == .completed ? Color.accent : Color.inkMuted)
                    .frame(width: 32, height: 44)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.media.name). \(item.media.isEpisode ? item.displayTitle + ". " : "")\(detail)")
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
    }

    private var symbol: String {
        switch item.state {
        case .completed: "play.circle.fill"
        case .downloading: "pause.circle"
        case .paused: "arrow.down.circle"
        case .failed: "arrow.clockwise.circle"
        }
    }

    private var hint: String {
        switch item.state {
        case .completed: "Plays the download"
        case .downloading: "Pauses the download"
        case .paused: "Resumes the download"
        case .failed: "Tries the download again"
        }
    }

    private var detail: String {
        let size = item.bytesTotal > 0 ? item.bytesTotal.byteString : nil
        switch item.state {
        case .completed:
            return [item.quality, size].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? "Downloaded"
        case .downloading, .paused:
            let lead = item.state == .paused ? "Paused" : "\(Int(item.fraction * 100))%"
            let amount = size.map { "\(item.bytesReceived.byteString) of \($0)" } ?? item.bytesReceived.byteString
            return "\(lead) · \(amount)"
        case .failed:
            return item.error ?? "The download failed. Tap to try again."
        }
    }
}

/// Settings rows for downloads. Drop it into a `Form`.
struct DownloadsSettingsSection: View {
    @Bindable private var store = DownloadStore.shared
    @Bindable private var offline = OfflineMode.shared
    @State private var confirmDeleteAll = false

    var body: some View {
        Section {
            SettingToggle(title: "Offline mode",
                          detail: "Shows only what's saved on this device. It comes on by itself without a connection.",
                          isOn: $offline.isForced)
            NavigationLink {
                DownloadsView()
            } label: {
                LabeledContent {
                    Text(store.items.isEmpty ? "None" : "\(store.items.count)")
                } label: {
                    Label("Downloads", systemImage: "arrow.down.circle")
                }
            }
            SettingToggle(title: "Download on Wi-Fi only",
                          detail: "Downloads wait for Wi-Fi instead of using mobile data. Applies to downloads you start from now on.",
                          isOn: $store.wifiOnly)
            LabeledContent {
                Text(store.bytesUsed.byteString)
            } label: {
                SettingLabel(title: "Storage used", detail: "\(store.freeSpace.byteString) free on this device")
            }
            Button("Delete all movies and episodes", role: .destructive) { confirmDeleteAll = true }
                .disabled(store.items.isEmpty)
                .confirmationDialog("Delete all movies and episodes?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                    Button("Delete all", role: .destructive) {
                        Haptics.tap()
                        withAnimation(.harbor()) { store.deleteAll() }
                    }
                } message: {
                    Text("Every saved movie and episode is removed from this device and running downloads are cancelled. Manga chapters stay.")
                }
        } header: {
            SettingsHeader("Downloads")
        } footer: {
            Text("Tap Download on a movie, an episode or a manga. Only direct video files can be saved, such as debrid links. Downloads carry on while Harbor is in the background.")
        }
        .harborRows()
    }
}
