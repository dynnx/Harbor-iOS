import SwiftUI

/// Root of the search tab. Owns the search field; results arrive per addon as rails.
struct SearchView: View {
    @State private var model = SearchModel()
    @State private var query = ""

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var showsLanding: Bool { trimmed.count < SearchModel.minimumLength }

    var body: some View {
        if OfflineMode.shared.isOn {
            NeedsConnectionView(title: "Search needs a connection").harborBackground().navigationTitle("Search")
        } else {
            online
        }
    }

    private var online: some View {
        ScrollView {
            VStack(spacing: 0) {
                if showsLanding {
                    SearchLanding(model: model) { recent in
                        query = recent
                        model.saveRecent(recent)
                        model.queryChanged(recent, immediately: true)
                    }
                } else {
                    results
                    if !ParentalStore.shared.hidesAnime { MangaResultsRail(query: trimmed).padding(.top, Spacing.section) }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.immediately)
        .harborBackground()
        .navigationTitle("Search")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movies, series, anime, manga")
        .autocorrectionDisabled()
        .onSubmit(of: .search) {
            model.saveRecent(query)
            model.queryChanged(query, immediately: true)
        }
        .onChange(of: query) { _, new in model.queryChanged(new) }
        .task { await model.loadTrendingIfNeeded() }
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        switch model.phase {
        case .idle, .searching:
            SearchSkeleton()
        case .noSources:
            EmptyStateView(symbol: "puzzlepiece.extension", title: "Nothing to search",
                           message: "None of your addons supports search. Install one with a searchable catalog, such as Cinemeta.")
                .frame(minHeight: 380)
        case .failed(let message):
            EmptyStateView(symbol: "wifi.exclamationmark", title: "Search isn't reachable",
                           message: "\(message) Check your connection and try again.",
                           actionTitle: "Try again") { model.retry() }
                .frame(minHeight: 380)
        case .partial, .finished:
            if model.hasResults {
                resultList
            } else if model.phase == .finished {
                noResults
            } else {
                SearchSkeleton()
            }
        }
    }

    private var resultList: some View {
        LazyVStack(alignment: .leading, spacing: Spacing.section) {
            if let top = model.topResult {
                TopResultCard(meta: top)
                    .padding(.horizontal, Spacing.page)
                    .simultaneousGesture(TapGesture().onEnded { model.saveRecent(model.activeQuery) })
            }
            ForEach(model.groups) { group in
                PosterRail(title: group.title, metas: group.items)
            }
            if model.phase == .partial {
                HStack(spacing: 10) {
                    ProgressView().tint(.inkMuted)
                    Text("Still asking other addons")
                        .font(.subheadline)
                        .foregroundStyle(Color.inkSubtle)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.harbor(), value: model.groups.map(\.id))
    }

    private var noResults: some View {
        VStack(spacing: 22) {
            EmptyStateView(symbol: "magnifyingglass", title: "No results for \u{201C}\(model.activeQuery)\u{201D}",
                           message: "Check the spelling, try the original title, or search with fewer words.")
                .frame(minHeight: 280)
            if !model.trending.isEmpty {
                PosterRail(title: "Try one of these", metas: Array(model.trending.prefix(12)))
            }
        }
    }
}

// MARK: - Top result

/// Wide hero card for the best match.
private struct TopResultCard: View {
    let meta: MetaItem

    private var facts: String {
        [MediaTypes.singular(meta.type), meta.year, meta.ratingValue.map { String(format: "%.1f rating", $0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        NavigationLink(value: meta) {
            HStack(alignment: .top, spacing: 14) {
                PosterImage(meta: meta, radius: Radius.md)
                    .frame(width: 96, height: 144)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Top result")
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(Color.accent)
                    Text(meta.name)
                        .font(.display(24, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(facts)
                        .font(.subheadline)
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(1)
                    if let description = meta.description, !description.isEmpty {
                        Text(description)
                            .font(.footnote)
                            .foregroundStyle(Color.inkSubtle)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.inkSubtle)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .frame(minHeight: 168)
            .background {
                // A whisper of the artwork behind the card, kept dark so text stays readable.
                RemoteImage(url: meta.backgroundURL, maxPoints: 420) { Color.surface }
                    .opacity(0.22)
                    .overlay(LinearGradient(colors: [Color.surface.opacity(0.5), Color.surface], startPoint: .leading, endPoint: .trailing))
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            .harborCard(radius: Radius.xl, fill: .clear)
            .contentShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .metaContextMenu(meta)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Top result: \(meta.name), \(facts)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Skeleton

/// Mirrors the result layout (hero card + rails) so nothing jumps when answers arrive.
private struct SearchSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            Skeleton(radius: Radius.xl)
                .frame(height: 168)
                .padding(.horizontal, Spacing.page)
            RailSkeleton()
            RailSkeleton()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Searching")
    }
}
