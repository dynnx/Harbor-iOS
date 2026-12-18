import SwiftUI

/// Watchlist pane: filterable, sortable poster grid.
struct LibraryWatchlistView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all, movies, series
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .movies: "Movies"
            case .series: "Series"
            }
        }
        func matches(_ entry: LibraryEntry) -> Bool {
            switch self {
            case .all: true
            case .movies: entry.type == "movie"
            case .series: entry.type == "series" || entry.type == "anime"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case added, watched, title, year
        var id: String { rawValue }
        var title: String {
            switch self {
            case .added: "Recently added"
            case .watched: "Recently watched"
            case .title: "Title"
            case .year: "Year"
            }
        }
        /// The short word on Studio's sort pill.
        var short: String {
            switch self {
            case .added: "Added"
            case .watched: "Watched"
            case .title: "Title"
            case .year: "Year"
            }
        }
    }

    @SceneStorage("library.watchlist.filter") private var filter: Filter = .all
    @AppStorage("library.watchlist.sort") private var sort: Sort = .added
    @AppStorage(LibraryPictures.key) private var asPictures = false
    @Environment(\.horizontalSizeClass) private var width
    /// Release years, looked up lazily because library entries don't store one.
    @State private var years: [String: Int] = [:]

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)]

    private var all: [LibraryEntry] { LibraryStore.shared.watchlist }

    private var visible: [LibraryEntry] {
        let list = all.filter(filter.matches)
        switch sort {
        case .added:
            return list
        case .watched:
            // Titles never played keep their place after the ones that were.
            return list.filter { $0.lastWatched != nil }.sorted { ($0.lastWatched ?? .distantPast) > ($1.lastWatched ?? .distantPast) }
                + list.filter { $0.lastWatched == nil }
        case .title:
            return list.sorted { Self.sortKey($0.name).localizedStandardCompare(Self.sortKey($1.name)) == .orderedAscending }
        case .year:
            // Newest first; titles whose year isn't known yet keep their place at the end.
            return list.sorted { (years[$0.id] ?? Int.min) > (years[$1.id] ?? Int.min) }
        }
    }

    var body: some View {
        Group { if Studio.library { studio } else { classic } }
            .task(id: sort == .year ? all.map(\.id).joined(separator: ",") : "") {
                if sort == .year { await loadYears() }
            }
    }

    // MARK: Studio

    private var studio: some View {
        let entries = visible
        // Letters only help a long list that is in their order.
        let letters = sort == .title && entries.count > 24 ? firstByLetter(entries) : [:]
        return ScrollViewReader { reader in
            ScrollView {
                if all.isEmpty { emptyState } else {
                    VStack(alignment: .leading, spacing: 10) {
                        studioControls
                        if entries.isEmpty { noMatches } else {
                            LibraryTitles(metas: entries.map(\.meta), trailing: letters.isEmpty ? Spacing.page : LibraryLetters.width + 4) { meta in
                                if let entry = LibraryStore.shared.entry(meta.id) { studioCell(entry, meta) }
                            }
                            .animation(.studioBase, value: entries.map(\.id))
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
            }
            .libraryScroll()
            .overlay(alignment: .trailing) {
                if !letters.isEmpty { LibraryLetters(first: letters) { reader.scrollTo(scrollId($0, in: entries), anchor: .top) } }
            }
        }
    }

    private var studioControls: some View {
        LibraryFilterBar {
            ForEach(Filter.allCases) { option in
                Chip(title: option.title, isSelected: filter == option) { withAnimation(.studioBase) { filter = option } }
            }
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                StudioMenuLabel(title: sort.short, symbol: "arrow.up.arrow.down")
            }
            .accessibilityLabel("Sort by \(sort.title)")
        }
    }

    private func studioCell(_ entry: LibraryEntry, _ meta: MetaItem) -> some View {
        let year = years[entry.id].map(String.init)
        return NavigationLink(value: meta) {
            LibraryTitleLabel(meta: meta, detail: year.map { "\($0), \(MediaTypes.singular(entry.type))" }, showBookmark: false)
        }
        .contextMenu { cellMenu(entry, meta) }
        .accessibilityLabel(entry.name)
        .accessibilityHint("Opens details. Long press for options.")
    }

    private func firstByLetter(_ entries: [LibraryEntry]) -> [String: String] {
        Dictionary(entries.map { (LibraryLetters.letter(of: Self.sortKey($0.name)), $0.id) }) { a, _ in a }
    }

    /// What to scroll to for a title: itself, or the row of pictures it is in.
    private func scrollId(_ id: String, in entries: [LibraryEntry]) -> String {
        guard asPictures, let index = entries.firstIndex(where: { $0.id == id }) else { return id }
        return LibraryPictures.rows(entries.count, isWide: width == .regular).first { $0.range.contains(index) }?.id ?? id
    }

    private var emptyState: some View {
        EmptyStateView(symbol: "bookmark", title: "Your watchlist is empty",
                       message: "Tap the bookmark button on any movie or series to save it here for later.")
            .frame(minHeight: 460)
    }

    private var noMatches: some View {
        EmptyStateView(symbol: "line.3.horizontal.decrease",
                       title: "No \(filter.title.lowercased()) saved",
                       message: "Nothing in your watchlist matches this filter.",
                       actionTitle: "Show all") { filter = .all }
            .frame(minHeight: 340)
    }

    // MARK: Classic

    private var classic: some View {
        let entries = visible
        return ScrollView {
            if all.isEmpty {
                emptyState
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    controls
                    if entries.isEmpty {
                        noMatches
                    } else {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(entries) { entry in
                                cell(entry)
                            }
                        }
                        .padding(.horizontal, Spacing.page)
                        .animation(.harbor(), value: entries.map(\.id))
                    }
                }
                .padding(.bottom, 28)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { option in
                        Chip(title: option.title, isSelected: filter == option) { filter = option }
                    }
                }
                .padding(.leading, Spacing.page)
            }
            .scrollClipDisabled()
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                    Text(sort.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.inkMuted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .padding(.trailing, Spacing.page)
            .accessibilityLabel("Sort by \(sort.title)")
        }
    }

    private func cell(_ entry: LibraryEntry) -> some View {
        let meta = entry.meta
        return NavigationLink(value: meta) {
            VStack(alignment: .leading, spacing: 6) {
                PosterImage(meta: meta).aspectRatio(2.0 / 3.0, contentMode: .fit)
                Text(entry.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.inkMuted)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.pressScale)
        .contextMenu { cellMenu(entry, meta) }
        .accessibilityLabel(entry.name)
        .accessibilityHint("Opens details. Long press for options.")
    }

    @ViewBuilder private func cellMenu(_ entry: LibraryEntry, _ meta: MetaItem) -> some View {
        Button(role: .destructive) {
            Haptics.tap()
            withAnimation(.harbor()) { _ = LibraryStore.shared.toggleWatchlist(meta) }
        } label: {
            Label("Remove from Watchlist", systemImage: "bookmark.slash")
        }
        if !ListsStore.shared.lists.isEmpty {
            Menu {
                ForEach(ListsStore.shared.lists) { list in
                    Button {
                        ListsStore.shared.toggle(meta, in: list.id)
                    } label: {
                        Label(list.name, systemImage: list.contains(entry.id) ? "checkmark" : "plus")
                    }
                }
            } label: {
                Label("Add to List", systemImage: "text.badge.plus")
            }
        }
        if entry.type == "movie" {
            let watched = LibraryStore.shared.isWatched(metaId: entry.id, videoId: entry.id)
            Button {
                LibraryStore.shared.setWatched(!watched, meta: meta, videoIds: [entry.id])
            } label: {
                Label(watched ? "Mark as Unwatched" : "Mark as Watched", systemImage: watched ? "eye.slash" : "eye")
            }
        }
    }

    /// Ignores a leading article so "The Bear" sorts under B.
    private static func sortKey(_ name: String) -> String {
        for article in ["the ", "a ", "an "] where name.lowercased().hasPrefix(article) {
            return String(name.dropFirst(article.count))
        }
        return name
    }

    private func loadYears() async {
        let missing = all.filter { years[$0.id] == nil }
        guard !missing.isEmpty else { return }
        var found: [String: Int] = [:]
        for entry in missing {
            if let year = AddonStore.shared.cachedMeta(type: entry.type, id: entry.id)?.yearInt { found[entry.id] = year }
        }
        if !found.isEmpty { years.merge(found) { $1 } }
        let remaining = missing.filter { found[$0.id] == nil }
        await withTaskGroup(of: (String, Int?).self) { group in
            var iterator = remaining.makeIterator()
            var running = 0
            while running < 6, let entry = iterator.next() {
                running += 1
                group.addTask { (entry.id, await AddonStore.shared.meta(type: entry.type, id: entry.id)?.yearInt) }
            }
            for await (id, year) in group {
                if Task.isCancelled { group.cancelAll(); return }
                if let year { years[id] = year }
                if let entry = iterator.next() {
                    group.addTask { (entry.id, await AddonStore.shared.meta(type: entry.type, id: entry.id)?.yearInt) }
                }
            }
        }
    }
}
