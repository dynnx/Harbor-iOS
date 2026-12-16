import Foundation
import Observation

/// Drives the search tab: debounced fan-out over every searchable catalog, recents and the trending grid.
@MainActor
@Observable
final class SearchModel {
    struct ResultGroup: Identifiable {
        let ref: CatalogRef
        let order: Int
        var items: [MetaItem]
        var id: String { ref.id }
        var title: String {
            ref.addon.manifest.id == "com.linvo.cinemeta" ? ref.title : "\(ref.title) · \(ref.addon.manifest.name)"
        }
    }

    enum Phase: Equatable {
        case idle                 // nothing typed (or too short)
        case searching            // waiting for the first answer
        case partial              // some addons answered, others still pending
        case finished             // every addon answered
        case failed(String)       // every addon failed
        case noSources            // no installed addon supports search
    }

    static let minimumLength = 2
    private static let debounce: Duration = .milliseconds(350)
    private static let recentsKey = "search.recents"
    private static let maxRecents = 12

    private(set) var phase: Phase = .idle
    private(set) var groups: [ResultGroup] = []
    /// The query the current `groups` belong to (trimmed).
    private(set) var activeQuery = ""
    private(set) var recents: [String] = ProfileSpace.current.defaults.stringArray(forKey: recentsKey) ?? []

    private(set) var trending: [MetaItem] = []
    private(set) var trendingState: TrendingState = .loading
    enum TrendingState { case loading, loaded, failed }

    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pendingQuery = ""

    var hasResults: Bool { groups.contains { !$0.items.isEmpty } }

    // MARK: Searching

    /// Call on every keystroke. Cancels whatever is in flight and searches after a short pause.
    func queryChanged(_ raw: String, immediately: Bool = false, force: Bool = false) {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !force {
            if query == pendingQuery {
                // Already scheduled or running for this exact text; only skip the debounce if asked to.
                let started = activeQuery == query && phase != .idle
                if !immediately || started { return }
            } else if query == activeQuery, phase == .finished {
                // Typed ahead and came back: the results on screen are already right.
                searchTask?.cancel()
                generation += 1
                pendingQuery = query
                return
            }
        }
        searchTask?.cancel()
        generation += 1
        pendingQuery = query
        guard query.count >= Self.minimumLength else {
            activeQuery = ""; groups = []; phase = .idle
            return
        }
        let token = generation
        // Keep the previous results on screen until the debounce fires; avoids flicker while typing.
        searchTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: Self.debounce) }
            guard !Task.isCancelled, let self else { return }
            await self.run(query, token: token)
        }
    }

    func retry() { queryChanged(activeQuery, immediately: true, force: true) }

    private func run(_ query: String, token: Int) async {
        let refs = AddonStore.shared.searchCatalogs()
        activeQuery = query
        groups = []
        guard !refs.isEmpty else { phase = .noSources; return }
        phase = .searching

        var failures: [String] = []
        var answered = 0
        await withTaskGroup(of: (Int, Result<[MetaItem], Error>).self) { group in
            for (index, ref) in refs.enumerated() {
                group.addTask {
                    do { return (index, .success(try await AddonStore.shared.catalog(ref, search: query))) }
                    catch { return (index, .failure(error)) }
                }
            }
            for await (index, result) in group {
                // A newer query has taken over: drop everything from this one.
                guard !Task.isCancelled, token == generation else { group.cancelAll(); return }
                answered += 1
                switch result {
                case .success(let items):
                    let unique = Self.deduplicated(items)
                    if !unique.isEmpty {
                        let entry = ResultGroup(ref: refs[index], order: index, items: unique)
                        let at = groups.firstIndex { $0.order > index } ?? groups.endIndex
                        groups.insert(entry, at: at)
                    }
                case .failure(let error):
                    if !(error is CancellationError) { failures.append(error.localizedDescription) }
                }
                if answered < refs.count { phase = groups.isEmpty ? .searching : .partial }
            }
        }
        guard !Task.isCancelled, token == generation else { return }
        if groups.isEmpty, failures.count == refs.count, let first = failures.first {
            phase = .failed(first)
        } else {
            phase = .finished
        }
    }

    private static func deduplicated(_ items: [MetaItem]) -> [MetaItem] {
        var seen = Set<String>()
        return items.filter { !$0.id.isEmpty && !$0.name.isEmpty && seen.insert($0.id).inserted }
    }

    // MARK: Top result

    /// Best match for the hero card: exact, then prefix, then word-prefix title match, Cinemeta first.
    var topResult: MetaItem? {
        guard !groups.isEmpty else { return nil }
        let needle = Self.fold(activeQuery)
        let cinemeta = groups.filter { $0.ref.addon.manifest.id == "com.linvo.cinemeta" }
        // Wait for Cinemeta before crowning another addon's result, so the hero doesn't swap mid-search.
        let cinemetaPending = cinemeta.isEmpty && phase != .finished
            && AddonStore.shared.searchCatalogs().contains { $0.addon.manifest.id == "com.linvo.cinemeta" }
        if cinemetaPending { return nil }

        func best(in pool: [ResultGroup]) -> (item: MetaItem, score: Int)? {
            var winner: (item: MetaItem, score: Int)?
            for group in pool {
                for (position, item) in group.items.prefix(12).enumerated() {
                    let score = Self.matchScore(Self.fold(item.name), needle) * 100 - position
                    if winner == nil || score > winner!.score { winner = (item, score) }
                }
            }
            return winner
        }
        let primary = best(in: cinemeta)
        if let primary, primary.score > 0 { return primary.item }
        if let other = best(in: groups.filter { $0.ref.addon.manifest.id != "com.linvo.cinemeta" }), other.score >= 200 {
            return other.item
        }
        return primary?.item ?? groups.first?.items.first
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
    }

    private static func matchScore(_ name: String, _ needle: String) -> Int {
        if name == needle { return 4 }
        if name.hasPrefix("the ") && name.dropFirst(4) == needle { return 4 }
        if name.hasPrefix(needle) { return 3 }
        if name.split(separator: " ").contains(where: { $0.hasPrefix(needle) }) || name.contains(" " + needle) { return 2 }
        if name.contains(needle) { return 1 }
        return 0
    }

    // MARK: Recents

    func saveRecent(_ raw: String) {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= Self.minimumLength else { return }
        var list = recents.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        list.insert(query, at: 0)
        recents = Array(list.prefix(Self.maxRecents))
        ProfileSpace.current.defaults.set(recents, forKey: Self.recentsKey)
    }

    func removeRecent(_ query: String) {
        recents.removeAll { $0 == query }
        ProfileSpace.current.defaults.set(recents, forKey: Self.recentsKey)
    }

    func clearRecents() {
        recents = []
        ProfileSpace.current.defaults.removeObject(forKey: Self.recentsKey)
    }

    // MARK: Trending

    func loadTrendingIfNeeded() async {
        guard trending.isEmpty else { return }
        await loadTrending()
    }

    func loadTrending() async {
        trendingState = .loading
        var items: [MetaItem] = []
        if TMDB.isEnabled {
            items = await TMDB.list("/trending/all/week")
        }
        if items.isEmpty {
            async let movies = try? AddonStore.shared.cinemetaCatalog(type: "movie")
            async let series = try? AddonStore.shared.cinemetaCatalog(type: "series")
            let (m, s) = (await movies ?? [], await series ?? [])
            for i in 0..<max(m.count, s.count) {
                if i < m.count { items.append(m[i]) }
                if i < s.count { items.append(s[i]) }
            }
        }
        guard !Task.isCancelled else { return }
        trending = Array(Self.deduplicated(items).prefix(30))
        trendingState = trending.isEmpty ? .failed : .loaded
    }
}
