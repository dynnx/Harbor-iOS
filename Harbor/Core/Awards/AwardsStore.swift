import Foundation
import Observation

// Port of desktop's bundled award tables (src/data/awards.json, src/lib/awards-catalog.ts,
// src/lib/awards-history.ts and src/lib/anime-awards.ts). Everything here is read from JSON shipped in
// the app bundle (Harbor/Resources/Awards); nothing is fetched.

// MARK: - Models

struct AwardCategoryDef: Codable, Hashable, Identifiable {
    var key: String
    var name: String
    var id: String { key }
}

/// One ceremony from desktop's AWARD_CATALOG ("oscar", "emmy", …).
struct AwardCeremony: Codable, Hashable, Identifiable {
    var type: String
    var title: String
    var shorthand: String
    var tagline: String
    var description: String
    var founded: Int
    var categories: [AwardCategoryDef]
    var id: String { type }
}

/// A winner or nominee row of a category in one year.
struct AwardNominee: Hashable, Identifiable {
    var ceremony: String
    var categoryKey: String
    var categoryName: String
    var year: Int
    var title: String
    var recipients: [String]
    var imdb: String?
    var won: Bool
    var index: Int

    var id: String { "\(ceremony)|\(categoryKey)|\(year)|\(index)" }

    /// Desktop decides movie vs series from the category name (award-page.ts `isSeries`); ceremonies that
    /// are television-only count as series whatever the category is called.
    var isSeries: Bool {
        if ceremony == "emmy" || ceremony == "bafta_tv" { return true }
        if ceremony == "baeksang", categoryKey == "best_drama" { return true }
        let n = categoryName.lowercased()
        return n.range(of: #"\bseries\b|television|\btv\b"#, options: .regularExpression) != nil
    }

    /// Poster that opens the normal detail page. Nil when the table has no IMDb id for the work.
    var meta: MetaItem? {
        guard let imdb, imdb.hasPrefix("tt") else { return nil }
        // Same artwork desktop falls back to (award-page.ts `metaFromImdb`).
        var m = MetaItem(id: imdb, type: isSeries ? "series" : "movie", name: title,
                         poster: "https://images.metahub.space/poster/small/\(imdb)/img",
                         background: "https://images.metahub.space/background/medium/\(imdb)/img",
                         releaseInfo: String(year))
        m.imdbId = imdb
        return m
    }
}

struct AwardYearCategory: Hashable, Identifiable {
    var category: AwardCategoryDef
    var winners: [AwardNominee]
    var nominees: [AwardNominee]
    var id: String { category.key }
    var all: [AwardNominee] { winners + nominees }
}

/// Wins and nominations of one title at one ceremony (the detail-page laurels).
struct AwardTally: Hashable, Identifiable {
    var type: String
    var wins: Int
    var nominations: Int
    var id: String { type }
}

struct AnimeAwardWinner: Codable, Hashable {
    var year: Int
    var title: String
}

struct AnimeAwardCategory: Codable, Hashable, Identifiable {
    var key: String
    var name: String
    var winners: [AnimeAwardWinner]
    var id: String { key }
}

/// Crunchyroll Anime Awards, TAAF, Japan Media Arts Festival, r/anime Awards, Animation Kobe.
struct AnimeAwardSource: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var shortName: String
    var prestige: Int
    var aotyKeys: [String]
    var categories: [AnimeAwardCategory]
}

struct AnimeAwardWin: Hashable, Identifiable {
    var source: String
    var year: Int
    var categoryKey: String
    var categoryName: String
    var title: String
    var isAOTY: Bool
    var id: String { "\(source)|\(categoryKey)|\(year)|\(title)" }
}

// MARK: - Text keys (ports of normTitle / awardFranchiseKey)

enum AwardText {
    /// awards-history.ts `normTitle`: NFKD, strip diacritics, lowercase, non-alphanumerics to single spaces.
    static func norm(_ s: String) -> String {
        let folded = s.decomposedStringWithCompatibilityMapping
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var out = String.UnicodeScalarView()
        var gap = false
        for u in folded.unicodeScalars {
            let ok = (u.value >= 97 && u.value <= 122) || (u.value >= 48 && u.value <= 57)
            if ok {
                if gap, !out.isEmpty { out.append(" ") }
                gap = false
                out.append(u)
            } else {
                gap = true
            }
        }
        return String(out)
    }

    private static func rx(_ p: String, _ o: NSRegularExpression.Options = [.caseInsensitive]) -> NSRegularExpression {
        // Patterns are literals from desktop; a failure here is a programming error.
        try! NSRegularExpression(pattern: p, options: o)
    }

    /// providers/jikan.ts FRANCHISE_STRIP_RX.
    private static let franchiseStrip: [NSRegularExpression] = [
        rx(#"\s*[-:(]?\s*(?:1st|2nd|3rd|4th|5th|6th|7th|8th|9th|10th|11th|12th|First|Second|Third|Fourth|Fifth|Sixth|Seventh|Eighth|Ninth|Tenth|Final|Last)\s+(?:Season|Cour|Part|Chapter)\b.*$"#),
        rx(#"\s*[-:(]?\s*Season\s+\d+\b.*$"#),
        rx(#"\s*[-:(]?\s*S\d+(?:\s|\)|:|$).*"#),
        rx(#"\s*[-:(]?\s*(?:Part|Cour|Chapter)\s+\d+\b.*$"#),
        rx(#"\s*[-:(]?\s*(?:II|III|IV|V|VI|VII|VIII|IX|X)\b[)\s:-]*$"#),
        rx(#"\s+[-:(]*\s*(?:19|20)\d{2}[)\s:]*$"#, []),
    ]
    private static let trailingJunk = rx(#"[\s°'."’˚_:-]+$"#, [])
    private static let sequelNumber = rx(#"(?<!\S)(\d{1,2})$"#, [])
    private static let headTail = rx(#"[\s:.\-]+$"#, [])
    private static let headStop = rx(#"\b(?:No|Vol|Ver|Chapter|Part|Cour|Ep|Episode)\.?$"#)

    private static func replace(_ s: String, _ r: NSRegularExpression, _ with: String = "") -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
    }

    static func stripFranchiseSuffix(_ name: String) -> String {
        var t = name
        for r in franchiseStrip { t = replace(t, r) }
        return replace(t, trailingJunk).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// anime-awards.ts `stripAwardSequelNumber`.
    static func stripSequelNumber(_ base: String) -> String {
        let ns = base as NSString
        guard let m = sequelNumber.firstMatch(in: base, range: NSRange(location: 0, length: ns.length)),
              let n = Int(ns.substring(with: m.range(at: 1))), n >= 2, n <= 20 else { return base }
        let head = replace(ns.substring(to: m.range.location), headTail)
        guard head.range(of: "[A-Za-z]", options: .regularExpression) != nil else { return base }
        if headStop.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)) != nil { return base }
        return head
    }

    static func franchiseKey(_ title: String) -> String {
        stripFranchiseSuffix(stripSequelNumber(stripFranchiseSuffix(title))).lowercased()
    }

    /// use-crunchyroll-award-metas.ts `awardQuery`: the display/search form of a winner title.
    static func animeDisplayTitle(_ title: String) -> String {
        let q = stripSequelNumber(stripFranchiseSuffix(title)).trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? title : q
    }
}

// MARK: - Presentation strings (ports of hero-awards.tsx / award-logo.tsx)

enum AwardLabels {
    /// award-logo.tsx `laurelColorFor`, as 0xRRGGBB.
    static func laurelHex(_ type: String) -> UInt32 {
        switch type {
        case "bafta", "bafta_tv": 0xCA9200
        case "annie": 0xE0A93E
        case "spirit": 0x3E8ED0
        case "saturn": 0x9AA5B1
        case "cesar", "baeksang": 0xC9A227
        case "goya": 0x8C6A3F
        case "blue_dragon": 0x3E7BD0
        case "bifa": 0xB8B8B8
        case "critics_choice": 0xCE8819
        case "sag": 0xB08D57
        case "cannes", "venice": 0xDAA520
        case "berlin": 0xBFBFBF
        default: 0xD4AF37
        }
    }

    /// hero-awards.tsx `awardNoun`.
    static func noun(_ type: String, _ n: Int, shorthand: String?) -> String {
        let s = n == 1 ? "" : "s"
        switch type {
        case "oscar": return "Oscar\(s)"
        case "emmy": return "Emmy\(s)"
        case "bafta": return "BAFTA\(s)"
        case "golden_globe": return "Golden Globe\(s)"
        case "sag": return "SAG Award\(s)"
        case "critics_choice": return "Critics' Choice Award\(s)"
        case "cannes": return "Cannes Award\(s)"
        case "venice": return "Venice Award\(s)"
        case "berlin": return "Berlin Award\(s)"
        default: return shorthand.map { "\($0) Award\(s)" } ?? "Award\(s)"
        }
    }

    /// hero-awards.tsx `headlineFor`.
    static func headline(_ type: String, shorthand: String?) -> String {
        switch type {
        case "oscar": "Academy Award"
        case "emmy": "Primetime Emmy"
        case "bafta": "BAFTA"
        case "golden_globe": "Golden Globe"
        case "sag": "SAG Award"
        case "cannes": "Cannes"
        case "venice": "Venice"
        case "berlin": "Berlin"
        case "critics_choice": "Critics' Choice"
        default: shorthand ?? "Award"
        }
    }

    /// The line desktop shows beside the laurel: "2 Oscars · 5 nominations" / "3 Oscar nominations".
    static func line(_ t: AwardTally, shorthand: String?) -> String {
        let noms = t.nominations == 1 ? "nomination" : "nominations"
        if t.wins > 0 {
            let win = "\(t.wins) \(noun(t.type, t.wins, shorthand: shorthand))"
            return t.nominations > 0 ? "\(win) · \(t.nominations) \(noms)" : win
        }
        return "\(t.nominations) \(noun(t.type, t.nominations, shorthand: shorthand)) \(noms)"
    }
}

// MARK: - Store

@Observable
@MainActor
final class AwardsStore {
    static let shared = AwardsStore()

    private(set) var isLoaded = false
    private(set) var loadFailed = false
    private(set) var ceremonies: [AwardCeremony] = []
    private(set) var animeSources: [AnimeAwardSource] = []

    fileprivate struct RawEntry: Decodable {
        var year: Int
        var title: String?
        var recipients: [String]
        var won: Bool?
        var imdb: String?

        enum CodingKeys: String, CodingKey { case year, title, recipients, won, imdb }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            year = (try? c.decode(Int.self, forKey: .year)) ?? 0
            title = try? c.decode(String.self, forKey: .title)
            recipients = (try? c.decode([String].self, forKey: .recipients)) ?? []
            won = try? c.decode(Bool.self, forKey: .won)
            imdb = try? c.decode(String.self, forKey: .imdb)
        }
    }
    fileprivate struct RawCategory: Decodable {
        var name: String
        var entries: [RawEntry]
    }
    fileprivate struct AnimeFile: Decodable {
        var sources: [AnimeAwardSource]
        var ids: [String: String]
    }
    fileprivate struct Hit {
        var type: String
        var categoryKey: String
        var year: Int
        var won: Bool
    }
    fileprivate struct Loaded {
        var ceremonies: [AwardCeremony] = []
        var table: [String: [String: RawCategory]] = [:]
        var byImdb: [String: [Hit]] = [:]
        var byTitle: [String: [Hit]] = [:]
        var anime: [AnimeAwardSource] = []
        var animeIds: [String: String] = [:]
        var animeIndex: [String: [AnimeAwardWin]] = [:]
    }

    @ObservationIgnored private var data = Loaded()
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    private init() {}

    /// Parses the bundled tables once, off the main thread. Safe to call from every view that needs them.
    func ensureLoaded() async {
        if isLoaded { return }
        if let loadTask { await loadTask.value; return }
        let task = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { Self.read() }.value
            guard let self else { return }
            if let loaded {
                self.data = loaded
                self.ceremonies = loaded.ceremonies.filter { loaded.table[$0.type] != nil }
                self.animeSources = loaded.anime
                self.isLoaded = true
            } else {
                self.loadFailed = true
            }
        }
        loadTask = task
        await task.value
        if !isLoaded { loadTask = nil }
    }

    private nonisolated static func resource(_ name: String) -> Data? {
        let url = Bundle.main.url(forResource: name, withExtension: "json")
            ?? Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Awards")
        return url.flatMap { try? Data(contentsOf: $0) }
    }

    private nonisolated static func read() -> Loaded? {
        let dec = JSONDecoder()
        guard let catalogData = resource("awards-catalog"),
              let catalog = try? dec.decode([AwardCeremony].self, from: catalogData),
              let tableData = resource("awards"),
              let table = try? dec.decode([String: [String: RawCategory]].self, from: tableData) else { return nil }
        var out = Loaded()
        out.ceremonies = catalog
        out.table = table
        for (type, cats) in table {
            for (key, cat) in cats {
                for e in cat.entries {
                    guard let title = e.title, !title.isEmpty else { continue }
                    let hit = Hit(type: type, categoryKey: key, year: e.year, won: e.won != false)
                    if let imdb = e.imdb, !imdb.isEmpty { out.byImdb[imdb, default: []].append(hit) }
                    out.byTitle[AwardText.norm(title), default: []].append(hit)
                }
            }
        }
        if let animeData = resource("anime-awards"), let anime = try? dec.decode(AnimeFile.self, from: animeData) {
            out.anime = anime.sources
            out.animeIds = anime.ids
            let prestige = Dictionary(uniqueKeysWithValues: anime.sources.map { ($0.id, $0.prestige) })
            for s in anime.sources {
                let aoty = Set(s.aotyKeys)
                for c in s.categories {
                    for w in c.winners {
                        out.animeIndex[AwardText.franchiseKey(w.title), default: []].append(
                            AnimeAwardWin(source: s.id, year: w.year, categoryKey: c.key, categoryName: c.name,
                                          title: w.title, isAOTY: aoty.contains(c.key)))
                    }
                }
            }
            // anime-awards.ts `compareWinsForBadge`.
            for k in out.animeIndex.keys {
                out.animeIndex[k]?.sort { a, b in
                    if a.isAOTY != b.isAOTY { return a.isAOTY }
                    if a.year != b.year { return a.year > b.year }
                    return (prestige[a.source] ?? 0) > (prestige[b.source] ?? 0)
                }
            }
        }
        return out
    }

    // MARK: Ceremonies

    func ceremony(_ type: String) -> AwardCeremony? { ceremonies.first { $0.type == type } }

    /// Years that have at least one entry in the ceremony's catalog categories, newest first.
    func years(for type: String) -> [Int] {
        guard let c = ceremony(type), let bucket = data.table[type] else { return [] }
        var set = Set<Int>()
        for cat in c.categories {
            for e in bucket[cat.key]?.entries ?? [] { set.insert(e.year) }
        }
        return set.sorted(by: >)
    }

    /// Categories of one ceremony year in catalog order, winners first then nominees.
    func categories(for type: String, year: Int) -> [AwardYearCategory] {
        guard let c = ceremony(type), let bucket = data.table[type] else { return [] }
        var out: [AwardYearCategory] = []
        for cat in c.categories {
            guard let raw = bucket[cat.key] else { continue }
            var winners: [AwardNominee] = [], nominees: [AwardNominee] = []
            for (i, e) in raw.entries.enumerated() where e.year == year {
                // awards-history.ts: an entry with no work title falls back to its first recipient.
                let title = e.title?.nilIfEmpty ?? e.recipients.first ?? ""
                guard !title.isEmpty else { continue }
                let n = AwardNominee(ceremony: type, categoryKey: cat.key, categoryName: cat.name, year: year,
                                     title: title, recipients: e.recipients, imdb: e.imdb, won: e.won != false, index: i)
                if n.won { winners.append(n) } else { nominees.append(n) }
            }
            if !winners.isEmpty || !nominees.isEmpty {
                out.append(AwardYearCategory(category: cat, winners: winners, nominees: nominees))
            }
        }
        return out
    }

    /// Winners of the top film prizes, newest first.
    func recentWinners(limit: Int = 60) -> [MetaItem] {
        let prizes = [("oscar", "best_picture"), ("oscar", "best_director"), ("oscar", "best_international_feature"), ("oscar", "best_animated_feature"),
                      ("bafta", "best_film"), ("bafta", "best_director"), ("cannes", "palme_dor"), ("golden_globe", "best_picture_drama"),
                      ("golden_globe", "best_picture_musical_comedy"), ("critics_choice", "best_picture"), ("venice", "golden_lion")]
        var found: [MetaItem] = [], seen = Set<String>()
        for (type, category) in prizes {
            for e in data.table[type]?[category]?.entries ?? [] where e.won != false {
                guard let imdb = e.imdb, imdb.hasPrefix("tt"), let title = e.title?.nilIfEmpty, seen.insert(imdb).inserted else { continue }
                found.append(MetaItem(id: imdb, type: "movie", name: title, poster: "https://images.metahub.space/poster/medium/\(imdb)/img",
                                      background: "https://images.metahub.space/background/medium/\(imdb)/img", releaseInfo: String(e.year)))
            }
        }
        return Array(found.enumerated().sorted {
            let a = $0.element.yearInt ?? 0, b = $1.element.yearInt ?? 0
            return a != b ? a > b : $0.offset < $1.offset
        }.map(\.element).prefix(limit))
    }

    // MARK: Per-title laurels

    /// Wins and nominations for a title. Matches on the IMDb id; when the table has no row for the id and a
    /// title is given, falls back to desktop's title match (same normalised title, award year within one
    /// year of release).
    func tallies(imdbId: String?, title: String? = nil, year: Int? = nil) -> [AwardTally] {
        var hits: [Hit] = []
        if let imdbId, let found = data.byImdb[imdbId] { hits = found }
        if hits.isEmpty, let title, !title.isEmpty {
            hits = (data.byTitle[AwardText.norm(title)] ?? []).filter { h in
                guard let year else { return true }
                return abs(h.year - year) <= 1
            }
        }
        guard !hits.isEmpty else { return [] }
        // One row per category and year: a title nominated through several people still counts once,
        // and a win outranks a nomination.
        var best: [String: Hit] = [:]
        for h in hits {
            let k = "\(h.type)|\(h.categoryKey)|\(h.year)"
            if let prev = best[k], prev.won || !h.won { continue }
            best[k] = h
        }
        var wins: [String: Int] = [:], noms: [String: Int] = [:]
        for h in best.values {
            if h.won { wins[h.type, default: 0] += 1 } else { noms[h.type, default: 0] += 1 }
        }
        let order = Dictionary(uniqueKeysWithValues: ceremonies.enumerated().map { ($1.type, $0) })
        return Set(wins.keys).union(noms.keys)
            .map { AwardTally(type: $0, wins: wins[$0] ?? 0, nominations: noms[$0] ?? 0) }
            .sorted { a, b in
                if (a.wins > 0) != (b.wins > 0) { return a.wins > 0 }
                let oa = order[a.type] ?? 99, ob = order[b.type] ?? 99
                if oa != ob { return oa < ob }
                return a.wins > b.wins
            }
    }

    // MARK: Anime

    func animeSource(_ id: String) -> AnimeAwardSource? { animeSources.first { $0.id == id } }

    func animeYears(for source: String) -> [Int] {
        guard let s = animeSource(source) else { return [] }
        return Set(s.categories.flatMap { $0.winners.map(\.year) }).sorted(by: >)
    }

    /// Winners of one year; the headline category first, the rest by name (anime-awards.ts ordering).
    func animeWinners(for source: String, year: Int) -> [AnimeAwardWin] {
        guard let s = animeSource(source) else { return [] }
        let aoty = Set(s.aotyKeys)
        return s.categories
            .flatMap { c in
                c.winners.filter { $0.year == year }.map {
                    AnimeAwardWin(source: s.id, year: year, categoryKey: c.key, categoryName: c.name,
                                  title: $0.title, isAOTY: aoty.contains(c.key))
                }
            }
            .sorted { a, b in
                if a.isAOTY != b.isAOTY { return a.isAOTY }
                return a.categoryName.localizedCompare(b.categoryName) == .orderedAscending
            }
    }

    /// Winners of the newest years of every anime award, top prizes first, one card a title.
    func recentAnimeWinners(limit: Int = 40) -> [MetaItem] {
        let wins = animeSources.flatMap { s in animeYears(for: s.id).prefix(4).flatMap { animeWinners(for: s.id, year: $0) } }
        var seen = Set<String>()
        return wins.enumerated().sorted { a, b in
            if a.element.year != b.element.year { return a.element.year > b.element.year }
            if a.element.isAOTY != b.element.isAOTY { return a.element.isAOTY }
            return a.offset < b.offset
        }
        .compactMap { animeMeta(for: $0.element) }.filter { seen.insert($0.id).inserted }.prefix(limit).map { $0 }
    }

    /// anime-awards.ts `findAnyAwardWins` by title (the bundled franchise index; desktop's hosted id index
    /// is not used here). Wins are dropped when every one of them predates the release by over a year.
    func animeWins(title: String, releaseYear: Int? = nil) -> [AnimeAwardWin] {
        guard !title.isEmpty, let wins = data.animeIndex[AwardText.franchiseKey(title)], !wins.isEmpty else { return [] }
        if let releaseYear, !wins.contains(where: { $0.year >= releaseYear - 1 }) { return [] }
        return wins
    }

    /// Catalog id for a winner title from desktop's bundled id map ("kitsu:11999" / "anilist:…").
    func animeId(for title: String) -> String? { data.animeIds[AwardText.norm(title)] }

    /// Detail-page item for an anime winner, nil when the bundled map has no id for the title.
    func animeMeta(for win: AnimeAwardWin) -> MetaItem? {
        guard let id = animeId(for: win.title) else { return nil }
        var poster: String?
        if id.hasPrefix("kitsu:") {
            // Desktop leaves art to its anime-kitsu lookup; the Kitsu CDN path is the same image.
            poster = "https://media.kitsu.app/anime/poster_images/\(id.dropFirst(6))/medium.jpg"
        }
        return MetaItem(id: id, type: "series", name: AwardText.animeDisplayTitle(win.title), poster: poster)
    }
}
