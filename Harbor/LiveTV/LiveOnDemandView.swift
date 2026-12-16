import SwiftUI
import Observation

/// Films and series from the playlists. Libraries run to tens of thousands of titles, so categories and matches are
/// worked out off the main actor.
@MainActor
@Observable
private final class LiveOnDemandModel {
    enum Kind: String, CaseIterable { case movies = "Movies", series = "Series" }

    var kind: Kind = .movies
    var category: String?
    private(set) var movies: [LiveVodMovie] = []
    private(set) var series: [LiveVodSeries] = []
    private(set) var categories: [String] = []

    func update(_ library: LiveVodLibrary, query: String) async {
        let kind = kind, category = category, needle = LiveTVText.fold(query.trimmingCharacters(in: .whitespaces))
        let found = await Task.detached(priority: .userInitiated) { () -> ([LiveVodMovie], [LiveVodSeries], [String]) in
            if kind == .movies {
                let pool = needle.isEmpty ? library.movies(inCategory: category) : library.movies.filter { LiveTVText.fold($0.title).contains(needle) }
                return (pool, [], library.movieCategories)
            }
            let pool = needle.isEmpty ? library.series(inCategory: category) : library.series.filter { LiveTVText.fold($0.title).contains(needle) }
            return ([], pool, library.seriesCategories)
        }.value
        guard !Task.isCancelled else { return }
        (movies, series, categories) = found
    }
}

struct LiveOnDemandView: View {
    @State private var live = LiveTVStore.shared
    @State private var store = LiveVodStore.shared
    @State private var model = LiveOnDemandModel()
    @State private var playlistID: String?
    @State private var search = ""

    private var sources: [LivePlaylist] { live.playlists.filter { $0.isOn && ($0.kind == .xtream || ($0.titleCount ?? 0) > 0) } }
    private var source: LivePlaylist? { sources.first { $0.id == playlistID } ?? sources.first }
    private var library: LiveVodLibrary? { source.flatMap { store.library(for: $0.id) } }

    private struct Query: Hashable { var source: String?; var fetched: Date?; var count: Int; var kind: String; var category: String?; var search: String }
    private var query: Query {
        Query(source: source?.id, fetched: library?.fetchedAt, count: (library?.movies.count ?? 0) + (library?.series.count ?? 0),
              kind: model.kind.rawValue, category: model.category, search: search)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("Kind", selection: $model.kind) {
                    ForEach(LiveOnDemandModel.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: model.kind) { model.category = nil }

                if search.isEmpty, !model.categories.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            Chip(title: "All", isSelected: model.category == nil) { model.category = nil }
                            ForEach(model.categories, id: \.self) { name in
                                Chip(title: name, isSelected: model.category == name) { model.category = name }
                            }
                        }
                    }
                    .frame(height: 44)
                    .scrollClipDisabled()
                }

                if model.movies.isEmpty, model.series.isEmpty {
                    status
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 18) {
                        ForEach(model.movies) { movie in
                            NavigationLink { LiveVodMovieView(movie: movie) } label: {
                                LiveVodPoster(title: movie.title, year: movie.year, poster: movie.posterURL)
                            }
                            .buttonStyle(.pressScale)
                        }
                        ForEach(model.series) { series in
                            NavigationLink { LiveVodSeriesView(series: series) } label: {
                                LiveVodPoster(title: series.title, year: series.year, poster: series.posterURL)
                            }
                            .buttonStyle(.pressScale)
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, 12)
        }
        .harborBackground()
        .navigationTitle("On demand")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search films and series")
        .autocorrectionDisabled()
        .toolbar {
            if sources.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Playlist", selection: Binding(get: { source?.id }, set: { playlistID = $0; model.category = nil })) {
                            ForEach(sources) { Text($0.name).tag(String?.some($0.id)) }
                        }
                    } label: { Label("Playlist", systemImage: "list.bullet.rectangle") }
                }
            }
        }
        .task(id: source?.id) { if let source { await store.load(source) } }
        .refreshable { if let source { await store.load(source, force: true) } }
        .task(id: query) {
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            await model.update(library ?? LiveVodLibrary(), query: search)
        }
    }

    @ViewBuilder
    private var status: some View {
        Group {
            if source == nil {
                ContentUnavailableView("Nothing on demand", systemImage: "film.stack", description: Text("None of your playlists has films or series."))
            } else if case .failed(let message) = store.state(of: source?.id ?? "") {
                ContentUnavailableView("Couldn't load the library", systemImage: "exclamationmark.triangle", description: Text(message + " Pull down to try again."))
            } else if library == nil {
                ProgressView("Loading films and series\u{2026}")
            } else {
                ContentUnavailableView(search.isEmpty ? "Nothing here" : "No matches", systemImage: "film.stack")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 70)
    }
}

private struct LiveVodPoster: View {
    let title: String
    let year: Int?
    let poster: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LiveVodArt(title: title, url: poster).aspectRatio(2 / 3, contentMode: .fit)
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, year.map(String.init)].compactMap { $0 }.joined(separator: ", "))
    }
}

private struct LiveVodArt: View {
    let title: String
    let url: URL?

    var body: some View {
        Color.surface
            .overlay {
                RemoteImage(url: url, maxPoints: 260) {
                    Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }
}

/// Poster, facts and plot above the buttons or the episodes.
private struct LiveVodHeader: View {
    let title: String
    let poster: URL?
    let facts: [String]
    let plot: String?
    let cast: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 16) {
                LiveVodArt(title: title, url: poster).frame(width: 124, height: 186)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.display(28, weight: .medium)).foregroundStyle(Color.ink).lineLimit(4).minimumScaleFactor(0.7)
                    Text(facts.joined(separator: " \u{00B7} ")).font(.footnote).foregroundStyle(Color.inkMuted)
                }
            }
            if let plot { Text(plot).font(.body).foregroundStyle(Color.inkMuted) }
            if let cast { Text("With \(cast)").font(.footnote).foregroundStyle(Color.inkSubtle).lineLimit(3) }
        }
    }
}

private struct LiveVodMovieView: View {
    let movie: LiveVodMovie
    @State private var detail: LiveVodMovieDetail?
    @State private var failed = false

    private var facts: [String] {
        var parts: [String] = []
        if let year = movie.year { parts.append(String(year)) }
        if let seconds = detail?.durationSeconds { parts.append("\(max(1, seconds / 60)) min") }
        if let rating = detail?.rating ?? movie.rating { parts.append("\u{2605} " + rating.formatted(.number.precision(.fractionLength(1)))) }
        if let genre = detail?.genre ?? movie.category { parts.append(genre) }
        return parts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LiveVodHeader(title: movie.title, poster: movie.posterURL, facts: facts, plot: detail?.plot, cast: detail?.cast)
                Button {
                    if let request = LiveVodStore.shared.request(for: movie) { PlayerPresenter.shared.play(request) } else { failed = true }
                } label: {
                    Label(LiveVodStore.shared.positions[movie.id] == nil ? "Play" : "Resume", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryPillStyle(tint: .accent, foreground: .onAccent))
                if failed { Text("This title has no playable address.").font(.footnote).foregroundStyle(Color.danger) }
            }
            .padding(Spacing.page)
        }
        .harborBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task { detail = try? await LiveVodStore.shared.detail(for: movie) }
    }
}

private struct LiveVodSeriesView: View {
    let series: LiveVodSeries
    @State private var episodes: [LiveVodEpisode]?
    @State private var error: String?
    @State private var season: Int?

    private var seasons: [Int] { Set((episodes ?? []).map(\.season)).sorted() }
    private var facts: [String] {
        [series.year.map(String.init), series.rating.map { "\u{2605} " + $0.formatted(.number.precision(.fractionLength(1))) }, series.genre].compactMap { $0 }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                LiveVodHeader(title: series.title, poster: series.posterURL, facts: facts, plot: series.plot, cast: series.cast)
                if seasons.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(seasons, id: \.self) { number in
                                Chip(title: "Season \(number)", isSelected: season == number) { season = number }
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
                if let error {
                    ContentUnavailableView("Couldn't load the episodes", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if let episodes {
                    ForEach(episodes.filter { season == nil || $0.season == season }) { episode in
                        Button {
                            if let request = LiveVodStore.shared.request(for: episode, in: series, episodes: episodes) {
                                PlayerPresenter.shared.play(request)
                            }
                        } label: { row(episode) }
                        .buttonStyle(.plain)
                        Divider().overlay(Color.edgeSoft)
                    }
                    if episodes.isEmpty { Text("The provider lists this series without episodes.").foregroundStyle(Color.inkMuted) }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                }
            }
            .padding(Spacing.page)
        }
        .harborBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let all = try await LiveVodStore.shared.episodes(for: series)
                episodes = all
                season = all.map(\.season).min()
            } catch is CancellationError {
            } catch { self.error = LiveTVError.wrap(error).errorDescription }
        }
    }

    private func row(_ episode: LiveVodEpisode) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(episode.episode). \(episode.title)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2)
                if let plot = episode.plot { Text(plot).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(2) }
                if let seconds = episode.durationSeconds { Text("\(max(1, seconds / 60)) min").font(.footnote).foregroundStyle(Color.inkSubtle) }
            }
            Spacer(minLength: 8)
            Image(systemName: "play.fill").foregroundStyle(Color.inkMuted).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
