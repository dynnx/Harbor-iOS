import SwiftUI

/// Calendar pane: what followed shows and the picked feeds have from two weeks back to two months ahead, as a list
/// or a month.
struct LibraryCalendarView: View {
    @State private var selectedDay: Date?
    @State private var didInitialScroll = false
    @SceneStorage("library.calendar.media") private var media = CalendarMedia.all
    @AppStorage("library.calendar.month") private var asMonth = false

    private var model: CalendarModel { .shared }

    var body: some View {
        let followed = LibraryStore.shared.followedSeries
        let days = model.shown(media)
        let focus = days.first { $0.date >= Calendar.current.startOfDay(for: Date()) }?.date ?? days.last?.date
        ScrollViewReader { proxy in
            ScrollView {
                if !days.isEmpty {
                    if asMonth {
                        CalendarMonthView(days: days, startsMonday: model.weekStartsMonday)
                    } else {
                        CalendarWeekAhead(days: days)
                        dayList(days)
                    }
                } else if model.state == .loading || model.state == .idle || !model.loadingFeeds.isEmpty {
                    CalendarSkeleton()
                } else if model.state == .failed {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load the calendar",
                                   message: "Air dates come from your addons. Check your connection and try again.",
                                   actionTitle: "Try again") { Task { await load(force: true) } }
                        .frame(minHeight: 460)
                } else if followed.isEmpty, model.feeds.isEmpty {
                    EmptyStateView(symbol: "calendar", title: "Follow some shows to see what's coming",
                                   message: "Shows you save or start appear here with their air dates. You can also pick more calendars above.")
                        .frame(minHeight: 460)
                } else {
                    EmptyStateView(symbol: "calendar.badge.clock", title: "Nothing scheduled",
                                   message: media == .all ? "Nothing here aired in the last two weeks or has a date in the next two months."
                                       : "No \(media.title.lowercased()) in the last two weeks or the next two months.")
                        .frame(minHeight: 460)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 4) {
                    controls
                    if !days.isEmpty, !asMonth {
                        CalendarWeekStrip(days: days, selected: selectedDay ?? focus) { day in
                            selectedDay = day
                            withAnimation(.harbor(0.35)) { proxy.scrollTo(day, anchor: .top) }
                        }
                    }
                }
                .background(Color.canvas)
            }
            .refreshable { await load(force: true) }
            .task(id: CalendarModel.followKey(followed)) { await load() }
            .task(id: model.feeds) { await model.loadFeeds() }
            .onChange(of: days.first?.date, initial: true) {
                // Open on today (or the next day with something) instead of two weeks in the past.
                guard !didInitialScroll, !asMonth, let focus else { return }
                didInitialScroll = true
                selectedDay = focus
                // Today's first days are already listed under "This week", so stay at the top then.
                guard !CalendarWeekAhead.hasAny(days) else { return }
                Task { @MainActor in proxy.scrollTo(focus, anchor: .top) }
            }
        }
    }

    private func load(force: Bool = false) async {
        async let shows: Void = model.load(force: force)
        async let feeds: Void = model.loadFeeds(force: force)
        _ = await (shows, feeds)
    }

    private var controls: some View {
        @Bindable var model = CalendarModel.shared
        return HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CalendarMedia.allCases.filter { $0 != .anime || !ParentalStore.shared.hidesAnime }) { m in
                        Chip(title: m.title, isSelected: m == media) { media = m }
                    }
                }
                .padding(.leading, Spacing.page)
            }
            Button {
                Haptics.select()
                withAnimation(.harbor()) { asMonth.toggle() }
            } label: { Image(systemName: asMonth ? "list.bullet" : "calendar").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel(asMonth ? "Show as a list" : "Show as a month")
            Menu {
                Section("Also show") {
                    ForEach(model.availableFeeds) { feed in
                        Toggle(feed.title, isOn: Binding(get: { model.feeds.contains(feed) },
                                                         set: { _ in model.feeds.toggle(feed) }))
                    }
                }
                Toggle("Weeks start on Monday", isOn: $model.weekStartsMonday)
            } label: {
                Image(systemName: model.feeds.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Calendars to show")
            .padding(.trailing, Spacing.page - 10)
        }
        .font(.system(size: 18, weight: .medium)).foregroundStyle(Color.inkMuted)
    }

    private func dayList(_ days: [CalendarModel.Day]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            ForEach(days) { day in
                Section {
                    ForEach(day.episodes) { episode in
                        CalendarRow(episode: episode)
                        if episode.id != day.episodes.last?.id {
                            Rectangle().fill(Color.edgeSoft).frame(height: 1)
                                .padding(.leading, Spacing.page + 64)
                        }
                    }
                } header: {
                    CalendarDayHeader(date: day.date, count: day.episodes.count)
                        .id(day.date)
                }
            }
        }
        .padding(.bottom, 28)
    }
}

// MARK: - Day header

struct CalendarDayHeader: View {
    let date: Date
    let count: Int

    static func title(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    var body: some View {
        let isToday = Calendar.current.isDateInToday(date)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Self.title(for: date))
                .font(.display(19, weight: .medium))
                .foregroundStyle(isToday ? Color.accent : Color.ink)
            if isToday || Calendar.current.isDateInTomorrow(date) || Calendar.current.isDateInYesterday(date) {
                Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.subheadline)
                    .foregroundStyle(Color.inkSubtle)
            }
            Spacer(minLength: 8)
            Text("\(count)")
                .font(.footnote)
                .foregroundStyle(Color.inkSubtle)
        }
        .lineLimit(1)
        .padding(.horizontal, Spacing.page)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.canvas)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Row

struct CalendarRow: View {
    let episode: CalendarModel.Episode

    var body: some View {
        let aired = episode.hasAired
        let when = episode.date.formatted(.relative(presentation: .named))
        NavigationLink(value: episode.show) {
            HStack(spacing: 14) {
                LibraryThumb(meta: episode.show)
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.show.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    Text(episode.label)
                        .font(.subheadline)
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Badge(text: aired ? "AIRED" : "UPCOMING", tint: aired ? .inkMuted : .accent)
                        Text(when)
                            .font(.footnote)
                            .foregroundStyle(Color.inkSubtle)
                            .lineLimit(1)
                    }
                    .padding(.top, 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.inkSubtle)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.985))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(episode.show.name), \(episode.label), \(aired ? "aired" : "airs") \(when)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Week strip

/// Horizontally scrolling run of days; days with episodes are tappable and jump the list.
private struct CalendarWeekStrip: View {
    let days: [CalendarModel.Day]
    let selected: Date?
    let onSelect: (Date) -> Void

    private struct Cell: Identifiable {
        let date: Date
        let count: Int
        var id: Date { date }
    }

    /// Every calendar day from the first to the last one shown (always including today).
    private var cells: [Cell] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let counts = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0.episodes.count) })
        guard let first = days.first?.date, let last = days.last?.date else { return [] }
        var out: [Cell] = []
        var day = min(first, today)
        let end = max(last, today)
        while day <= end, out.count < 120 {
            out.append(Cell(date: day, count: counts[day] ?? 0))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(cells) { cell in
                        cellView(cell).id(cell.date)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .frame(height: 66)
            .onChange(of: selected, initial: true) { old, new in
                guard let new else { return }
                if old == new {
                    proxy.scrollTo(new, anchor: .center)
                } else {
                    withAnimation(.harbor(0.35)) { proxy.scrollTo(new, anchor: .center) }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private func cellView(_ cell: Cell) -> some View {
        let isSelected = cell.date == selected
        let isToday = Calendar.current.isDateInToday(cell.date)
        let hasEpisodes = cell.count > 0
        return Button {
            Haptics.select()
            onSelect(cell.date)
        } label: {
            VStack(spacing: 3) {
                Text(cell.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(isSelected ? Color.canvasBase.opacity(0.7) : (isToday ? Color.accent : Color.inkSubtle))
                Text(cell.date.formatted(.dateTime.day()))
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.canvasBase : (hasEpisodes ? Color.ink : Color.inkSubtle.opacity(0.6)))
                Circle()
                    .fill(isSelected ? Color.canvasBase : Color.accent)
                    .frame(width: 4, height: 4)
                    .opacity(hasEpisodes ? 1 : 0)
            }
            .frame(width: 46, height: 60)
            .background(isSelected ? AnyShapeStyle(Color.ink) : AnyShapeStyle(hasEpisodes ? Color.surface : Color.clear),
                        in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(isToday && !isSelected ? Color.accent.opacity(0.6) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .disabled(!hasEpisodes)
        .animation(.harbor(), value: isSelected)
        .accessibilityLabel(cell.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(hasEpisodes ? (cell.count == 1 ? "1 episode" : "\(cell.count) episodes") : "No episodes")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - This week

/// Posters of what comes in the next seven days, above the list.
struct CalendarWeekAhead: View {
    let days: [CalendarModel.Day]

    private static func items(_ days: [CalendarModel.Day]) -> [CalendarModel.Episode] {
        let today = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: 7, to: today) else { return [] }
        var seen = Set<String>()
        return days.filter { $0.date >= today && $0.date < end }.flatMap(\.episodes).filter { seen.insert($0.show.id).inserted }
    }
    static func hasAny(_ days: [CalendarModel.Day]) -> Bool { !items(days).isEmpty }

    var body: some View {
        let items = Self.items(days)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Upcoming this week")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Spacing.rail) {
                        ForEach(items) { e in
                            NavigationLink(value: e.show) {
                                VStack(alignment: .leading, spacing: 5) {
                                    PosterCard(meta: e.show, width: 104)
                                    Text(CalendarDayHeader.title(for: e.date)).font(.caption.weight(.semibold)).foregroundStyle(Color.accent).lineLimit(1)
                                    Text(e.label).font(.caption).foregroundStyle(Color.inkMuted).lineLimit(2).multilineTextAlignment(.leading)
                                }
                                .frame(width: 104, alignment: .leading)
                            }
                            .buttonStyle(.pressScale)
                            .metaContextMenu(e.show)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
            .padding(.vertical, 10)
        }
    }
}

// MARK: - Month

/// A month at a time, with the chosen day's entries under it.
private struct CalendarMonthView: View {
    let days: [CalendarModel.Day]
    let startsMonday: Bool
    @State private var month = Date()
    @State private var day = Calendar.current.startOfDay(for: Date())

    private var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = startsMonday ? 2 : 1
        return c
    }

    private var cells: [Date] {
        guard let span = calendar.dateInterval(of: .month, for: month), let first = calendar.dateInterval(of: .weekOfYear, for: span.start)?.start else { return [] }
        var out: [Date] = [], at = first
        while at < span.end || out.count % 7 != 0, out.count < 42 {
            out.append(at)
            at = calendar.date(byAdding: .day, value: 1, to: at) ?? span.end
        }
        return out
    }

    private func canMove(_ months: Int) -> Bool {
        guard let next = calendar.date(byAdding: .month, value: months, to: month), let span = calendar.dateInterval(of: .month, for: next) else { return false }
        let today = calendar.startOfDay(for: Date())
        return span.end > (calendar.date(byAdding: .day, value: -CalendarModel.daysBack, to: today) ?? today)
            && span.start <= (calendar.date(byAdding: .day, value: CalendarModel.daysAhead, to: today) ?? today)
    }

    var body: some View {
        let counts = Dictionary(days.map { ($0.date, $0.episodes.count) }) { a, _ in a }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.display(22, weight: .medium)).foregroundStyle(Color.ink)
                Spacer()
                arrow("chevron.left", -1, "Previous month")
                arrow("chevron.right", 1, "Next month")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                // Counted, as the same days come again below and a grid wants every id once.
                ForEach(Array(cells.prefix(7).enumerated()), id: \.offset) { _, d in
                    Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption.weight(.semibold)).foregroundStyle(Color.inkSubtle).accessibilityHidden(true)
                }
                ForEach(cells, id: \.self) { d in cell(d, counts[d] ?? 0) }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Spacing.page).padding(.top, 8)
        .gesture(DragGesture(minimumDistance: 40).onEnded { g in
            guard abs(g.translation.width) > abs(g.translation.height) else { return }
            move(g.translation.width < 0 ? 1 : -1)
        })
        VStack(alignment: .leading, spacing: 0) {
            if let shown = days.first(where: { $0.date == day }) {
                CalendarDayHeader(date: day, count: shown.episodes.count)
                ForEach(shown.episodes) { CalendarRow(episode: $0) }
            } else {
                CalendarDayHeader(date: day, count: 0)
                Text("Nothing on this day.").font(.subheadline).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page)
            }
        }
        .padding(.bottom, 28)
    }

    private func move(_ months: Int) {
        guard canMove(months), let next = calendar.date(byAdding: .month, value: months, to: month) else { return }
        Haptics.select()
        withAnimation(.harbor()) { month = next }
    }

    private func arrow(_ symbol: String, _ months: Int, _ label: String) -> some View {
        Button { move(months) } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(!canMove(months)).opacity(canMove(months) ? 1 : 0.3)
        .accessibilityLabel(label)
    }

    private func cell(_ d: Date, _ count: Int) -> some View {
        let inMonth = calendar.isDate(d, equalTo: month, toGranularity: .month), chosen = d == day
        return Button {
            Haptics.select()
            day = d
        } label: {
            VStack(spacing: 3) {
                Text(d.formatted(.dateTime.day())).font(.callout.weight(calendar.isDateInToday(d) ? .bold : .medium)).monospacedDigit()
                    .foregroundStyle(chosen ? Color.canvasBase : calendar.isDateInToday(d) ? Color.accent : inMonth ? Color.ink : Color.inkSubtle.opacity(0.5))
                HStack(spacing: 2) {
                    ForEach(0..<min(count, 3), id: \.self) { _ in Circle().fill(chosen ? Color.canvasBase : Color.accent).frame(width: 4, height: 4) }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(chosen ? AnyShapeStyle(Color.ink) : AnyShapeStyle(count > 0 ? Color.surface : .clear), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(count == 0 ? "Nothing" : "\(count) on this day")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: - Skeleton

private struct CalendarSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(0..<2, id: \.self) { _ in
                Skeleton(radius: 6).frame(width: 130, height: 20)
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 14) {
                        Skeleton(radius: Radius.sm).frame(width: 50, height: 75)
                        VStack(alignment: .leading, spacing: 8) {
                            Skeleton(radius: 5).frame(width: 170, height: 16)
                            Skeleton(radius: 5).frame(width: 230, height: 13)
                            Skeleton(radius: 5).frame(width: 90, height: 12)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.page)
        .padding(.top, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading calendar")
    }
}
