import SwiftUI

struct OfflineShowRoute: Hashable { var metaId: String }
struct OfflineMangaRoute: Hashable { var mangaId: String }

/// What stands in for the online screens without a connection: everything saved on the device, ready to play or read.
struct OfflineView: View {
    enum Part { case everything, manga }
    var part = Part.everything

    private let store = DownloadStore.shared
    private let manga = MangaDownloads.shared
    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: Spacing.rail, alignment: .top)]

    var body: some View {
        let ready = part == .manga ? [] : store.items.filter { store.fileURL(for: $0) != nil }.sorted { $0.addedAt > $1.addedAt }
        let movies = ready.filter { !$0.media.isEpisode }
        let shows = Dictionary(grouping: ready.filter(\.media.isEpisode), by: \.media.metaId).values
            .sorted { ($0.first?.addedAt ?? .distantPast) > ($1.first?.addedAt ?? .distantPast) }
        let titles = ParentalStore.shared.hidesAnime ? [] : manga.titles
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.section) {
                if Studio.on, part == .everything { OfflineHeader(count: movies.count + shows.count + titles.count) } else { OfflineBanner() }
                if ready.isEmpty, titles.isEmpty {
                    EmptyStateView(symbol: "arrow.down.circle", title: "Nothing saved yet", message: part == .manga
                                   ? "When you're back online, use the download button on a manga's page to read it anywhere."
                                   : "When you're back online, tap Download on a movie, an episode or a manga to have it here.")
                        .frame(minHeight: 380)
                }
                if !movies.isEmpty {
                    section("Movies") { ForEach(movies) { movie($0) } }
                }
                if !shows.isEmpty {
                    section("Shows") { ForEach(shows, id: \.first?.media.metaId) { show($0) } }
                }
                if !titles.isEmpty {
                    section(part == .manga ? "Saved manga" : "Manga") { ForEach(titles, id: \.manga.id) { title($0.manga, $0.chapters.count) } }
                }
                let waiting = store.items.filter { $0.state == .downloading }.count + manga.waiting
                if waiting > 0 {
                    Label("\(waiting) \(waiting == 1 ? "download goes" : "downloads go") on once you're back online.", systemImage: "arrow.down.circle.dotted")
                        .font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page)
                }
            }
            .padding(.top, 8).padding(.bottom, 40)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 12) {
            SectionHeader(title: title)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 18, content: content).padding(.horizontal, Spacing.page)
        }
    }

    private func movie(_ item: DownloadItem) -> some View {
        let fraction = LibraryStore.shared.fraction(metaId: item.media.metaId, videoId: item.media.videoId)
        return Button { OfflinePlay.start(item) } label: {
            OfflineCard(poster: store.poster(for: item), title: item.media.name,
                        caption: [item.year, item.bytesTotal.byteString].compactMap { $0 }.joined(separator: " · "), fraction: fraction, symbol: "film")
        }
        .buttonStyle(.pressScale)
        .contextMenu {
            Button { OfflinePlay.start(item) } label: { Label("Play", systemImage: "play.fill") }
            Button(role: .destructive) { withAnimation(.harbor()) { store.delete(item.id) } } label: { Label("Delete download", systemImage: "trash") }
        }
        .accessibilityHint("Plays the download")
    }

    @ViewBuilder private func show(_ items: [DownloadItem]) -> some View {
        if let first = items.first {
            NavigationLink(value: OfflineShowRoute(metaId: first.media.metaId)) {
                OfflineCard(poster: store.poster(for: first), title: first.media.name,
                            caption: items.count == 1 ? "1 episode" : "\(items.count) episodes", fraction: 0, symbol: "tv")
            }
            .buttonStyle(.pressScale)
        }
    }

    private func title(_ m: MangaSummary, _ count: Int) -> some View {
        var local = m
        local.cover = manga.cover(of: m)
        return NavigationLink(value: OfflineMangaRoute(mangaId: m.id)) {
            MangaCard(manga: local, caption: count == 1 ? "1 chapter" : "\(count) chapters")
        }
        .buttonStyle(.pressScale)
    }
}

/// The same news as the banner, as the page's title in Studio.
private struct OfflineHeader: View {
    let count: Int
    private let offline = OfflineMode.shared

    var body: some View {
        StudioPageHeader(title: offline.hasConnection ? "Offline mode" : "You're offline", count: count, caption: "Showing what's saved on this device.") {
            if offline.isForced, offline.hasConnection {
                Button("Go online") {
                    Haptics.tap()
                    withAnimation(.studioPage) { offline.isForced = false }
                }
                .buttonStyle(.studio(.primary, size: .small))
            }
        }
    }
}

/// Says why the app looks different, and offers the way back when that is the user's own doing.
struct OfflineBanner: View {
    private let offline = OfflineMode.shared

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        HStack(spacing: 12) {
            Image(systemName: offline.hasConnection ? "airplane" : "wifi.slash")
                .font(.system(size: 16)).foregroundStyle(Color.inkMuted).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(offline.hasConnection ? "Offline mode is on" : "You're offline").font(.studio(Studio.bodySize, .medium)).foregroundStyle(Color.ink)
                Text("Showing what's saved on this device.").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
            }
            Spacer(minLength: 4)
            if offline.isForced, offline.hasConnection {
                Button("Go online") {
                    Haptics.tap()
                    withAnimation(.studioPage) { offline.isForced = false }
                }
                .buttonStyle(.studio(.secondary, size: .small))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .studioGroup(radius: 12)
        .padding(.horizontal, Spacing.page)
    }

    private var classic: some View {
        HStack(spacing: 12) {
            Image(systemName: offline.hasConnection ? "airplane" : "wifi.slash")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.accent)
                .frame(width: 40, height: 40).background(Color.accentSoft, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(offline.hasConnection ? "Offline mode is on" : "You're offline").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink)
                Text("Showing what's saved on this device.").font(.system(size: 13.5)).foregroundStyle(Color.inkMuted)
            }
            Spacer(minLength: 4)
            if offline.isForced, offline.hasConnection {
                Button("Go online") {
                    Haptics.tap()
                    withAnimation(.harbor()) { offline.isForced = false }
                }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.accent).frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .harborCard()
        .padding(.horizontal, Spacing.page)
    }
}

private struct OfflineCard: View {
    let poster: URL?
    let title: String
    let caption: String
    let fraction: Double
    let symbol: String

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        VStack(alignment: .leading, spacing: 9) {
            Color.surface
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    RemoteImage(url: poster, maxPoints: 240) {
                        Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(Color.inkSubtle)
                    }
                }
                .overlay(alignment: .bottom) {
                    if fraction > 0.01, fraction < 1 { StudioProgressLine(fraction: fraction).padding(.horizontal, 6).padding(.bottom, 5) }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.art, style: .continuous))
            StudioCardText(title: title, detail: caption)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(caption)")
        .accessibilityAddTraits(.isButton)
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.elevated
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    RemoteImage(url: poster, maxPoints: 240) {
                        Image(systemName: symbol).font(.system(size: 26, weight: .medium)).foregroundStyle(Color.inkSubtle)
                    }
                }
                .overlay(alignment: .bottom) { if fraction > 0.01, fraction < 1 { ProgressBar(fraction: fraction).padding(8) } }
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(caption).font(.system(size: 12)).foregroundStyle(Color.inkSubtle).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(caption)")
        .accessibilityAddTraits(.isButton)
    }
}

@MainActor
enum OfflinePlay {
    static func start(_ item: DownloadItem) {
        Haptics.tap()
        if let request = try? DownloadStore.shared.playbackRequest(for: item) { PlayerPresenter.shared.play(request) } else { Haptics.warn() }
    }
}

/// The saved episodes of one show.
struct OfflineShowView: View {
    let metaId: String
    private let store = DownloadStore.shared
    @Environment(\.dismiss) private var dismiss

    /// With its picture when the show's page was open before.
    private func video(of item: DownloadItem) -> Video {
        AddonStore.shared.cachedMeta(type: item.media.type, id: metaId)?.videos?.first { $0.id == item.media.videoId }
            ?? Video(id: item.media.videoId, season: item.media.season, episode: item.media.episode)
    }

    var body: some View {
        let items = store.items.filter { $0.media.metaId == metaId && $0.media.isEpisode && store.fileURL(for: $0) != nil }
            .sorted { ($0.media.season ?? 0, $0.media.episode ?? 0) < ($1.media.season ?? 0, $1.media.episode ?? 0) }
        let library = LibraryStore.shared
        List {
            ForEach(items) { item in
                let fraction = library.fraction(metaId: metaId, videoId: item.media.videoId)
                Button { OfflinePlay.start(item) } label: {
                    HStack(spacing: 12) {
                        EpisodePicture(metaId: metaId, video: video(of: item), art: [store.poster(for: item)].compactMap { $0 })
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.displayTitle).font(Studio.on ? .studio(Studio.bodySize, .medium) : .system(size: 15.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                            Text([item.quality, item.bytesTotal.byteString].compactMap { $0 }.joined(separator: " · "))
                                .font(Studio.on ? .studio(Studio.metaSize) : .system(size: 12.5)).foregroundStyle(Color.inkMuted)
                            if fraction > 0.01, fraction < 1 {
                                if Studio.on { StudioProgressLine(fraction: fraction) } else { ProgressBar(fraction: fraction, track: Color.elevated) }
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: Studio.on ? (fraction >= 1 ? "checkmark" : "play.fill") : fraction >= 1 ? "checkmark.circle.fill" : "play.circle.fill")
                            .font(.system(size: Studio.on ? 14 : 22)).foregroundStyle(fraction >= 1 ? Color.inkSubtle : Studio.on ? Color.ink : Color.accent)
                            .accessibilityLabel(fraction >= 1 ? "Watched" : "Play")
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions { Button("Delete", role: .destructive) { store.delete(item.id) } }
            }
            .harborRows()
        }
        .harborList()
        .harborBackground()
        .navigationTitle(items.first?.media.name ?? "Episodes")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: items.isEmpty) { _, empty in if empty { dismiss() } }
    }
}

/// The saved chapters of one manga.
struct OfflineMangaView: View {
    let mangaId: String
    private let downloads = MangaDownloads.shared
    private let store = MangaStore.shared
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let chapters = downloads.chapters(of: mangaId)
        let manga = downloads.titles.first { $0.manga.id == mangaId }?.manga
        List {
            if let manga {
                let next = resume(chapters)
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        MangaCover(url: downloads.cover(of: manga), title: manga.title).frame(width: 84, height: 126)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(manga.title).font(Studio.on ? .studio(21, .semibold) : .display(20, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(3)
                            if let next {
                                Button { read(manga, next) } label: { Text(store.progressEntry(mangaId) == nil ? "Start reading" : "Continue · \(next.label)").lineLimit(1).minimumScaleFactor(0.8) }
                                    .buttonStyle(PrimaryPillStyle())
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section("\(chapters.count) saved \(chapters.count == 1 ? "chapter" : "chapters")") {
                    ForEach(chapters) { c in
                        let isRead = store.isRead(mangaId, c)
                        Button { read(manga, c) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.label).foregroundStyle(isRead ? Color.inkMuted : Color.ink)
                                    if let s = c.subtitle { Text(s).font(.footnote).foregroundStyle(Color.inkSubtle).lineLimit(1) }
                                }
                                Spacer()
                                if isRead { Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSubtle).accessibilityLabel("Read") }
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions { Button("Delete", role: .destructive) { downloads.remove(c.id) } }
                    }
                }
                .harborRows()
            }
        }
        .harborList()
        .harborBackground()
        .navigationTitle(manga?.title ?? "Manga")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: chapters.isEmpty) { _, empty in if empty { dismiss() } }
    }

    private func read(_ manga: MangaSummary, _ chapter: MangaChapter) {
        Haptics.tap()
        router.reading = MangaReaderRequest(manga: manga, chapterId: chapter.id)
    }

    /// The chapter in progress if it is here, else the first unread one.
    private func resume(_ chapters: [MangaChapter]) -> MangaChapter? {
        if let e = store.progressEntry(mangaId), e.completed != true, let c = chapters.first(where: { $0.id == e.chapterId }) { return c }
        return chapters.first { !store.isRead(mangaId, $0) } ?? chapters.first
    }
}

/// Stands in for a tab that is nothing without a connection.
struct NeedsConnectionView: View {
    var title: String
    @Environment(AppRouter.self) private var router

    var body: some View {
        VStack(spacing: 0) {
            OfflineBanner().padding(.top, 8)
            EmptyStateView(symbol: "wifi.slash", title: title, message: "Your saved movies, shows and manga are on Home.", actionTitle: "See what's saved") {
                router.homePath = NavigationPath()
                router.tab = .home
            }
        }
    }
}

/// Says it when the connection goes and when it is back, over whatever is on screen.
private struct OfflineNotice: ViewModifier {
    private let offline = OfflineMode.shared
    @State private var text: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let text {
                    Label(text, systemImage: offline.isOn ? "wifi.slash" : "wifi")
                        .font(Studio.on ? .studio(Studio.labelSize, .medium) : .system(size: 14.5, weight: .semibold)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 16).frame(minHeight: 42)
                        .background(Color.raised, in: Capsule())
                        .overlay(Capsule().strokeBorder(Studio.on ? .clear : Color.edge, lineWidth: 1))
                        .shadow(color: .black.opacity(Studio.on ? 0 : 0.35), radius: 12, y: 5)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .accessibilityAddTraits(.isStaticText)
                }
            }
            .animation(.harbor(0.3), value: text)
            .onChange(of: offline.isOn) { _, isOn in
                text = isOn ? "Now offline" : "Back online"
                UIAccessibility.post(notification: .announcement, argument: text)
            }
            .task(id: text) {
                guard text != nil else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { text = nil }
            }
    }
}

extension View {
    func offlineNotice() -> some View { modifier(OfflineNotice()) }
}
