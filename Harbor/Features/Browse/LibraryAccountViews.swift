import SwiftUI

/// Everything finished, newest first: films watched and shows with episodes seen.
struct LibraryWatchedView: View {
    @State private var filter = LibraryWatchlistView.Filter.all

    var body: some View {
        let all = LibraryStore.shared.entries.values.filter { !$0.watched.isEmpty }
            .sorted { ($0.lastWatched ?? .distantPast, $0.name) > ($1.lastWatched ?? .distantPast, $1.name) }
        let shown = all.filter(filter.matches)
        ScrollView {
            if all.isEmpty {
                EmptyStateView(symbol: "checkmark.circle", title: "Nothing watched yet", message: "Films you finish and shows you work through are kept here.").frame(minHeight: 460)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if Studio.library {
                        LibraryFilterBar {
                            ForEach(LibraryWatchlistView.Filter.allCases) { f in
                                Chip(title: f.title, isSelected: f == filter) { withAnimation(.studioBase) { filter = f } }
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            ForEach(LibraryWatchlistView.Filter.allCases) { f in Chip(title: f.title, isSelected: f == filter) { filter = f } }
                        }
                        .padding(.horizontal, Spacing.page)
                    }
                    if shown.isEmpty {
                        EmptyStateView(symbol: "line.3.horizontal.decrease", title: "None here", message: "Nothing you watched matches this filter.").frame(minHeight: 300)
                    }
                    LibraryGrid(metas: shown.map(\.meta)) { meta in
                        let entry = LibraryStore.shared.entry(meta.id)
                        return meta.type == "movie" ? nil : entry.map { $0.watched.count == 1 ? "1 episode" : "\($0.watched.count) episodes" }
                    }
                }
                .padding(.top, Studio.library ? 6 : 0)
                .padding(.bottom, 28)
            }
        }
        .libraryScroll()
    }
}

/// A plain poster grid with an optional line under each name.
struct LibraryGrid: View {
    let metas: [MetaItem]
    var caption: (MetaItem) -> String? = { _ in nil }

    var body: some View {
        if Studio.library { studio } else { classic }
    }

    private var studio: some View {
        LibraryTitles(metas: metas) { meta in
            NavigationLink(value: meta) {
                LibraryTitleLabel(meta: meta, detail: caption(meta).map { LibraryTag.studio($0).replacingOccurrences(of: " · ", with: ", ") })
            }
            .metaContextMenu(meta)
            .accessibilityLabel([meta.name, caption(meta)].compactMap { $0 }.joined(separator: ", "))
        }
    }

    private var classic: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(metas) { meta in
                NavigationLink(value: meta) {
                    VStack(alignment: .leading, spacing: 5) {
                        PosterImage(meta: meta).aspectRatio(2 / 3, contentMode: .fit)
                        Text(meta.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.inkMuted).lineLimit(1)
                        if let line = caption(meta) { Text(line).font(.caption2).foregroundStyle(Color.inkSubtle).lineLimit(1) }
                    }
                }
                .buttonStyle(.pressScale)
                .metaContextMenu(meta)
                .accessibilityLabel(meta.name)
            }
        }
        .padding(.horizontal, Spacing.page)
    }
}

/// The lists of a linked account, read as they are there. Looking at them changes nothing in the library.
struct LibraryAccountView: View {
    enum Account { case trakt, simkl, mal, letterboxd }
    let account: Account

    private struct Shelf: Hashable { var id: String; var title: String }
    private var shelves: [Shelf] {
        switch account {
        case .trakt: [Shelf(id: "upnext", title: "Up next"), Shelf(id: "watchlist", title: "Watchlist"), Shelf(id: "lists", title: "Lists"),
                       Shelf(id: "history", title: "History"), Shelf(id: "picks", title: "Picks for you")]
        case .simkl: [Shelf(id: "watching", title: "Watching"), Shelf(id: "plantowatch", title: "Plan to watch"), Shelf(id: "completed", title: "Completed"),
                      Shelf(id: "hold", title: "On hold"), Shelf(id: "dropped", title: "Dropped")]
        case .mal: [Shelf(id: "watching", title: "Watching"), Shelf(id: "plan_to_watch", title: "Plan to watch"), Shelf(id: "completed", title: "Completed"),
                    Shelf(id: "on_hold", title: "On hold"), Shelf(id: "dropped", title: "Dropped")]
        case .letterboxd: LetterboxdStore.Shelf.allCases.map { Shelf(id: $0.rawValue, title: $0.title) }
        }
    }

    @State private var shelf = ""
    @State private var metas: [String: [MetaItem]] = [:]
    @State private var plays: [TraktPlay]?
    @State private var lists: [TraktList]?
    @State private var upNext: [String: TraktUpNext] = [:]
    @State private var failure: String?
    @State private var removalFailed = false
    @Environment(LibraryShell.self) private var shell: LibraryShell?

    private var pane: LibraryView.Pane {
        switch account {
        case .trakt: .trakt
        case .simkl: .simkl
        case .mal: .mal
        case .letterboxd: .letterboxd
        }
    }

    private func count(_ shelf: String) -> Int? {
        shelf == "history" ? plays?.count : shelf == "lists" ? lists?.count : metas[shelf]?.count
    }

    private func chips(_ shelf: String) -> some View {
        ForEach(shelves, id: \.id) { s in
            Chip(title: s.title, isSelected: s.id == shelf) { if Studio.library { withAnimation(.studioBase) { self.shelf = s.id } } else { self.shelf = s.id } }
        }
    }

    var body: some View {
        let shelf = shelf.isEmpty ? shelves[0].id : shelf
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if Studio.library {
                    LibraryFilterBar(showsRowsButton: shelf != "history" && shelf != "lists") { chips(shelf) }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { chips(shelf) }.padding(.horizontal, Spacing.page)
                    }
                }
                if let failure {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load this list", message: failure, actionTitle: "Try again") { Task { await load(shelf) } }
                        .frame(minHeight: 380)
                } else if shelf == "history", let plays {
                    if plays.isEmpty { empty } else { history(plays) }
                } else if shelf == "lists", let lists {
                    if lists.isEmpty { empty } else { TraktListRows(lists: lists) }
                } else if let list = metas[shelf] {
                    if list.isEmpty { empty } else {
                        LibraryGrid(metas: list) { meta in
                            guard shelf == "upnext", let next = upNext[meta.id] else { return nil }
                            return "S\(next.season) · E\(next.episode)" + (next.left > 1 ? " · \(next.left) left" : "")
                        }
                    }
                } else if Studio.library { LibrarySkeleton() } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .padding(.top, Studio.library ? 6 : 0)
            .padding(.bottom, 28)
        }
        .libraryScroll()
        .onChange(of: count(shelf), initial: true) { shell?.counts[pane] = count(shelf) }
        .refreshable { await load(shelf) }
        .task(id: shelf) { if shelf == "history" ? plays == nil : shelf == "lists" ? lists == nil : metas[shelf] == nil { await load(shelf) } }
        .alert("Trakt didn't remove that", isPresented: $removalFailed) { Button("OK") {} } message: { Text("Check the connection and try again.") }
    }

    private var empty: some View {
        EmptyStateView(symbol: "tray", title: "Nothing in this list", message: "What you add there shows up here.").frame(minHeight: 380)
    }

    private func history(_ plays: [TraktPlay]) -> some View {
        let days = Dictionary(grouping: plays) { Calendar.current.startOfDay(for: $0.watchedAt ?? .distantPast) }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                if Studio.library {
                    StudioSectionTitle(day == Calendar.current.startOfDay(for: .distantPast) ? "Earlier" : CalendarDayHeader.title(for: day))
                        .padding(.top, 18).padding(.bottom, 4)
                } else { Text(day == Calendar.current.startOfDay(for: .distantPast) ? "Earlier" : CalendarDayHeader.title(for: day))
                    .font(.display(19, weight: .medium)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page).padding(.top, 14).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader) }
                ForEach(days[day] ?? []) { play in
                    NavigationLink(value: play.meta) {
                        if Studio.library { studioRow(play) } else { HStack(spacing: 14) {
                            LibraryThumb(meta: play.meta)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(play.meta.name).font(.body.weight(.medium)).foregroundStyle(Color.ink).lineLimit(2)
                                Text([play.season.flatMap { s in play.episode.map { "S\(s) · E\($0)" } }, play.watchedAt?.formatted(date: .omitted, time: .shortened)]
                                    .compactMap { $0 }.joined(separator: "  "))
                                    .font(.subheadline).foregroundStyle(Color.inkMuted)
                            }
                            Spacer(minLength: 0)
                        }
                        .multilineTextAlignment(.leading).padding(.horizontal, Spacing.page).padding(.vertical, 8).contentShape(Rectangle()) }
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.985))
                    .contextMenu {
                        Button(role: .destructive) {
                            Task {
                                if await TraktStore.shared.remove(play) {
                                    withAnimation(.harbor()) {
                                        self.plays?.removeAll { $0.meta.id == play.meta.id && $0.season == play.season && $0.episode == play.episode }
                                    }
                                } else { removalFailed = true }
                            }
                        } label: { Label("Remove from Trakt history", systemImage: "trash") }
                    }
                }
            }
        }
    }

    private func studioRow(_ play: TraktPlay) -> some View {
        let tag = play.season.flatMap { s in play.episode.map { String(format: "S%02dE%02d", s, $0) } }
        return StudioRow(title: play.meta.name, detail: tag ?? play.meta.libraryLine) {
            LibraryThumb(meta: play.meta, width: 44)
        } trailing: {
            if let at = play.watchedAt {
                Text(at.formatted(date: .omitted, time: .shortened)).font(.studio(12)).foregroundStyle(Color.inkSubtle).monospacedDigit().fixedSize()
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func load(_ shelf: String) async {
        failure = nil
        do {
            switch (account, shelf) {
            case (.trakt, "history"): plays = try await TraktStore.shared.plays()
            case (.trakt, "lists"): lists = try await TraktStore.shared.lists()
            case (.trakt, "upnext"):
                let next = await TraktStore.shared.upNext()
                upNext = Dictionary(next.map { ($0.id, $0) }) { a, _ in a }
                metas[shelf] = next.map(\.meta)
            case (.trakt, "picks"):
                await TraktStore.shared.refreshRecommendations()
                metas[shelf] = TraktStore.shared.recommendations
            case (.trakt, _): metas[shelf] = try await TraktStore.shared.watchlistItems()
            case (.simkl, _): metas[shelf] = unique(try await SimklStore.shared.list(shelf))
            case (.letterboxd, _): metas[shelf] = unique(try await letterboxd(shelf))
            case (.mal, _): metas[shelf] = unique(try await MALStore.shared.list(shelf))
            }
        } catch is CancellationError {
        } catch { if metas[shelf] == nil { failure = error.localizedDescription } }
    }

    /// Letterboxd hands out a hundred at a time.
    private func letterboxd(_ id: String) async throws -> [MetaItem] {
        guard let shelf = LetterboxdStore.Shelf(rawValue: id) else { return [] }
        var all: [MetaItem] = []
        while all.count < 500 {
            let page = try await LetterboxdStore.shared.films(shelf, skip: all.count)
            all += page
            if page.count < 100 { break }
        }
        return all
    }

    private func unique(_ metas: [MetaItem]) -> [MetaItem] {
        var seen = Set<String>()
        return metas.filter { seen.insert($0.id).inserted }
    }
}

/// The person's Trakt lists and the ones they liked; each opens its titles.
struct TraktListRows: View {
    let lists: [TraktList]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(lists) { list in
                NavigationLink { TraktListView(list: list) } label: {
                    if Studio.library { studioRow(list) } else { HStack(spacing: 14) {
                        Image(systemName: list.owner == nil ? "list.bullet" : "heart").font(.system(size: 17, weight: .medium)).foregroundStyle(Color.accent)
                            .frame(width: 40, height: 40).background(Color.accentSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(list.name).font(.body.weight(.medium)).foregroundStyle(Color.ink).lineLimit(2)
                            Text([list.owner.map { "By \($0)" }, list.count == 1 ? "1 title" : "\(list.count) titles"].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle).accessibilityHidden(true)
                    }
                    .multilineTextAlignment(.leading).padding(.horizontal, Spacing.page).padding(.vertical, 9).contentShape(Rectangle()) }
                }
                .buttonStyle(PressScaleStyle(scale: 0.985))
            }
        }
    }

    private func studioRow(_ list: TraktList) -> some View {
        StudioRow(title: list.name, detail: [list.owner.map { "By \($0)" }, list.count == 1 ? "1 title" : "\(list.count) titles"]
            .compactMap { $0 }.joined(separator: ", ")) {
            Image(systemName: list.owner == nil ? "list.bullet" : "heart").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.inkMuted)
                .frame(width: 48, height: 48).background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .accessibilityHidden(true)
        } trailing: {
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle).accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.page)
    }
}

/// The list's name in the bar; Studio waits until the one on the page has scrolled away.
struct LibraryListTitle: ViewModifier {
    let name: String

    func body(content: Content) -> some View {
        if Studio.library { content.studioBarTitle(name, after: 90) } else {
            content.navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct TraktListView: View {
    let list: TraktList
    @State private var metas: [MetaItem]?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if Studio.library {
                    LibraryListHeader(name: list.name, line: [list.owner.map { "By \($0)" }, list.count == 1 ? "1 title" : "\(list.count) titles"]
                        .compactMap { $0 }.joined(separator: ", "), about: list.about, metas: metas ?? [])
                        .overlay(alignment: .bottomTrailing) { LibraryRowsButton().padding(.trailing, Spacing.page - 4) }
                        .padding(.bottom, 6)
                } else if let about = list.about { Text(about).font(.subheadline).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page) }
                if let failure {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load this list", message: failure, actionTitle: "Try again") { Task { await load() } }
                        .frame(minHeight: 380)
                } else if let metas {
                    if metas.isEmpty {
                        EmptyStateView(symbol: "tray", title: "Nothing in this list", message: "Films and shows you add to it on Trakt show up here.").frame(minHeight: 380)
                    } else { LibraryGrid(metas: metas) }
                } else if Studio.library { LibrarySkeleton() } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .padding(.top, 8).padding(.bottom, 28)
        }
        .refreshable { await load() }
        .task { if metas == nil { await load() } }
        .harborBackground()
        .modifier(LibraryListTitle(name: list.name))
    }

    private func load() async {
        failure = nil
        do { metas = try await TraktStore.shared.items(of: list) } catch is CancellationError {
        } catch { if metas == nil { failure = error.localizedDescription } }
    }
}
