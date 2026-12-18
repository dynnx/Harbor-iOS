import SwiftUI

/// The bell's page in Studio: what is new or coming up, and what Harbor is busy with. Only things the app really knows.
/// Push it inside a stack that has `harborDestinations()`, so its titles open.
struct StudioNoticesView: View {
    private enum Pane: Hashable { case notices, tasks }
    @State private var pane = Pane.notices
    @State private var hidden = StudioNoticesHidden()
    @State private var alert: String?

    var body: some View {
        let news = news, coming = coming
        let busy = StudioTasks.busyCount
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                StudioPageHeader(title: "Notifications").padding(.top, 8)
                StudioTabs(options: [(.notices, news.isEmpty ? "Notices" : "Notices \(news.count)"), (.tasks, busy == 0 ? "Tasks" : "Tasks \(busy)")],
                           selection: $pane)
                    .padding(.top, 8).padding(.bottom, 10)
                switch pane {
                case .notices: notices(news, coming)
                case .tasks: StudioTasks { alert = $0 }
                }
                settings
            }
            .padding(.bottom, 40)
        }
        .harborBackground()
        .studioBarTitle("Notifications")
        .task {
            await NotificationsStore.shared.refreshPermission()
            await CalendarModel.shared.load()
        }
        .task { await TransferSpeed.shared.watch() }
        .alert("Downloads", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(alert ?? "") }
    }

    private var settings: some View {
        NavigationLink { NotificationsSettingsView() } label: {
            HStack(spacing: 8) {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
                Text("Notification settings").font(.studio(Studio.labelSize, .medium))
            }
            .foregroundStyle(Color.inkMuted)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(StudioDimStyle())
        .padding(.horizontal, Spacing.page).padding(.top, 20)
    }

    // MARK: Notices

    @ViewBuilder private func notices(_ news: [StudioNotice], _ coming: [StudioNotice]) -> some View {
        if NotificationsStore.shared.isEnabled, NotificationsStore.shared.permission == .denied { denied }
        if news.isEmpty, coming.isEmpty {
            StudioEmpty(symbol: "bell", title: "No notices", message: "New episodes, manga chapters, reminders and Harbor updates show up here.")
                .frame(minHeight: 340)
        }
        ForEach(Array(news.enumerated()), id: \.element.id) { i, notice in row(notice).studioRise(i) }
        if !coming.isEmpty {
            StudioSectionTitle("Coming up").padding(.top, news.isEmpty ? 10 : 24).padding(.bottom, 4)
            ForEach(Array(coming.enumerated()), id: \.element.id) { i, notice in row(notice).studioRise(news.count + i) }
        }
    }

    private var denied: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notifications are switched off for Harbor in the Settings app, so reminders can't be delivered.")
                .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            Button("Open notification settings") { NotificationsStore.shared.openSystemSettings() }.buttonStyle(.studio(.secondary, size: .small))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).studioGroup()
        .padding(.horizontal, Spacing.page).padding(.vertical, 6)
    }

    private func row(_ notice: StudioNotice) -> some View {
        HStack(spacing: 4) {
            Group {
                switch notice.goal {
                case .show(let meta): NavigationLink(value: meta) { label(notice) }
                case .manga(let manga): NavigationLink(value: manga) { label(notice) }
                case .update: Button { UpdateChecker.shared.showFound() } label: { label(notice) }
                case .none: label(notice).accessibilityElement(children: .combine)
                }
            }
            .buttonStyle(StudioDimStyle())
            if let dismiss = notice.dismiss {
                Button {
                    Haptics.tap()
                    withAnimation(.studioBase) { dismiss() }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.inkSubtle)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(StudioDimStyle())
                .padding(.trailing, -14)
                .accessibilityLabel("\(notice.dismissLabel), \(notice.title)")
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func label(_ notice: StudioNotice) -> some View {
        StudioRow(title: notice.title, detail: [notice.detail, Self.when(notice)].compactMap { $0?.nilIfEmpty }.joined(separator: " · ")) {
            if let cover = notice.cover {
                RemoteImage(url: cover, maxPoints: 100) { Color.elevated }
                    .frame(width: 44, height: 64).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                StudioRowSymbol(symbol: notice.symbol)
            }
        }
    }

    /// "2 hours ago", "in 3 hours", and the day and hour for what is further off.
    private static func when(_ notice: StudioNotice) -> String? {
        guard let date = notice.date else { return nil }
        if notice.isWholeDay {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: Calendar.current.startOfDay(for: date)).day ?? 0
            return days == 0 ? "today" : days == 1 ? "tomorrow" : days == -1 ? "yesterday" : date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        }
        if date.timeIntervalSinceNow > 20 * 3600 { return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) }
        return date.formatted(.relative(presentation: .named))
    }

    // MARK: What the app knows

    private var news: [StudioNotice] {
        var out: [StudioNotice] = []
        let isKid = ProfileStore.shared.kid != nil
        if !isKid, let found = UpdateChecker.shared.found {
            let version = found.version?.description ?? found.tag
            out.append(StudioNotice(id: "update:" + found.tag, symbol: "arrow.down.app", title: "Harbor \(version) is out", detail: "See what's new",
                                    date: found.published, goal: .update))
        }
        if !ParentalStore.shared.hidesAnime {
            out += MangaUpdates.shared.unread.map { u in
                let first = u.chapters.first?.label ?? "New chapter"
                return StudioNotice(id: "manga:\(u.id):\(u.foundAt.timeIntervalSince1970)", symbol: "book", cover: u.manga.cover.flatMap(URL.init(string:)), title: u.manga.title,
                                    detail: u.chapters.count == 1 ? "\(first) is out" : "\(u.chapters.count) new chapters", date: u.foundAt,
                                    goal: .manga(u.manga), dismiss: { MangaUpdates.shared.dismiss(u) })
            }
        }
        let week = Date().addingTimeInterval(-7 * 86_400)
        out += CalendarModel.shared.days.flatMap(\.episodes).filter { $0.hasAired && $0.date > week }.map { e in
            StudioNotice(id: "episode:" + e.id, symbol: "tv", cover: e.show.posterURL, title: e.show.name,
                         detail: e.label.isEmpty ? "A new episode is out" : "\(e.label) is out", date: e.date, isWholeDay: true, goal: .show(e.show))
        }
        return out.filter { !hidden.ids.contains($0.id) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .prefix(40)
            .map { notice in
                var n = notice
                if n.dismiss == nil { n.dismiss = { hidden.hide(notice.id) } }
                return n
            }
    }

    private var coming: [StudioNotice] {
        var out: [StudioNotice] = []
        let store = NotificationsStore.shared
        if store.isEnabled {
            let episodes = CalendarModel.shared.days.flatMap(\.episodes)
            // The alert itself can only be switched off for all shows, so these have no x.
            out += store.upcoming.filter { $0.fireDate > .now }.map { r in
                let show = episodes.first { $0.show.id == r.showId }?.show
                return StudioNotice(id: r.id, symbol: "bell", cover: show?.posterURL, title: r.title, detail: r.body, date: r.fireDate,
                                    goal: show.map { .show($0) } ?? .none)
            }
        }
        guard ProfileStore.shared.kid == nil else { return out.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) } }
        out += sports
        if !ParentalStore.shared.hidesLiveTV {
            out += LiveReminders.shared.upcoming.map { r in
                let start = Date(timeIntervalSince1970: Double(r.start))
                return StudioNotice(id: "live:" + r.id, symbol: "antenna.radiowaves.left.and.right", title: r.title,
                                    detail: start < .now ? "On now on \(r.channelName)" : r.channelName, date: start < .now ? nil : start,
                                    dismiss: { LiveReminders.shared.remove(r.id) }, dismissLabel: "Remove reminder")
            }
        }
        return out.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    /// Games picked one by one, as far as the sports page has loaded them.
    private var sports: [StudioNotice] {
        let reminders = SportsReminders.shared
        guard !reminders.picked.isEmpty else { return [] }
        var seen = Set<String>()
        let games = SportsBoardStore.shared.all.filter { $0.state == .pre && reminders.isSet($0) && seen.insert($0.uid).inserted }.map { g in
            StudioNotice(id: "game:" + g.uid, symbol: "sportscourt", title: g.title, detail: g.leagueDef?.name, date: g.start, isWholeDay: !g.timeSet,
                         dismiss: { Task { await reminders.toggle(g) } }, dismissLabel: "Remove reminder")
        }
        let matches = SportsEsportsStore.shared.upcoming(nil).filter { reminders.isSet($0) }.map { m in
            StudioNotice(id: "match:" + m.id, symbol: "gamecontroller", title: m.teams.map(\.name).joined(separator: " vs "), detail: m.eventName, date: m.start,
                         dismiss: { Task { await reminders.toggle(m) } }, dismissLabel: "Remove reminder")
        }
        return games + matches
    }
}

private struct StudioNotice: Identifiable {
    enum Goal { case none, update, show(MetaItem), manga(MangaSummary) }
    var id: String
    var symbol: String
    var cover: URL? = nil
    var title: String
    var detail: String? = nil
    var date: Date? = nil
    /// Only the day is known.
    var isWholeDay = false
    var goal = Goal.none
    var dismiss: (() -> Void)? = nil
    var dismissLabel = "Dismiss"
}

/// Notices this person has put away.
private struct StudioNoticesHidden {
    private static let key = "notices.dismissed"
    private(set) var ids: Set<String>
    private var order: [String]

    @MainActor init() {
        order = ProfileSpace.current.defaults.stringArray(forKey: Self.key) ?? []
        ids = Set(order)
    }

    @MainActor mutating func hide(_ id: String) {
        guard ids.insert(id).inserted else { return }
        order = (order + [id]).suffix(400)
        ProfileSpace.current.defaults.set(order, forKey: Self.key)
    }
}

// MARK: - Tasks

/// Downloads, imports and syncing, running first.
private struct StudioTasks: View {
    let complain: (String) -> Void
    private var store: DownloadStore { .shared }
    private var showsManga: Bool { !ParentalStore.shared.hidesAnime }

    /// What the tab counts: things still going.
    static var busyCount: Int {
        DownloadStore.shared.items.count { $0.state == .downloading } + (DownloadStore.shared.preparing.isEmpty ? 0 : 1)
            + (!ParentalStore.shared.hidesAnime && MangaDownloads.shared.waiting > 0 ? 1 : 0)
            + BookStore.shared.downloading.count + (LinkCenter.shared.isSyncing || CloudSync.shared.isSyncing ? 1 : 0)
    }

    var body: some View {
        let open = store.items.filter { $0.state != .completed }.sorted { $0.addedAt > $1.addedAt }
        let done = store.items.filter { $0.state == .completed }.sorted { ($0.completedAt ?? $0.addedAt) > ($1.completedAt ?? $1.addedAt) }.prefix(10)
        let manga = showsManga ? MangaDownloads.shared.waiting : 0
        let books = BookStore.shared.downloading.sorted()
        let chapters = showsManga ? savedChapters : []
        let syncs = syncs
        if open.isEmpty, done.isEmpty, manga == 0, books.isEmpty, chapters.isEmpty, syncs.isEmpty, store.preparing.isEmpty {
            StudioEmpty(symbol: "checkmark.circle", title: "Nothing going on", message: "Downloads and syncing show up here while they run.")
                .frame(minHeight: 340)
        }
        if !open.isEmpty || manga > 0 || !books.isEmpty || !store.preparing.isEmpty {
            if store.waitingForWiFi, !open.isEmpty {
                Text("Waiting for Wi-Fi").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page).padding(.vertical, 8)
            }
            if !store.preparing.isEmpty { preparing }
            ForEach(Array(open.enumerated()), id: \.element.id) { i, item in transfer(item).studioRise(i) }
            if manga > 0 { mangaRow(manga) }
            ForEach(books, id: \.self) { id in
                StudioRow(title: BookStore.shared.saved(id)?.book.title ?? "Book", detail: "Downloading") {
                    StudioRowSymbol(symbol: "book.closed")
                } trailing: { ProgressView().controlSize(.small) }
                    .padding(.horizontal, Spacing.page)
            }
        }
        if !done.isEmpty || !chapters.isEmpty {
            StudioSectionTitle(title: "Finished") { NavigationLink { DownloadsView() } label: { StudioSeeAll() }.buttonStyle(StudioDimStyle()) }
                .padding(.top, 24).padding(.bottom, 4)
            ForEach(Array(done)) { transfer($0) }
            ForEach(chapters) { chapter in
                NavigationLink(value: OfflineMangaRoute(mangaId: chapter.manga.id)) {
                    StudioRow(title: chapter.manga.title, detail: [chapter.count == 1 ? "1 chapter saved" : "\(chapter.count) chapters saved", chapter.bytes.byteString]
                        .joined(separator: " · ")) {
                        RemoteImage(url: MangaDownloads.shared.cover(of: chapter.manga).flatMap(URL.init(string:)), maxPoints: 100) { Color.elevated }
                            .frame(width: 44, height: 66).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                .buttonStyle(StudioDimStyle())
                .padding(.horizontal, Spacing.page)
            }
        }
        if !syncs.isEmpty {
            StudioSectionTitle("Syncing").padding(.top, 24).padding(.bottom, 4)
            ForEach(syncs) { sync in
                StudioRow(title: sync.title, detail: sync.detail) { StudioRowSymbol(symbol: sync.symbol) } trailing: {
                    if sync.isBusy { ProgressView().controlSize(.small) }
                }
                .padding(.horizontal, Spacing.page)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var preparing: some View {
        StudioRow(title: "Finding files", detail: store.preparing.count == 1 ? "1 episode" : "\(store.preparing.count) episodes") {
            StudioRowSymbol(symbol: "magnifyingglass")
        } trailing: {
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                StudioIconButton(symbol: "xmark", label: "Stop looking", size: 36) { store.stopPreparing() }
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func mangaRow(_ waiting: Int) -> some View {
        HStack(spacing: 14) {
            NavigationLink { MangaDownloadsView() } label: {
                HStack(spacing: 14) {
                    StudioRowSymbol(symbol: "book.pages")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Manga chapters").font(.studio(Studio.bodySize, .medium)).foregroundStyle(Color.ink)
                        Text(waiting == 1 ? "1 chapter to go" : "\(waiting) chapters to go").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
                        StudioProgressLine(fraction: MangaDownloads.shared.active.values.max() ?? 0).padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioDimStyle())
            StudioIconButton(symbol: "xmark", label: "Stop saving chapters", size: 36) { MangaDownloads.shared.cancelAll() }
        }
        .padding(.horizontal, Spacing.page).padding(.vertical, 10)
    }

    private func transfer(_ item: DownloadItem) -> some View {
        StudioTransferRow(item: item, rate: TransferSpeed.shared.rates[item.id]) { activate(item) } menu: {
            Button(role: .destructive) { withAnimation(.studioBase) { store.delete(item.id) } } label: {
                Label(item.state == .completed ? "Delete download" : "Cancel download", systemImage: "trash")
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func activate(_ item: DownloadItem) {
        switch item.state {
        case .completed:
            do { PlayerPresenter.shared.play(try store.playbackRequest(for: item)) } catch {
                Haptics.warn()
                complain(error.localizedDescription)
            }
        case .downloading: store.pause(item.id)
        case .paused, .failed: store.resume(item.id)
        }
    }

    private struct SavedManga: Identifiable { var manga: MangaSummary; var count: Int; var bytes: Int64; var id: String { manga.id } }
    /// The titles with the latest saved chapters.
    private var savedChapters: [SavedManga] {
        MangaDownloads.shared.titles
            .sorted { ($0.chapters.map(\.savedAt).max() ?? .distantPast) > ($1.chapters.map(\.savedAt).max() ?? .distantPast) }
            .prefix(4)
            .map { SavedManga(manga: $0.manga, count: $0.chapters.count, bytes: $0.chapters.reduce(0) { $0 + $1.bytes }) }
    }

    private struct Sync: Identifiable { var id: String; var symbol: String; var title: String; var detail: String; var isBusy = false }
    private var syncs: [Sync] {
        guard ProfileStore.shared.kid == nil else { return [] }
        var out: [Sync] = []
        let cloud = CloudSync.shared, link = LinkCenter.shared
        if cloud.isSignedIn, cloud.isSyncing || cloud.problem != nil || cloud.syncedAt != nil {
            out.append(Sync(id: "cloud", symbol: "icloud", title: "Harbor account",
                            detail: cloud.isSyncing ? "Syncing" : cloud.problem ?? cloud.syncedAt.map(Self.synced) ?? "", isBusy: cloud.isSyncing))
        }
        for screen in link.screens {
            guard let standing = link.standings[screen.id], standing.note != nil || standing.syncedAt != nil else { continue }
            out.append(Sync(id: screen.id, symbol: "tv", title: screen.name,
                            detail: link.isSyncing ? "Syncing" : standing.note ?? standing.syncedAt.map(Self.synced) ?? "", isBusy: link.isSyncing))
        }
        return out
    }
    private static func synced(_ date: Date) -> String { "In step " + date.formatted(.relative(presentation: .named)) }
}
