import SwiftUI

/// A title's chapters: in hundreds when there are many, searchable, with the unread ones on request.
struct MangaChapterList<Language: View>: View {
    let manga: MangaSummary
    /// In reading order.
    let chapters: [MangaChapter]
    let inProgress: MangaProgressEntry?
    /// The chapter reading goes on from; the list opens on the part that has it.
    let resumeId: String?
    let open: (MangaChapter) -> Void
    @ViewBuilder var language: Language

    @AppStorage("manga.newestFirst") private var newestFirst = true
    /// Pages three across, in place of the list.
    @AppStorage("manga.chapterGrid") private var isGrid = false
    @State private var unreadOnly = false
    @State private var searching = false
    @State private var query = ""
    @State private var part: Int?
    @FocusState private var focused: Bool
    private let store = MangaStore.shared

    private static var size: Int { 100 }
    private var isLong: Bool { chapters.count > 120 }
    private var partCount: Int { (chapters.count + Self.size - 1) / Self.size }
    private var openPart: Int {
        if let part, part < partCount { return part }
        if let resumeId, let i = chapters.firstIndex(where: { $0.id == resumeId }), i > 0 { return i / Self.size }
        return newestFirst ? partCount - 1 : 0
    }

    private var rows: [MangaChapter] {
        var list = chapters
        let text = query.trimmingCharacters(in: .whitespaces)
        if searching, !text.isEmpty { list = list.filter { MangaChapterSearch.matches($0, text) } }
        else if unreadOnly { list = list.filter { !store.isRead(manga.id, $0) } }
        else if isLong { list = Array(list[(openPart * Self.size)..<min((openPart + 1) * Self.size, list.count)]) }
        return newestFirst ? list.reversed() : list
    }

    var body: some View {
        let news = Set(MangaUpdates.shared.unread.first { $0.id == manga.id }?.chapters.map(\.id) ?? [])
        let shown = rows
        LazyVStack(alignment: .leading, spacing: Studio.on ? 0 : 4) {
            if Studio.on { tools } else { HStack(spacing: 4) {
                Text("Chapters").font(.display(21, weight: .medium)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                language
                if chapters.count > 12 {
                    icon("magnifyingglass", "Find a chapter", on: searching) {
                        searching.toggle()
                        query = ""
                        focused = searching
                    }
                }
                icon(unreadOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle", "Unread only", on: unreadOnly) { unreadOnly.toggle() }
                icon(newestFirst ? "arrow.down" : "arrow.up", newestFirst ? "Newest first" : "Oldest first", on: false) { newestFirst.toggle() }
            }
            .padding(.horizontal, Spacing.page) }
            if searching {
                if Studio.on {
                    ReadingSearchField(prompt: "Chapter number or name", text: $query, opensKeyboard: true)
                        .padding(.horizontal, Spacing.page).padding(.vertical, 8)
                } else {
                    TextField("Chapter number or name", text: $query)
                        .focused($focused)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .modifier(HarborFieldModifier())
                        .padding(.horizontal, Spacing.page)
                        .padding(.bottom, 6)
                }
            } else if isLong, !unreadOnly {
                parts
            }
            if shown.isEmpty {
                Text(searching ? "No chapter matches." : "Nothing left to read here.")
                    .font(.system(size: 15)).foregroundStyle(Color.inkMuted)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            if Studio.on, isGrid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], alignment: .leading, spacing: 18) {
                    ForEach(shown) { row($0, news) }
                }
                .padding(.horizontal, Spacing.page).padding(.top, 4)
            } else {
                ForEach(shown) { row($0, news) }
            }
            if Studio.on, let credits { Text(credits).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).padding(.horizontal, Spacing.page).padding(.top, 18) }
        }
    }

    private func row(_ chapter: MangaChapter, _ news: Set<String>) -> some View {
        MangaChapterRow(manga: manga, chapter: chapter, inProgress: inProgress?.chapterId == chapter.id ? inProgress : nil,
                        isNew: news.contains(chapter.id), all: chapters, isGrid: isGrid) { open(chapter) }
    }

    /// Who made these chapters, once for the whole list; each chapter's own menu names its group.
    private var credits: String? {
        var count: [String: Int] = [:]
        for c in chapters { if let g = c.group?.nilIfEmpty { count[g, default: 0] += 1 } }
        let names = count.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
        guard !names.isEmpty else { return nil }
        return "Chapters by " + (names.count > 4 ? names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) others" : names.formatted(.list(type: .and)))
    }

    /// All or unread on the left; the language, the search and the order on the right.
    private var tools: some View {
        HStack(spacing: 4) {
            StudioSegments(options: [(false, "All"), (true, "Unread")], selection: $unreadOnly)
            Spacer(minLength: 4)
            language
            StudioIconButton(symbol: isGrid ? "list.bullet" : "square.grid.2x2", label: isGrid ? "Show as a list" : "Show as a grid", size: 36) {
                withAnimation(.studioBase) { isGrid.toggle() }
            }
            if chapters.count > 12 {
                StudioIconButton(symbol: "magnifyingglass", label: "Find a chapter", size: 36, isOn: searching) {
                    withAnimation(.studioBase) { searching.toggle() }
                    query = ""
                }
            }
            StudioIconButton(symbol: newestFirst ? "arrow.down" : "arrow.up", label: newestFirst ? "Newest first" : "Oldest first", size: 36) {
                withAnimation(.studioBase) { newestFirst.toggle() }
            }
        }
        .padding(.leading, Spacing.page).padding(.trailing, Spacing.page - 4)
        .padding(.bottom, 6)
    }

    private func icon(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(.harbor()) { action() }
        } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(on ? Color.accent : Color.inkMuted)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var parts: some View {
        let order = newestFirst ? Array((0..<partCount).reversed()) : Array(0..<partCount)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(order, id: \.self) { i in
                        Chip(title: name(of: i), isSelected: i == openPart) { part = i }.id(i)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .onAppear { proxy.scrollTo(openPart, anchor: .center) }
        }
        .padding(.bottom, 4)
    }

    /// The first and last chapter number in a part, which for a source with gaps isn't 1 to 100.
    private func name(of i: Int) -> String {
        let list = chapters[(i * Self.size)..<min((i + 1) * Self.size, chapters.count)]
        func number(_ c: MangaChapter?) -> String? { c?.chapter.flatMap { MangaFormat.number($0) } }
        if let a = number(list.first { $0.chapter != nil }), let b = number(list.last { $0.chapter != nil }) { return a == b ? a : "\(a)–\(b)" }
        return "\(i * Self.size + 1)–\(min((i + 1) * Self.size, chapters.count))"
    }
}

/// What surrounds a title: its anime, related manga, characters, and what its readers also liked.
struct MangaAboutSection: View {
    let listing: AniListEntry?
    let extras: MangaExtras?
    let failed: Bool

    var body: some View {
        if let extras {
            facts(extras)
            if !extras.anime.isEmpty { rail("Watch it", extras.anime) }
            if !extras.manga.isEmpty { rail("Related manga", extras.manga) }
            if !extras.characters.isEmpty { characters(extras.characters) }
            if !extras.recommendations.isEmpty {
                AniListRail(title: "More like this", entries: extras.recommendations) { e in e.averageScore.map { "\($0)%" } }
            }
            if let listing, !listing.officialLinks.isEmpty { OfficialMangaLinks(links: listing.officialLinks).padding(.horizontal, Spacing.page) }
        } else if failed || listing == nil {
            EmptyStateView(symbol: "info.circle", title: "Nothing more to show", message: listing == nil ? "AniList has no page for this title." : "AniList isn't answering. Pull down to try again.")
                .padding(.top, 10)
        } else if Studio.on {
            ReadingRowsSkeleton(count: 5)
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
        }
    }

    private func facts(_ x: MangaExtras) -> some View {
        var lines: [(String, String)] = []
        if !x.authors.isEmpty { lines.append((x.authors.count == 1 ? "Author" : "Authors", x.authors.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", "))) }
        if let s = listing?.averageScore { lines.append(("Score", "\(s)%" + (x.ratedRank.map { " · #\($0) rated of all time" } ?? ""))) }
        if let r = x.popularRank { lines.append(("Popularity", "#\(r) of all time")) }
        if let n = listing?.total { lines.append(("Length", "\(n) chapters")) }
        return VStack(alignment: .leading, spacing: 14) {
            if Studio.on {
                if !lines.isEmpty { ReadingFacts(lines: lines) }
                if !x.tags.isEmpty { Text(x.tags.joined(separator: ", ")).font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted).lineSpacing(2) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(lines, id: \.0) { line in
                        HStack(alignment: .top) {
                            Text(line.0).foregroundStyle(Color.inkSubtle).frame(width: 92, alignment: .leading)
                            Text(line.1).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 15))
                        .accessibilityElement(children: .combine)
                    }
                }
                if !x.tags.isEmpty { FlowLayout(spacing: 6) { ForEach(x.tags, id: \.self) { Badge(text: $0) } } }
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func rail(_ title: String, _ items: [MangaExtras.Relation]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.rail) {
                    ForEach(items) { r in
                        AniListLink(entry: r.entry) { AniListCard(entry: r.entry, caption: [r.label, r.entry.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")) }
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    private func characters(_ list: [MangaExtras.Character]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Characters")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(list) { c in
                        VStack(spacing: 6) {
                            MangaCover(url: c.image, title: "", radius: 39).frame(width: 78, height: 78)
                            Text(c.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center)
                            Text(c.role).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                        }
                        .frame(width: 86)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
        }
    }
}
