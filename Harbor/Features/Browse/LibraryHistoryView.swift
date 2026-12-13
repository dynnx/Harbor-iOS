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

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.display(21, weight: .medium))
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .plainRow(insets: EdgeInsets(top: 10, leading: Spacing.page, bottom: 6, trailing: Spacing.page))
    }
}

private extension View {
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
