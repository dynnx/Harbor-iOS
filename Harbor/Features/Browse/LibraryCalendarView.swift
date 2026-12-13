import SwiftUI

/// Calendar pane: episodes of followed series from two weeks back to two months ahead, grouped by day.
struct LibraryCalendarView: View {
    @State private var selectedDay: Date?
    @State private var didInitialScroll = false

    private var model: CalendarModel { .shared }

    var body: some View {
        let followed = LibraryStore.shared.followedSeries
        let days = model.days
        ScrollViewReader { proxy in
            ScrollView {
                if followed.isEmpty {
                    EmptyStateView(symbol: "calendar", title: "Follow some series to see upcoming episodes",
                                   message: "Series you add to your watchlist or start watching appear here with their air dates.")
                        .frame(minHeight: 460)
                } else if !days.isEmpty {
                    dayList(days)
                } else {
                    switch model.state {
                    case .idle, .loading:
                        CalendarSkeleton()
                    case .failed:
                        EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load the calendar",
                                       message: "Air dates come from your addons. Check your connection and try again.",
                                       actionTitle: "Try again") { Task { await model.load(force: true) } }
                            .frame(minHeight: 460)
                    case .loaded:
                        EmptyStateView(symbol: "calendar.badge.clock", title: "Nothing scheduled",
                                       message: "None of the series you follow aired in the last two weeks or has an episode announced for the next two months.")
                            .frame(minHeight: 460)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !followed.isEmpty, !days.isEmpty {
                    CalendarWeekStrip(days: days, selected: selectedDay ?? model.focusDay) { day in
                        selectedDay = day
                        withAnimation(.harbor(0.35)) { proxy.scrollTo(day, anchor: .top) }
                    }
                    .background(Color.canvas)
                }
            }
            .refreshable { await model.load(force: true) }
            .task(id: CalendarModel.followKey(followed)) { await model.load() }
            .onChange(of: days.first?.date, initial: true) {
                // Open on today (or the next day with episodes) instead of two weeks in the past.
                guard !didInitialScroll, let focus = model.focusDay else { return }
                didInitialScroll = true
                selectedDay = focus
                Task { @MainActor in proxy.scrollTo(focus, anchor: .top) }
            }
        }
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

private struct CalendarDayHeader: View {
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
            Text(count == 1 ? "1 episode" : "\(count) episodes")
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

private struct CalendarRow: View {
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
