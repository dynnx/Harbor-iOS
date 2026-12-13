import SwiftUI

/// What the search tab shows before anything is typed: recent searches and a trending grid.
struct SearchLanding: View {
    let model: SearchModel
    /// Called when a recent search is tapped.
    let onPick: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            if !model.recents.isEmpty { recents }
            trending
        }
        .animation(.harbor(), value: model.recents)
    }

    // MARK: Recents

    private var recents: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recent searches")
                    .font(.display(21, weight: .medium))
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button("Clear all") {
                    Haptics.tap()
                    model.clearRecents()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.inkMuted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("Clear all recent searches")
            }
            .padding(.horizontal, Spacing.page)

            VStack(spacing: 0) {
                ForEach(model.recents, id: \.self) { recent in
                    HStack(spacing: 0) {
                        Button {
                            Haptics.select()
                            onPick(recent)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Color.inkSubtle)
                                    .frame(width: 22)
                                    .accessibilityHidden(true)
                                Text(recent)
                                    .font(.body)
                                    .foregroundStyle(Color.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                            }
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Search for \(recent)")

                        Button {
                            Haptics.tap()
                            model.removeRecent(recent)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.inkSubtle)
                                .frame(width: 44, height: 48)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(recent) from recent searches")
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 2)
                    if recent != model.recents.last {
                        Rectangle().fill(Color.edgeSoft).frame(height: 1).padding(.leading, 48)
                    }
                }
            }
            .harborCard()
            .padding(.horizontal, Spacing.page)
        }
    }

    // MARK: Trending

    private var trending: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Trending now")
            switch model.trendingState {
            case .loading:
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(0..<12, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 6) {
                            Skeleton().aspectRatio(2.0 / 3.0, contentMode: .fit)
                            Skeleton(radius: 4).frame(height: 15).padding(.trailing, 28)
                        }
                    }
                }
                .padding(.horizontal, Spacing.page)
            case .failed:
                EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load trending titles",
                               message: "Check your connection and try again. Search still works once you're back online.",
                               actionTitle: "Try again") { Task { await model.loadTrending() } }
                    .frame(minHeight: 300)
            case .loaded:
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(model.trending) { meta in
                        NavigationLink(value: meta) {
                            VStack(alignment: .leading, spacing: 6) {
                                PosterImage(meta: meta).aspectRatio(2.0 / 3.0, contentMode: .fit)
                                Text(meta.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Color.inkMuted)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.pressScale)
                        .metaContextMenu(meta)
                        .accessibilityLabel(meta.name + (meta.year.map { ", \($0)" } ?? ""))
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
        }
    }
}
