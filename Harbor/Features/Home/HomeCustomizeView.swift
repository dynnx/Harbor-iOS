import SwiftUI

/// Settings → Home → Arrange Home. Every row with its place, name and look.
struct HomeCustomizeView: View {
    @State private var rows: [HomeRow] = []
    @State private var renaming: HomeRow?
    @State private var name = ""
    private var store: HomeRailsStore { .shared }

    var body: some View {
        List {
            Section {
                ForEach(rows) { row in line(row) }
                    .onMove { from, to in
                        rows.move(fromOffsets: from, toOffset: to)
                        store.layout.order = rows.map(\.id) + store.layout.order.filter { id in !rows.contains { $0.id == id } }
                    }
            } footer: {
                Text(Studio.on ? "Drag a row to move it. Continue watching always comes first. The streaming services share one row, at the place of the highest one."
                     : "Drag a row to move it. Continue Watching and Continue Reading always come first.")
            }
            .harborRows()
            Section {
                Button("Put everything back") {
                    Haptics.tap()
                    withAnimation(.harbor()) { store.layout = .init(); reload() }
                }
                .disabled(store.layout == .init())
            }
            .harborRows()
        }
        .harborList()
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Arrange Home").navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .alert("Rename row", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { rename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: { Text("Leave it empty to get the old name back.") }
    }

    private func line(_ row: HomeRow) -> some View {
        let hidden = store.layout.hidden.contains(row.id)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).foregroundStyle(hidden ? Color.inkSubtle : Color.ink).lineLimit(2)
                if hidden || row.style == .rank {
                    Text(hidden ? "Hidden" : "Top 10").font(.footnote).foregroundStyle(Color.inkSubtle)
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button { toggle(\.hidden, row.id) } label: { Label(hidden ? "Show on Home" : "Hide from Home", systemImage: hidden ? "eye" : "eye.slash") }
                Button { name = row.title; renaming = row } label: { Label("Rename", systemImage: "pencil") }
                Button { number(row) } label: { Label(row.style == .rank ? "Show without numbers" : "Number as a Top 10", systemImage: "list.number") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 19)).foregroundStyle(Color.inkMuted).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(row.title)")
        }
    }

    private func toggle(_ list: WritableKeyPath<HomeRailsStore.Layout, [String]>, _ id: String) {
        Haptics.select()
        var layout = store.layout
        if let i = layout[keyPath: list].firstIndex(of: id) { layout[keyPath: list].remove(at: i) } else { layout[keyPath: list].append(id) }
        store.layout = layout
        reload()
    }

    private func number(_ row: HomeRow) {
        Haptics.select()
        var layout = store.layout
        layout.ranked.removeAll { $0 == row.id }
        layout.plain.removeAll { $0 == row.id }
        let usual = HomeModel().outline().first { $0.id == row.id }?.style
        if row.style == .rank { if usual == .rank { layout.plain.append(row.id) } } else if usual != .rank { layout.ranked.append(row.id) }
        store.layout = layout
        reload()
    }

    private func rename() {
        guard let row = renaming else { return }
        store.layout.names[row.id] = name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty.map { String($0.prefix(60)) }
        renaming = nil
        reload()
    }

    private func reload() { rows = store.arranged(HomeModel().outline(), includingHidden: true) }
}

/// Episodes from the last two weeks of shows someone has started and not seen yet.
/// Home loads the calendar for it: while there is nothing to show this is an empty view, and those never appear.
struct NewEpisodesRail: View {
    private var calendar: CalendarModel { .shared }
    private var rails: HomeRailsStore { .shared }

    var body: some View {
        let library = LibraryStore.shared
        let now = Date()
        let fresh = calendar.days.flatMap(\.episodes).filter { e in
            guard e.date <= now, let entry = library.entry(e.show.id), entry.lastWatched != nil else { return false }
            return !entry.watched.contains(e.videoId)
        }
        // One card a show: the oldest one not seen yet.
        var seen = Set<String>()
        let items = fresh.filter { seen.insert($0.show.id).inserted }.sorted { $0.date > $1.date }
        Group {
            if Studio.on {
                StudioEpisodeRails(fresh: rails.newEpisodesOn ? Array(items.prefix(20)) : [], coming: rails.comingUpOn ? coming(now) : [])
            } else if !items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "New Episodes")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Spacing.rail) {
                            ForEach(items.prefix(20)) { e in
                                NavigationLink(value: e.show) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        PosterCard(meta: e.show, width: 118)
                                        Text(e.label).font(.caption).foregroundStyle(Color.inkMuted).lineLimit(2).multilineTextAlignment(.leading)
                                            .frame(width: 118, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.pressScale)
                                .metaContextMenu(e.show)
                            }
                        }
                        .padding(.horizontal, Spacing.page)
                    }
                    .scrollClipDisabled()
                }
            }
        }
    }

    /// The next episode of each show that has one in the coming two weeks.
    private func coming(_ now: Date) -> [CalendarModel.Episode] {
        guard Studio.on else { return [] }
        var seen = Set<String>()
        let limit = now.addingTimeInterval(14 * 86400)
        return Array(calendar.days.flatMap(\.episodes).filter { $0.date > now && $0.date < limit }
            .sorted { $0.date < $1.date }.filter { seen.insert($0.show.id).inserted }.prefix(20))
    }
}

/// Studio's two rows of episode cards: what came out and what is next.
private struct StudioEpisodeRails: View {
    let fresh: [CalendarModel.Episode]
    let coming: [CalendarModel.Episode]
    private var rails: HomeRailsStore { .shared }

    var body: some View {
        if !fresh.isEmpty || !coming.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.section) {
                if !fresh.isEmpty { rail(rails.title(.newEpisodes, "New releases"), fresh, wide: true) }
                if !coming.isEmpty { rail(rails.title(.comingUp, "Coming up"), coming, wide: false) }
            }
        }
    }

    private func rail(_ title: String, _ items: [CalendarModel.Episode], wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: Studio.headerGap) {
            StudioSectionTitle(title)
            HomeStrip(gap: wide ? Studio.homeGap : 18) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, e in
                    let place = HomeWords.episode(videoId: e.videoId, meta: e.show) ?? e.tag
                    NavigationLink(value: e.show) {
                        if wide {
                            HomeEpisodeCard(meta: e.show, picture: still(e), title: e.show.name, line: HomeWords.line(place, HomeWords.day(e.date)))
                        } else {
                            HomeDayCard(meta: e.show, day: HomeWords.day(e.date), line: [place, e.date.formatted(date: .omitted, time: .shortened)].compactMap { $0 }.joined(separator: "\n"))
                        }
                    }
                    .buttonStyle(.pressScale)
                    .metaContextMenu(e.show)
                    .studioRise(index)
                }
            }
        }
    }

    private func still(_ e: CalendarModel.Episode) -> URL? {
        let parts = e.videoId.split(separator: ":")
        guard e.hasAired, parts.count == 3, parts[0].hasPrefix("tt") else { return nil }
        return URL(string: "https://episodes.metahub.space/\(parts[0])/\(parts[1])/\(parts[2])/w780.jpg")
    }
}

struct AnimeGenresView: View {
    private var store: HomeRailsStore { .shared }

    var body: some View {
        List {
            Section {
                ForEach(AnimePicks.genres, id: \.id) { genre in
                    Toggle(genre.name, isOn: Binding(get: { store.animeGenres.contains(genre.id) }, set: { on in
                        if on { store.animeGenres.append(genre.id) } else { store.animeGenres.removeAll { $0 == genre.id } }
                    }))
                }
            } footer: { Text("Top Picks for You also looks at what you watched.") }
            .harborRows()
        }
        .harborList()
        .navigationTitle("Favorite anime genres").navigationBarTitleDisplayMode(.inline)
    }
}
