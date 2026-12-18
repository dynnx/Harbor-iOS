import Foundation

/// What a Simkl account holds, turned into library entries.
/// Titles the library already has keep the id they are under, so nothing shows up twice.
struct SimklPull {
    var entries: [LibraryEntry] = []
    var upNext: [(meta: MetaItem, next: WatchProgress)] = []

    /// `data` is the answer of `/sync/all-items`. `known` names the id a title is kept under already: the first of the candidates that is.
    init(_ data: [String: Any], history: Bool, watchlist: Bool, known: ([String]) -> String?) {
        var found: [String: LibraryEntry] = [:], order: [String] = []

        func add(_ row: [String: Any], _ node: String, isMovie: Bool, isAnime: Bool) {
            guard let item = row[node] as? [String: Any], let name = (item["title"] as? String)?.nilIfEmpty,
                  let key = Self.identify(item["ids"] as? [String: Any] ?? [:], isMovie: isMovie, isAnime: isAnime, known: known) else { return }
            let status = row["status"] as? String ?? ""
            let when = TrackerHTTP.date(row["last_watched_at"])
            var e = found[key.id] ?? LibraryEntry(id: key.id, type: isMovie ? "movie" : "series", name: name,
                                                  poster: (item["poster"] as? String)?.nilIfEmpty.map { "https://simkl.in/posters/\($0)_m.jpg" },
                                                  addedAt: .distantPast, isAnime: isAnime)
            var useful = false
            if watchlist, status == "plantowatch" {
                e.inWatchlist = true
                e.addedAt = TrackerHTTP.date(row["added_to_watchlist_at"]) ?? Date()
                useful = true
            }
            if history {
                if isMovie {
                    if status == "completed" || (when != nil && status != "plantowatch") { e.watched.insert(e.id); useful = true }
                } else if key.numbersEpisodes {
                    let seen = Self.episodes(row, id: e.id, flat: key.isFlat)
                    if !seen.isEmpty { e.watched.formUnion(seen); useful = true }
                }
                if useful, let when { e.lastWatched = max(e.lastWatched ?? .distantPast, when) }
            }
            guard useful else { return }
            if found[e.id] == nil { order.append(e.id) }
            found[e.id] = e

            if history, status == "watching", !isMovie, key.numbersEpisodes, let when, let next = Self.episode(row["next_to_watch"] as? String) {
                let video = key.isFlat ? "\(e.id):\(next.number)" : "\(e.id):\(next.season):\(next.number)"
                upNext.append((e.meta, WatchProgress(videoId: video, position: 0, duration: 0, season: next.season, episode: next.number,
                                                     updatedAt: when, upNext: true)))
            }
        }

        for row in data["movies"] as? [[String: Any]] ?? [] { add(row, "movie", isMovie: true, isAnime: false) }
        for row in data["shows"] as? [[String: Any]] ?? [] { add(row, "show", isMovie: false, isAnime: false) }
        for row in data["anime"] as? [[String: Any]] ?? [] {
            add(row, "show", isMovie: (row["anime_type"] as? String) == "movie", isAnime: true)
        }
        entries = order.compactMap { found[$0] }.map { e in
            var e = e
            if e.addedAt == .distantPast { e.addedAt = e.lastWatched ?? Date() }
            return e
        }
    }

    private struct Key {
        var id: String
        /// Episode ids are "<id>:<number>", without a season: anime catalogs list each season as its own title.
        var isFlat = false
        /// False when Simkl's episode numbers would land on the wrong episodes of this id.
        var numbersEpisodes = true
    }

    private static func identify(_ ids: [String: Any], isMovie: Bool, isAnime: Bool, known: ([String]) -> String?) -> Key? {
        func number(_ name: String) -> Int? { ((ids[name] as? Int) ?? (ids[name] as? String).flatMap { Int($0) }).flatMap { $0 > 0 ? $0 : nil } }
        let imdb = (ids["imdb"] as? String).flatMap { TrackerTarget.isImdb($0) ? $0 : nil }
        let tmdb = number("tmdb")
        let catalog = [imdb].compactMap { $0 } + (tmdb.map { ["tmdb:\($0)", "tmdb:movie:\($0)", "tmdb:tv:\($0)"] } ?? [])
        if isAnime {
            let own = ["kitsu", "mal", "anilist", "anidb"].compactMap { name in number(name).map { "\(name):\($0)" } }
            if let id = known(own) { return Key(id: id, isFlat: true) }
            // A later season under the whole show's id would mark the wrong episodes, so only films and the watchlist use it.
            if let id = known(catalog) { return Key(id: id, numbersEpisodes: isMovie) }
            if isMovie, let imdb { return Key(id: imdb) }
            if let id = own.first { return Key(id: id, isFlat: true) }
            return catalog.first.map { Key(id: $0, numbersEpisodes: isMovie) }
        }
        return (known(catalog) ?? catalog.first).map { Key(id: $0) }
    }

    private static func episodes(_ row: [String: Any], id: String, flat: Bool) -> Set<String> {
        var out = Set<String>()
        for season in row["seasons"] as? [[String: Any]] ?? [] {
            guard let s = season["number"] as? Int else { continue }
            for e in season["episodes"] as? [[String: Any]] ?? [] {
                guard let n = e["number"] as? Int else { continue }
                if flat { if s == 1 { out.insert("\(id):\(n)") } } else { out.insert("\(id):\(s):\(n)") }
            }
        }
        return out
    }

    /// "S02E05", or "E5" for anime.
    static func episode(_ text: String?) -> (season: Int, number: Int)? {
        guard let text = text?.uppercased(), let at = text.lastIndex(of: "E"), let n = Int(text[text.index(after: at)...]), n > 0 else { return nil }
        let head = text[..<at]
        if head.isEmpty { return (1, n) }
        guard head.first == "S", let s = Int(head.dropFirst()), s > 0 else { return nil }
        return (s, n)
    }
}
