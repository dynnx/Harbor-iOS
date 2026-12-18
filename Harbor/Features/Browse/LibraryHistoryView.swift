import SwiftUI

/// History pane: Continue Watching rail, then everything watched, newest first.
struct LibraryHistoryView: View {
    var body: some View {
        let library = LibraryStore.shared
        let history = library.history
        let continuing = library.continueWatching

        if history.isEmpty && continuing.isEmpty {
            ScrollView {
                EmptyStateView(symbol: "clock.arrow.circlepath", title: "Nothing watched yet",
                               message: "Movies and episodes you play are kept here, so you can pick up where you left off.")
                    .frame(minHeight: 460)
            }
            .libraryScroll()
        } else if Studio.library {
            studio(history, continuing)
        } else {
            List {
                if !continuing.isEmpty {
                    heading("Continue Watching")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Spacing.rail) {
                            ForEach(continuing) { entry in
                                HistoryContinueCard(entry: entry)
                            }
                        }
                        .padding(.horizontal, Spacing.page)
                    }
                    .scrollClipDisabled()
                    .plainRow(insets: EdgeInsets(top: 2, leading: 0, bottom: 18, trailing: 0))
                }
                if !history.isEmpty {
                    heading("History")
                    ForEach(history) { entry in
                        NavigationLink(value: entry.meta) { HistoryRow(entry: entry) }
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(Color.edgeSoft)
                            .listRowInsets(EdgeInsets(top: 9, leading: Spacing.page, bottom: 9, trailing: Spacing.page))
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 64 }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    library.removeFromHistory(entry.id)
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    library.removeFromHistory(entry.id)
                                } label: {
                                    Label("Remove from History", systemImage: "trash")
                                }
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, 20, for: .scrollContent)
            .animation(.harbor(), value: history.map(\.id))
        }
    }

    // MARK: Studio

    private func studio(_ history: [LibraryEntry], _ continuing: [LibraryEntry]) -> some View {
        List {
            if !continuing.isEmpty {
                StudioSectionTitle("Continue watching").plainRow(insets: EdgeInsets(top: 16, leading: 0, bottom: 12, trailing: 0))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Studio.cardGap) {
                        ForEach(Array(continuing.enumerated()), id: \.element.id) { index, entry in
                            StudioHistoryCard(entry: entry).studioRise(index)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
                .plainRow(insets: EdgeInsets(top: 0, leading: 0, bottom: 14, trailing: 0))
            }
            ForEach(Self.groups(history), id: \.title) { group in
                StudioSectionTitle(group.title).plainRow(insets: EdgeInsets(top: 18, leading: 0, bottom: 4, trailing: 0))
                ForEach(group.entries) { studioRow($0) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 20, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 1)
        .libraryScroll()
        .animation(.studioBase, value: history.map(\.id))
    }

    private func studioRow(_ entry: LibraryEntry) -> some View {
        NavigationLink(value: entry.meta) { StudioHistoryRow(entry: entry) }
            .navigationLinkIndicatorVisibility(.hidden)
            .plainRow(insets: EdgeInsets(top: 0, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) { LibraryStore.shared.removeFromHistory(entry.id) } label: { Label("Remove", systemImage: "trash") }
            }
            .contextMenu {
                Button(role: .destructive) { LibraryStore.shared.removeFromHistory(entry.id) } label: {
                    Label("Remove from History", systemImage: "trash")
                }
            }
    }

    /// Today, Yesterday, the rest of the week, then month by month.
    private static func groups(_ history: [LibraryEntry]) -> [(title: String, entries: [LibraryEntry])] {
        let calendar = Calendar.current, now = Date()
        func title(_ date: Date) -> String {
            if calendar.isDateInToday(date) { return "Today" }
            if calendar.isDateInYesterday(date) { return "Yesterday" }
            if let week = calendar.date(byAdding: .day, value: -7, to: now), date > week { return "Last 7 days" }
            return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
        }
        var out: [(title: String, entries: [LibraryEntry])] = []
        for entry in history {
            let name = title(entry.lastWatched ?? .distantPast)
            if out.last?.title == name { out[out.count - 1].entries.append(entry) } else { out.append((name, [entry])) }
        }
        return out
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.display(21, weight: .medium))
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .plainRow(insets: EdgeInsets(top: 10, leading: Spacing.page, bottom: 6, trailing: Spacing.page))
    }
}

extension View {
    /// A list row with no chrome: clear background, hidden separators, explicit insets.
    func plainRow(insets: EdgeInsets) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(insets)
    }
}

// MARK: - Row

private struct HistoryRow: View {
    let entry: LibraryEntry

    private var detail: String {
        if let p = entry.progress, let tag = p.episodeTag {
            let episode = [tag, p.episodeTitle?.nilIfEmpty].compactMap { $0 }.joined(separator: " \u{2014} ")
            return p.upNext ? "Up next: \(episode)" : episode
        }
        return MediaTypes.singular(entry.type)
    }

    private var unfinished: Double? {
        guard let p = entry.progress, !p.upNext, p.fraction > 0.02, p.fraction < LibraryStore.finishedRatio else { return nil }
        return p.fraction
    }

    var body: some View {
        HStack(spacing: 14) {
            LibraryThumb(meta: entry.meta)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.inkMuted)
                    .lineLimit(1)
                if let date = entry.lastWatched {
                    Text(date.formatted(.relative(presentation: .named)))
                        .font(.footnote)
                        .foregroundStyle(Color.inkSubtle)
                        .lineLimit(1)
                }
                if let unfinished {
                    ProgressBar(fraction: unfinished, track: .edge)
                        .frame(maxWidth: 180)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [entry.name, detail]
        if let date = entry.lastWatched { parts.append("watched \(date.formatted(.relative(presentation: .named)))") }
        if let unfinished { parts.append("\(Int(unfinished * 100)) percent watched") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Studio row and card

private struct StudioHistoryRow: View {
    let entry: LibraryEntry

    private var detail: String {
        guard let p = entry.progress, let tag = p.studioTag else { return entry.meta.libraryLine }
        let episode = [tag, p.episodeTitle?.nilIfEmpty].compactMap { $0 }.joined(separator: "  ")
        return p.upNext ? "Up next: \(episode)" : episode
    }

    private var unfinished: Double? {
        guard let p = entry.progress, !p.upNext, p.fraction > 0.02, p.fraction < LibraryStore.finishedRatio else { return nil }
        return p.fraction
    }

    /// The time for the last two days, the day for anything older.
    private var when: String? {
        guard let date = entry.lastWatched else { return nil }
        let calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date)
            ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month(.abbreviated).day())
    }

    var body: some View {
        StudioRow(title: entry.name, detail: detail) {
            LibraryThumb(meta: entry.meta, width: 44)
                .overlay(alignment: .bottom) {
                    if let unfinished { StudioProgressLine(fraction: unfinished, height: 2.5).padding(4) }
                }
        } trailing: {
            if let when { Text(when).font(.studio(12)).foregroundStyle(Color.inkSubtle).monospacedDigit().fixedSize() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [entry.name, detail]
        if let date = entry.lastWatched { parts.append("watched \(date.formatted(.relative(presentation: .named)))") }
        if let unfinished { parts.append("\(Int(unfinished * 100)) percent watched") }
        return parts.joined(separator: ", ")
    }
}

private struct StudioHistoryCard: View {
    let entry: LibraryEntry

    var body: some View {
        let p = entry.progress
        NavigationLink(value: entry.meta) {
            StudioLandscapeCard(title: entry.name, tag: p?.studioTag, detail: p?.episodeTitle?.nilIfEmpty ?? (p?.studioTag == nil ? entry.meta.libraryLine : nil),
                                pill: p?.upNext == true ? "Up next" : p?.studioLeft, image: entry.episodeStillURL, fallback: entry.backdropURL,
                                fraction: p.flatMap { $0.upNext ? nil : $0.fraction }, width: 236)
        }
        .buttonStyle(.pressScale)
        .contextMenu {
            Button {
                withAnimation(.studioBase) { LibraryStore.shared.hideFromContinue(entry.id) }
            } label: {
                Label("Hide from Continue Watching", systemImage: "eye.slash")
            }
        }
    }
}

// MARK: - Continue Watching card

private struct HistoryContinueCard: View {
    let entry: LibraryEntry
    private let width: CGFloat = 228

    private var detail: String {
        guard let p = entry.progress else { return MediaTypes.singular(entry.type) }
        let tag = p.episodeTag
        if p.upNext { return ["Up next", tag].compactMap { $0 }.joined(separator: " · ") }
        let left = p.remaining > 0 ? "\(max(1, Int((p.remaining / 60).rounded()))) min left" : nil
        return [tag, left].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? MediaTypes.singular(entry.type)
    }

    var body: some View {
        let meta = entry.meta
        NavigationLink(value: meta) {
            VStack(alignment: .leading, spacing: 7) {
                RemoteImage(url: meta.backgroundURL, maxPoints: 260) {
                    ZStack {
                        Color.elevated
                        Image(systemName: MediaTypes.symbol(entry.type))
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Color.inkSubtle)
                    }
                }
                .frame(width: width, height: width * 9 / 16)
                .overlay(alignment: .bottom) {
                    if let p = entry.progress, !p.upNext {
                        ProgressBar(fraction: p.fraction).padding(.horizontal, 10).padding(.bottom, 9)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.ink.opacity(0.07), lineWidth: 1))
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color.inkSubtle)
                        .lineLimit(1)
                }
                .frame(width: width, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .contextMenu {
            Button {
                withAnimation(.harbor()) { LibraryStore.shared.hideFromContinue(entry.id) }
            } label: {
                Label("Hide from Continue Watching", systemImage: "eye.slash")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.name), \(detail)")
        .accessibilityAddTraits(.isButton)
    }
}
