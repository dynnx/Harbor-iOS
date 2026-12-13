import SwiftUI

struct MangaDownloadsRoute: Hashable {}

/// A manga picked from AniList. Finds the same title in a source and shows its page; when no source has it,
/// shows what AniList knows and where the publisher offers it.
struct MangaEntryView: View {
    let entry: AniListEntry
    @State private var found: MangaSummary?
    @State private var searched = false
    @State private var editing: AniListEntry?

    var body: some View {
        if let found {
            MangaDetailView(manga: found)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 14) {
                        MangaCover(url: entry.cover, title: entry.title).frame(width: 118, height: 177)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.title).font(.display(22, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(4)
                            Text([entry.year.map(String.init), entry.total.map { "\($0) chapters" }, entry.averageScore.map { "\($0)%" }]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 14)).foregroundStyle(Color.inkMuted)
                            if let status = entry.status { Badge(text: status == .planning ? status.title(.manga) : entry.progressText) }
                        }
                        Spacer(minLength: 0)
                    }
                    if !searched {
                        HStack(spacing: 10) { ProgressView(); Text("Finding it in your sources…").font(.callout).foregroundStyle(Color.inkMuted) }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("None of your manga sources has this title.", systemImage: "books.vertical")
                                .font(.callout).foregroundStyle(Color.inkMuted)
                            if AppSettings.shared.hideAdult, !ParentalStore.shared.locksAdult {
                                Text("Some titles are hidden because adult content is off in Settings.")
                                    .font(.footnote).foregroundStyle(Color.inkSubtle)
                            }
                            NavigationLink { MangaView() } label: { Label("Search by another name", systemImage: "magnifyingglass") }
                                .font(.callout.weight(.semibold)).frame(minHeight: 44)
                        }
                    }
                    if !entry.officialLinks.isEmpty { OfficialMangaLinks(links: entry.officialLinks) }
                    if let text = entry.synopsis { Text(text).font(.system(size: 15)).foregroundStyle(Color.inkMuted) }
                }
                .padding(.horizontal, Spacing.page)
                .padding(.vertical, 12)
            }
            .harborBackground()
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if AniListStore.shared.isConnected {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { editing = entry } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("Edit on AniList")
                    }
                }
            }
            .sheet(item: $editing) { AniListEditor(entry: $0) }
            .task {
                guard !searched else { return }
                let hit = await MangaTracking.shared.readable(entry)
                guard !Task.isCancelled else { return }
                found = hit
                searched = true
            }
        }
    }
}

/// Publishers' own apps and sites for a title.
struct OfficialMangaLinks: View {
    let links: [AniListEntry.Link]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Read officially").font(.display(18, weight: .medium)).foregroundStyle(Color.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(links) { link in
                        if let url = URL(string: link.url) {
                            Link(destination: url) {
                                Label(link.site, systemImage: "arrow.up.right")
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                                    .padding(.horizontal, 14).frame(height: 40)
                                    .background(Color.elevated, in: Capsule())
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

/// Manga hits under the search tab's film and series results.
struct MangaSearchRail: View {
    let query: String
    /// The source to search; the one being browsed when nil.
    var source: MangaServer?
    /// Says so when the source is still searching, has nothing, or failed. Otherwise the row just stays away.
    var showsStatus = false
    @State private var status: String?
    @State private var items: [MangaSummary] = []

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: source?.name ?? "Manga")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Spacing.rail) {
                            ForEach(items) { m in
                                NavigationLink(value: m) { MangaCard(manga: m, width: 118) }.buttonStyle(.pressScale)
                            }
                        }
                        .padding(.horizontal, Spacing.page)
                    }
                    .scrollClipDisabled()
                }
            } else if showsStatus, let status {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: source?.name ?? "Manga")
                    Text(status).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page)
                }
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .task(id: query) {
            if items.isEmpty { status = "Searching…" }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let server = source ?? MangaStore.shared.activeServer, let client = MangaStore.shared.client(for: server.id) else { return }
            let asked = query
            let box = MangaRailHits()
            var failure: String?
            do {
                try await client.searchEverySource(asked) { chunk in
                    let all = await box.add(chunk)
                    await MainActor.run { if asked == query { items = Array(all.prefix(24)) } }
                }
            } catch { failure = error.localizedDescription }
            guard !Task.isCancelled, await box.items.isEmpty else { return }
            items = []
            status = failure ?? "Nothing by that name."
        }
    }
}

/// The same title in every other source, for when one is missing chapters or is down.
struct MangaOtherSourcesView: View {
    @State var title: String
    let besides: String
    private let store = MangaStore.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.section) {
                Text("Your place on AniList and MyAnimeList carries over. Chapters marked as read only on this phone don't.")
                    .font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page)
                ForEach(store.servers.filter { $0.id != besides }) { MangaSearchRail(query: title, source: $0, showsStatus: true) }
            }
            .padding(.vertical, 12)
        }
        .harborBackground()
        .navigationTitle("Other sources")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $title, placement: .navigationBarDrawer(displayMode: .always), prompt: "Title")
    }
}

private actor MangaRailHits {
    private(set) var items: [MangaSummary] = []
    func add(_ more: [MangaSummary]) -> [MangaSummary] { items += more; return items }
}

/// Everything saved for offline reading, by title.
struct MangaDownloadsView: View {
    private let downloads = MangaDownloads.shared
    @State private var reading: MangaReaderRequest?

    var body: some View {
        List {
            ForEach(downloads.titles, id: \.manga.id) { title in
                Section(title.manga.title) {
                    ForEach(title.chapters.sorted { ($0.chapter.chapter.flatMap(Double.init) ?? 0) < ($1.chapter.chapter.flatMap(Double.init) ?? 0) }) { s in
                        Button { reading = MangaReaderRequest(manga: s.manga, chapterId: s.id) } label: {
                            LabeledContent(s.chapter.label) { Text(s.bytes.byteString) }.foregroundStyle(Color.ink)
                        }
                        .swipeActions { Button("Delete", role: .destructive) { downloads.remove(s.id) } }
                    }
                }
            }
        }
        .harborList()
        .overlay {
            if downloads.titles.isEmpty {
                EmptyStateView(symbol: "arrow.down.circle", title: "No saved chapters",
                               message: "Use the download button on a manga's page to read it without a connection.")
            }
        }
        .navigationTitle("Downloaded chapters")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !downloads.saved.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { Text(downloads.totalBytes.byteString).font(.footnote).foregroundStyle(Color.inkSubtle) }
            }
        }
        .fullScreenCover(item: $reading) { MangaReaderView(request: $0) }
    }
}
