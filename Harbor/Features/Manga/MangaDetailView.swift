import SwiftUI

/// Title page: cover and synopsis, favourite, resume, and the chapter list.
struct MangaDetailView: View {
    let manga: MangaSummary

    @State private var detail: MangaSummary?
    @State private var chapters: [MangaChapter] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var newestFirst = true
    @State private var showFullSynopsis = false
    @State private var reading: MangaReaderRequest?
    @State private var editing: AniListEntry?
    @State private var lookingUp = false
    @State private var matching = false
    @State private var findingElsewhere = false
    @Environment(\.openURL) private var openURL
    private let store = MangaStore.shared
    private let tracking = MangaTracking.shared
    private let downloads = MangaDownloads.shared

    private var current: MangaSummary {
        // Offline, a saved title still has the details it was saved with.
        guard var d = detail ?? downloads.titles.first(where: { $0.manga.id == manga.id })?.manga else { return manga }
        // Keep what the listing already knew when the server's detail leaves it out.
        if d.cover == nil { d.cover = manga.cover }
        if d.title.isEmpty || d.title == "Untitled" { d.title = manga.title }
        if d.anilistId == nil { d.anilistId = manga.anilistId }
        return d
    }
    private var ordered: [MangaChapter] { newestFirst ? chapters.reversed() : chapters }
    private var entry: MangaProgressEntry? { store.progressEntry(manga.id) }

    /// The chapter the main button opens: the one in progress, the one after a finished chapter, else the first.
    private var resumeTarget: (chapter: MangaChapter, title: String, gap: String?)? {
        guard !chapters.isEmpty else { return nil }
        // AniList is ahead of this device: pick up after the last chapter read anywhere.
        if let done = tracking.listProgress(manga.id), Double(done) > (entry?.chapterNumber.flatMap(Double.init) ?? 0) {
            if let next = chapters.first(where: { ($0.chapter.flatMap(Double.init) ?? 0) > Double(done) }) {
                let gap = next.gap(after: Double(done))
                return (next, (gap == nil ? "Continue · " : "Skip to ") + next.label, gap)
            }
            if let last = chapters.last { return (last, "Read \(last.label) again", nil) }
        }
        if let entry, let i = chapters.firstIndex(where: { $0.id == entry.chapterId }) {
            if entry.completed == true {
                guard i + 1 < chapters.count else { return (chapters[i], "Read again", nil) }
                let gap = chapters[i + 1].gap(after: chapters[i].chapter.flatMap(Double.init))
                return (chapters[i + 1], (gap == nil ? "Continue · " : "Skip to ") + chapters[i + 1].label, gap)
            }
            return (chapters[i], "Continue · \(chapters[i].label)", nil)
        }
        if let firstUnread = chapters.first(where: { !store.isRead(manga.id, $0) }), firstUnread.id != chapters.first?.id {
            return (firstUnread, "Continue · \(firstUnread.label)", nil)
        }
        return (chapters[0], entry == nil && tracking.listProgress(manga.id) == nil ? "Start reading" : "Continue · \(chapters[0].label)", nil)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                actions
                synopsis
                if let links = tracking.entry(for: manga.id)?.officialLinks, !links.isEmpty {
                    OfficialMangaLinks(links: links).padding(.horizontal, Spacing.page)
                }
                if store.servers.count > 1 {
                    Button { findingElsewhere = true } label: {
                        Label("Look in other sources", systemImage: "arrow.left.arrow.right")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.accent)
                            .frame(minHeight: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, Spacing.page)
                }
                chapterList
            }
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(current.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.tap()
                    store.toggleFavorite(current)
                } label: {
                    Image(systemName: store.isFavorite(manga.id) ? "heart.fill" : "heart")
                }
                .accessibilityLabel(store.isFavorite(manga.id) ? "Remove from favourites" : "Add to favourites")
            }
        }
        .refreshable { await load(refresh: true) }
        .task { await load(refresh: false) }
        .fullScreenCover(item: $reading) { MangaReaderView(request: $0) }
        .navigationDestination(isPresented: $findingElsewhere) {
            MangaOtherSourcesView(title: current.title, besides: manga.serverId)
        }
        .sheet(item: $editing) { e in AniListEditor(entry: e) { matching = true } }
        .sheet(isPresented: $matching) { AniListMatchSheet(manga: current) }
        .sheet(isPresented: $lookingUp) {
            AniListLookupSheet {
                guard let id = await tracking.link(current)?.anilistId else { return nil }
                return try? await AniListStore.shared.media(id, .manga)
            }
        }
    }

    /// Opens a chapter in the reader, or on its publisher's site when it is only there.
    private func open(_ chapter: MangaChapter) {
        if let url = chapter.externalURL.flatMap(URL.init(string:)) { openURL(url); return }
        reading = MangaReaderRequest(manga: current, chapterId: chapter.id)
    }

    /// Extensions know little about a title beyond its name, so theirs is filled in from AniList.
    private static func detail(of manga: MangaSummary, from client: any MangaSourceClient) async throws -> MangaSummary? {
        if let e = client as? SeanimeMangaClient { return try await e.detail(for: manga) }
        return try await client.detail(manga.id)
    }

    private func load(refresh: Bool) async {
        if let hit = store.cachedChapters(manga.id), !refresh {
            chapters = hit
            isLoading = false
        }
        error = nil
        guard let client = store.client(owning: manga) else {
            isLoading = false
            error = "The source this title came from is no longer added."
            return
        }
        async let info = try? Self.detail(of: manga, from: client)
        do {
            let list = try await store.chapters(for: manga, refresh: refresh)
            chapters = list
        } catch {
            if chapters.isEmpty { self.error = error.localizedDescription }
        }
        if let d = await info ?? nil { detail = d }
        isLoading = false
        if AniListStore.shared.isConnected || MALStore.shared.isConnected { await tracking.link(current) }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            MangaCover(url: current.cover, title: current.title)
                .frame(width: 118, height: 177)
            VStack(alignment: .leading, spacing: 6) {
                Text(current.title)
                    .font(.display(22, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                if let author = current.author {
                    Text(author).font(.system(size: 14)).foregroundStyle(Color.inkMuted).lineLimit(2)
                }
                HStack(spacing: 6) {
                    if let status = current.status, !status.isEmpty, status != "unknown" {
                        Badge(text: status.replacingOccurrences(of: "_", with: " ").localizedCapitalized)
                    }
                    if !chapters.isEmpty {
                        Badge(text: "\(chapters.count) \(chapters.count == 1 ? "chapter" : "chapters")")
                    }
                }
                if let genres = current.genres, !genres.isEmpty {
                    Text(genres.prefix(4).joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Color.inkMuted).lineLimit(2)
                }
                if let server = store.server(manga.serverId) {
                    Text([server.name, current.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.page)
    }

    @ViewBuilder
    private var actions: some View {
        readButton
        HStack(spacing: 10) {
            if AniListStore.shared.isConnected {
                let mine = tracking.entry(for: manga.id)
                ActionTile(symbol: mine?.status?.symbol ?? "plus.circle", title: mine.map { "AniList · " + $0.progressText } ?? "Add to AniList", active: mine?.status != nil) {
                    if let mine { editing = mine }
                    else if tracking.links[manga.id]?.anilistId == nil, tracking.links[manga.id]?.chosen == true { matching = true }
                    else { lookingUp = true }
                }
                .contextMenu { Button { matching = true } label: { Label("Match to another title", systemImage: "arrow.left.arrow.right") } }
            }
            downloadTile
        }
        .padding(.horizontal, Spacing.page)
    }

    /// Chapters to save next: from where reading stands, skipping what is read, saved or hosted elsewhere.
    private func unsaved(_ limit: Int) -> [MangaChapter] {
        Array(chapters.filter { !store.isRead(manga.id, $0) && !downloads.isSaved($0.id) && !downloads.isBusy($0.id) && $0.externalURL == nil }.prefix(limit))
    }

    private var downloadTile: some View {
        let busy = chapters.filter { downloads.isBusy($0.id) }.count
        let saved = chapters.filter { downloads.isSaved($0.id) }.count
        return Menu {
            let next = unsaved(Int.max)
            if next.isEmpty { Text("Nothing left to download") }
            ForEach([1, 5, 10].filter { $0 == 1 || next.count >= $0 }, id: \.self) { n in
                if !next.isEmpty {
                    Button(n == 1 ? "Next chapter" : "Next \(n) chapters") { downloads.download(Array(next.prefix(n)), of: current) }
                }
            }
            if next.count > 1 { Button("All \(next.count) unread") { downloads.download(next, of: current) } }
            if busy > 0 { Button("Stop downloading", role: .destructive) { chapters.forEach { downloads.cancel($0.id) } } }
            if saved > 0 { Button("Delete saved chapters", role: .destructive) { downloads.removeAll(of: manga.id) } }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: saved > 0 ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(saved > 0 || busy > 0 ? Color.accent : Color.ink)
                    .symbolEffect(.pulse, isActive: busy > 0)
                Text(busy > 0 ? "\(busy) left" : saved > 0 ? "\(saved) saved" : "Download")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.inkMuted).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
        }
        .disabled(chapters.isEmpty)
        .accessibilityLabel("Download chapters")
    }

    @ViewBuilder
    private var readButton: some View {
        if let target = resumeTarget {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    Haptics.tap()
                    open(target.chapter)
                } label: {
                    Label(target.title, systemImage: target.chapter.externalURL == nil ? "book.fill" : "arrow.up.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryPillStyle())
                if target.gap != nil || target.chapter.externalURL != nil {
                    Text([target.gap, target.chapter.externalSite.map { "Opens on \($0)." }].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 13)).foregroundStyle(Color.inkMuted)
                }
                if let entry, entry.chapterId == target.chapter.id, entry.completed != true, entry.totalPages > 0 {
                    HStack(spacing: 8) {
                        ProgressBar(fraction: entry.fraction, track: Color.edge)
                        Text("Page \(entry.page) of \(entry.totalPages)")
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.inkSubtle)
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    @ViewBuilder
    private var synopsis: some View {
        if let text = current.description {
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Color.inkMuted)
                .lineLimit(showFullSynopsis ? nil : 4)
                .padding(.horizontal, Spacing.page)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.harbor()) { showFullSynopsis.toggle() } }
                .accessibilityHint(showFullSynopsis ? "Collapses the synopsis" : "Shows the full synopsis")
        }
    }

    @ViewBuilder
    private var chapterList: some View {
        if chapters.isEmpty {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
            } else {
                let here = MangaFormat.languageName(store.language(for: manga.id))
                EmptyStateView(symbol: "list.bullet", title: error == nil ? "No chapters" : "Couldn't load chapters",
                               message: error ?? (languages.isEmpty ? "The source lists no chapters for this title."
                                                  : "Nothing here in \(here). Other languages are in the menu below."),
                               actionTitle: "Try again") { Task { isLoading = true; await load(refresh: true) } }
                    .padding(.top, 10)
                if !languages.isEmpty { languageMenu.frame(maxWidth: .infinity) }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Chapters").font(.display(21, weight: .medium)).foregroundStyle(Color.ink)
                    Spacer()
                    if languages.count > 1 { languageMenu }
                    Button {
                        Haptics.select()
                        withAnimation(.harbor()) { newestFirst.toggle() }
                    } label: {
                        Label(newestFirst ? "Newest" : "Oldest", systemImage: "arrow.up.arrow.down")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.inkMuted)
                            .frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, Spacing.page)
                ForEach(ordered) { chapter in
                    MangaChapterRow(manga: current, chapter: chapter, inProgress: entry?.chapterId == chapter.id ? entry : nil) {
                        open(chapter)
                    }
                }
            }
        }
    }

    private var languages: [String] { current.languages ?? [] }

    private var languageMenu: some View {
        Menu {
            Picker("Language", selection: Binding(get: { store.language(for: manga.id) }, set: { code in
                store.setLanguage(code, for: manga.id)
                chapters = []
                isLoading = true
                Task { await load(refresh: false) }
            })) {
                ForEach(languages.sorted { MangaFormat.languageName($0) < MangaFormat.languageName($1) }, id: \.self) {
                    Text(MangaFormat.languageName($0)).tag($0)
                }
            }
        } label: {
            Label(store.language(for: manga.id).uppercased(), systemImage: "globe")
                .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.inkMuted).frame(minHeight: 44)
        }
        .accessibilityLabel("Chapter language")
    }
}

struct MangaChapterRow: View {
    let manga: MangaSummary
    let chapter: MangaChapter
    var inProgress: MangaProgressEntry?
    var open: () -> Void
    private let store = MangaStore.shared
    private let downloads = MangaDownloads.shared

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; return f
    }()

    var body: some View {
        let read = store.isRead(manga.id, chapter)
        Button {
            Haptics.tap()
            open()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(chapter.label)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(read ? Color.inkSubtle : Color.ink)
                        .lineLimit(1)
                    if let sub = chapter.subtitle {
                        Text(sub).font(.system(size: 13)).foregroundStyle(Color.inkMuted).lineLimit(1)
                    }
                    if let meta = metaLine {
                        Text(meta).font(.system(size: 12)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let share = downloads.active[chapter.id] {
                    ProgressView(value: share).progressViewStyle(.circular).controlSize(.small).accessibilityLabel("Downloading")
                } else if downloads.failed.contains(chapter.id) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 15)).foregroundStyle(Color.danger).accessibilityLabel("Download failed")
                } else if downloads.isSaved(chapter.id) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 15)).foregroundStyle(Color.accent).accessibilityLabel("Saved on this device")
                }
                if chapter.externalURL != nil {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 15)).foregroundStyle(Color.inkSubtle)
                        .accessibilityLabel("Opens \(chapter.externalSite ?? "the publisher's site")")
                } else if let p = inProgress, p.completed != true {
                    Text("p. \(p.page)/\(max(p.totalPages, p.page))")
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Color.accent)
                } else if read {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Color.inkSubtle)
                        .accessibilityLabel("Read")
                }
            }
            .padding(.horizontal, Spacing.page)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if downloads.isSaved(chapter.id) {
                Button(role: .destructive) { downloads.remove(chapter.id) } label: { Label("Delete download", systemImage: "trash") }
            } else if downloads.isBusy(chapter.id) {
                Button { downloads.cancel(chapter.id) } label: { Label("Stop download", systemImage: "stop.circle") }
            } else if chapter.externalURL == nil {
                Button { downloads.download([chapter], of: manga) } label: { Label("Download", systemImage: "arrow.down.circle") }
            }
            if read {
                // The server keeps its own read flag; only this device's mark can be cleared.
                if !chapter.serverRead {
                    Button { store.markRead(manga: manga, chapter: chapter, read: false) } label: {
                        Label("Mark as unread", systemImage: "circle")
                    }
                }
            } else {
                Button { store.markRead(manga: manga, chapter: chapter, read: true) } label: {
                    Label("Mark as read", systemImage: "checkmark.circle")
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.edgeSoft).frame(height: 1).padding(.leading, Spacing.page)
        }
    }

    private var metaLine: String? {
        var parts: [String] = []
        if let g = chapter.group { parts.append(g) }
        if let site = chapter.externalSite { parts.append("on " + site) }
        if let d = chapter.publishAt { parts.append(Self.dateFormat.string(from: d)) }
        if chapter.pages > 0 { parts.append("\(chapter.pages) \(chapter.pages == 1 ? "page" : "pages")") }
        if chapter.language != "en", !chapter.language.isEmpty, chapter.language.lowercased() != "localsourcelang" {
            parts.append(MangaFormat.languageName(chapter.language))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
