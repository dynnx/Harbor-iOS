import SwiftUI

struct MangaBookmarksRoute: Hashable {}
struct MangaCollectionsRoute: Hashable {}

/// Pages marked in the reader.
struct MangaBookmarksView: View {
    @State private var reading: MangaReaderRequest?
    private let store = MangaStore.shared

    var body: some View {
        List {
            ForEach(store.bookmarks) { mark in
                Button { reading = MangaReaderRequest(manga: mark.manga, chapterId: mark.chapterId, page: mark.page) } label: {
                    HStack(spacing: 12) {
                        MangaCover(url: mark.manga.cover, title: "", radius: Radius.sm).frame(width: 44, height: 66)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mark.manga.title).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink).lineLimit(2)
                            Text("\(mark.chapterLabel) · page \(mark.page + 1)").font(.system(size: 13)).foregroundStyle(Color.inkMuted)
                            Text(mark.addedAt.formatted(.relative(presentation: .named))).font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .harborRows()
                .swipeActions { Button("Remove", role: .destructive) { store.removeBookmark(mark) } }
                .contextMenu { NavigationLink(value: mark.manga) { Label("Open title", systemImage: "book") } }
            }
        }
        .harborList()
        .overlay {
            if store.bookmarks.isEmpty {
                EmptyStateView(symbol: "bookmark", title: "No bookmarks yet", message: "Tap the bookmark at the top of the reader to keep a page.")
            }
        }
        .navigationTitle("Bookmarks").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $reading) { MangaReaderView(request: $0) }
    }
}

/// Hand-picked lists and the big manga worlds.
struct MangaCollectionsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.section) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Lists")
                    if Studio.on { studioLists } else { LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                        ForEach(MangaCollectionList.all) { list in
                            NavigationLink(value: list) {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(list.name).font(.callout.weight(.semibold)).foregroundStyle(Color.ink)
                                        Text(list.subtitle).font(.footnote).foregroundStyle(Color.inkMuted)
                                    }
                                    .multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    Text("\(list.titles.count)").font(.footnote).monospacedDigit().foregroundStyle(Color.inkSubtle)
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                                }
                                .padding(14).harborCard().contentShape(Rectangle())
                            }
                            .buttonStyle(.pressScale)
                        }
                    }
                    .padding(.horizontal, Spacing.page) }
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Worlds")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158, maximum: 300), spacing: 12)], spacing: 12) {
                        ForEach(MangaUniverse.all) { world in
                            NavigationLink(value: world) { tile(world) }.buttonStyle(.pressScale)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
            }
            .padding(.vertical, 12)
        }
        .harborBackground()
        .navigationTitle("Manga collections").navigationBarTitleDisplayMode(.inline)
    }

    private var studioLists: some View {
        VStack(spacing: 0) {
            ForEach(MangaCollectionList.all) { list in
                NavigationLink(value: list) {
                    StudioRow(title: list.name, detail: list.subtitle) { EmptyView() } trailing: {
                        Text("\(list.titles.count)").font(.studio(Studio.metaSize)).monospacedDigit().foregroundStyle(Color.inkSubtle)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle).accessibilityHidden(true)
                    }
                }
                .buttonStyle(StudioDimStyle())
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .studioGroup()
        .padding(.horizontal, Spacing.page)
    }

    private func tile(_ world: MangaUniverse) -> some View {
        Color.elevated.aspectRatio(16 / 9, contentMode: .fit)
            .overlay { RemoteImage(url: world.backdrop.flatMap(URL.init(string:)), maxPoints: 300) { Color.clear } }
            .overlay { Color.black.opacity(0.42) }
            .overlay {
                RemoteImage(url: world.logo.flatMap(URL.init(string:)), contentMode: .fit, maxPoints: 220) {
                    Text(world.name).font(.display(18, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                }
                .padding(18)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .accessibilityElement(children: .ignore).accessibilityLabel(world.name)
    }
}

struct MangaUniverseView: View {
    let universe: MangaUniverse
    var body: some View { MangaEntriesPage(title: universe.name) { try await AniListStore.shared.search(universe.query, .manga) } }
}

struct MangaCollectionListView: View {
    let list: MangaCollectionList
    var body: some View { MangaEntriesPage(title: list.name) { try await AniListStore.shared.mangaNamed(list.titles) } }
}

private struct MangaEntriesPage: View {
    let title: String
    let load: () async throws -> [AniListEntry]
    @State private var entries: [AniListEntry]?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            if let entries, !entries.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: Spacing.rail, alignment: .top)], alignment: .leading, spacing: 18) {
                    ForEach(entries) { MangaItemLink(item: .listed($0)) }
                }
                .padding(.horizontal, Spacing.page).padding(.vertical, 12).studioFade()
            } else if let failure {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load", message: failure, actionTitle: "Try again") { Task { await read() } }.frame(minHeight: 420)
            } else if entries != nil {
                EmptyStateView(symbol: "books.vertical", title: "Nothing here", message: "AniList has no manga for this right now.").frame(minHeight: 420)
            } else if Studio.on {
                ReadingGridSkeleton(count: 12).padding(.horizontal, Spacing.page).padding(.vertical, 12)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            }
        }
        .harborBackground()
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .task { if entries == nil { await read() } }
    }

    private func read() async {
        failure = nil
        do { entries = try await load() } catch is CancellationError {} catch { failure = error.localizedDescription }
    }
}

extension AniListStore {
    /// The best match for each name, in the order given. Asked in batches, as AniList limits how much one question may hold.
    func mangaNamed(_ names: [String]) async throws -> [AniListEntry] {
        var out: [AniListEntry] = [], seen = Set<Int>()
        for start in stride(from: 0, to: names.count, by: 8) {
            let batch = Array(names[start..<min(start + 8, names.count)])
            let key = "manga-named-" + String(batch.joined(separator: "-").lowercased().filter { $0.isLetter || $0.isNumber }.prefix(120))
            var found = AnimeDiskCache.load([AniListEntry].self, key, maxAge: 14 * 86_400) ?? []
            if found.isEmpty {
                let asks = batch.indices.map { "q\($0): Page(perPage: 1) { media(search: $n\($0), type: MANGA, format_not: NOVEL, sort: SEARCH_MATCH) { \(Self.cardFields) } }" }
                let data = try await query("query (\(batch.indices.map { "$n\($0): String" }.joined(separator: ", "))) { \(asks.joined(separator: " ")) }",
                                           Dictionary(uniqueKeysWithValues: batch.enumerated().map { ("n\($0.offset)", $0.element) }))
                found = batch.indices.compactMap { i in ((data["q\(i)"] as? [String: Any])?["media"] as? [[String: Any]])?.first.flatMap { Self.entry($0, .manga) } }
                if found.count == batch.count { AnimeDiskCache.save(found, key) }
            }
            out += found.filter { seen.insert($0.id).inserted }
        }
        return out
    }
}
