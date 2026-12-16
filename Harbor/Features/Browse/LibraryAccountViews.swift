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
                    HStack(spacing: 8) {
                        ForEach(LibraryWatchlistView.Filter.allCases) { f in Chip(title: f.title, isSelected: f == filter) { filter = f } }
                    }
                    .padding(.horizontal, Spacing.page)
                    if shown.isEmpty {
                        EmptyStateView(symbol: "line.3.horizontal.decrease", title: "None here", message: "Nothing you watched matches this filter.").frame(minHeight: 300)
                    }
                    LibraryGrid(metas: shown.map(\.meta)) { meta in
                        let entry = LibraryStore.shared.entry(meta.id)
                        return meta.type == "movie" ? nil : entry.map { $0.watched.count == 1 ? "1 episode" : "\($0.watched.count) episodes" }
                    }
                }
                .padding(.bottom, 28)
            }
        }
    }
}

/// A plain poster grid with an optional line under each name.
struct LibraryGrid: View {
    let metas: [MetaItem]
    var caption: (MetaItem) -> String? = { _ in nil }

    var body: some View {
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
        case .trakt: [Shelf(id: "watchlist", title: "Watchlist"), Shelf(id: "history", title: "History"), Shelf(id: "picks", title: "Picks for you")]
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
    @State private var failure: String?
    @State private var removalFailed = false

    var body: some View {
        let shelf = shelf.isEmpty ? shelves[0].id : shelf
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(shelves, id: \.id) { s in Chip(title: s.title, isSelected: s.id == shelf) { self.shelf = s.id } } }
                        .padding(.horizontal, Spacing.page)
                }
                if let failure {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load this list", message: failure, actionTitle: "Try again") { Task { await load(shelf) } }
                        .frame(minHeight: 380)
                } else if shelf == "history", let plays {
                    if plays.isEmpty { empty } else { history(plays) }
                } else if let list = metas[shelf] {
                    if list.isEmpty { empty } else { LibraryGrid(metas: list) }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .padding(.bottom, 28)
        }
        .refreshable { await load(shelf) }
        .task(id: shelf) { if shelf == "history" ? plays == nil : metas[shelf] == nil { await load(shelf) } }
        .alert("Trakt didn't remove that", isPresented: $removalFailed) { Button("OK") {} } message: { Text("Check the connection and try again.") }
    }

    private var empty: some View {
        EmptyStateView(symbol: "tray", title: "Nothing in this list", message: "What you add there shows up here.").frame(minHeight: 380)
    }

    private func history(_ plays: [TraktPlay]) -> some View {
        let days = Dictionary(grouping: plays) { Calendar.current.startOfDay(for: $0.watchedAt ?? .distantPast) }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Text(day == Calendar.current.startOfDay(for: .distantPast) ? "Earlier" : CalendarDayHeader.title(for: day))
                    .font(.display(19, weight: .medium)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page).padding(.top, 14).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(days[day] ?? []) { play in
                    NavigationLink(value: play.meta) {
                        HStack(spacing: 14) {
                            LibraryThumb(meta: play.meta)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(play.meta.name).font(.body.weight(.medium)).foregroundStyle(Color.ink).lineLimit(2)
                                Text([play.season.flatMap { s in play.episode.map { "S\(s) · E\($0)" } }, play.watchedAt?.formatted(date: .omitted, time: .shortened)]
                                    .compactMap { $0 }.joined(separator: "  "))
                                    .font(.subheadline).foregroundStyle(Color.inkMuted)
                            }
                            Spacer(minLength: 0)
                        }
                        .multilineTextAlignment(.leading).padding(.horizontal, Spacing.page).padding(.vertical, 8).contentShape(Rectangle())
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

    private func load(_ shelf: String) async {
        failure = nil
        do {
            switch (account, shelf) {
            case (.trakt, "history"): plays = try await TraktStore.shared.plays()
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
