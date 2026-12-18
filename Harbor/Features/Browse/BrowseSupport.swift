import SwiftUI

/// Deterministic daily randomness. These match the desktop app's bit for bit, so a rail that rotates
/// "once a day" lands on the same picks there on the same date.
enum BrowseSeed {
    /// yyyymmdd in local time.
    static func daily(_ now: Date = Date()) -> Int {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: now)
        return (c.year ?? 2000) * 10000 + (c.month ?? 1) * 100 + (c.day ?? 1)
    }

    /// Days since the Unix epoch (UTC).
    static func dayIndex(_ now: Date = Date()) -> Int { Int((now.timeIntervalSince1970 / 86_400).rounded(.down)) }

    static func dayOfYear(_ now: Date = Date()) -> Int { Calendar.current.ordinality(of: .day, in: .year, for: now) ?? 1 }

    static func mulberry32(_ seed: UInt32) -> () -> Double {
        var s = seed
        return {
            s = s &+ 0x6d2b_79f5
            var t = s
            t = (t ^ (t >> 15)) &* (t | 1)
            t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }

    static func mix(_ base: Int, _ salt: Int) -> UInt32 {
        UInt32(truncatingIfNeeded: base) &* 2_654_435_761 &+ UInt32(truncatingIfNeeded: salt)
    }

    static func mix(_ base: UInt32, _ salt: Int) -> UInt32 { base &* 2_654_435_761 &+ UInt32(truncatingIfNeeded: salt) }

    /// FNV-1a over UTF-16 code units.
    static func hash(_ text: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for unit in text.utf16 {
            h ^= UInt32(unit)
            h = h &* 16_777_619
        }
        return h
    }

    static func random(_ base: Int, _ salt: String) -> () -> Double { mulberry32(mix(base, Int(hash(salt)))) }

    /// The desktop's LCG step runs in JavaScript doubles (the product overflows 2^53), so it is reproduced in doubles.
    private static func lcg(_ s: Int) -> Int {
        let product = Double(s) * 1_103_515_245 + 12345
        let wrapped = product.truncatingRemainder(dividingBy: 4_294_967_296)
        return Int(wrapped) & 0x7fff_ffff
    }

    static func shuffled<T>(_ items: [T], seed: Int) -> [T] {
        var copy = items
        guard copy.count > 1 else { return copy }
        var s = seed
        for i in stride(from: copy.count - 1, to: 0, by: -1) {
            s = lcg(s)
            copy.swapAt(i, s % (i + 1))
        }
        return copy
    }

    static func pick<T>(_ items: [T], _ count: Int, seed: Int) -> [T] { Array(shuffled(items, seed: seed).prefix(count)) }

    /// Fisher–Yates driven by a mulberry stream.
    static func shuffled<T>(_ items: [T], using random: () -> Double) -> [T] {
        var copy = items
        guard copy.count > 1 else { return copy }
        for i in stride(from: copy.count - 1, to: 0, by: -1) {
            copy.swapAt(i, Int(random() * Double(i + 1)))
        }
        return copy
    }

    static func rotated<T>(_ items: [T], by amount: Int) -> [T] {
        guard !items.isEmpty else { return items }
        let k = ((amount % items.count) + items.count) % items.count
        return Array(items[k...] + items[..<k])
    }
}

enum BrowseDates {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func iso(_ date: Date) -> String { formatter.string(from: date) }
    static func iso(daysAgo days: Int) -> String { iso(Date().addingTimeInterval(-Double(days) * 86_400)) }
    static var currentYear: Int { Calendar.current.component(.year, from: Date()) }
}

/// Small tables the desktop app keeps in its public source: curated lists and the studio and network ranking.
/// Read once and kept for a month.
enum BrowseRemoteData {
    private static let base = "https://raw.githubusercontent.com/HarborCommunity/Harbor/beta-branch/src/"
    private static let keep: TimeInterval = 30 * 86_400

    static func fetch<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Browse", isDirectory: true)
        let file = folder.appendingPathComponent(path.replacingOccurrences(of: "/", with: "_"))
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { -$0.timeIntervalSinceNow }
        if let age, age < keep, let data = try? Data(contentsOf: file), let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        guard let url = URL(string: base + path) else { throw HTTPError.badURL }
        do {
            let data = try await HTTP.data(url, timeout: 30)
            let value = try JSONDecoder().decode(T.self, from: data)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return value
        } catch {
            // An old copy is better than none.
            if let data = try? Data(contentsOf: file), let value = try? JSONDecoder().decode(T.self, from: data) { return value }
            throw error
        }
    }
}

/// Titles the person has already played or saved, by id and by name: library records use IMDb ids while TMDB rows
/// carry their own.
struct BrowseSeenSet {
    var ids: Set<String> = []
    var names: Set<String> = []

    @MainActor static func watched() -> BrowseSeenSet {
        let library = LibraryStore.shared
        let entries = library.history + library.continueWatching
        return BrowseSeenSet(ids: Set(entries.map(\.id)), names: Set(entries.map { DiscoverySources.nameKey($0.name) }.filter { !$0.isEmpty }))
    }

    @MainActor func contains(_ meta: MetaItem) -> Bool {
        ids.contains(meta.id) || (meta.imdb.map(ids.contains) ?? false) || names.contains(DiscoverySources.nameKey(meta.name))
    }
}

/// One rail of a browse page.
struct BrowseRail: Identifiable, Hashable {
    enum Origin: Hashable {
        case tmdb([TMDBSource])
        case cinemeta(type: String, id: String, genre: String?)
        case awards
    }
    var id: String
    var title: String
    var origin: Origin
    /// Used when the first try brings back too little.
    var relaxed: TMDBSource?

    static func discover(_ id: String, _ title: String, kind: String = "movie", _ query: [String: String], relaxed: [String: String]? = nil, page: Int = 1) -> BrowseRail {
        func source(_ q: [String: String]) -> TMDBSource { TMDBSource(path: "/discover/\(kind)", query: q, type: kind, pinnedPage: page > 1 ? page : nil) }
        return BrowseRail(id: id, title: title, origin: .tmdb([source(query)]), relaxed: relaxed.map(source))
    }
    static func list(_ id: String, _ title: String, _ path: String, kind: String) -> BrowseRail {
        BrowseRail(id: id, title: title, origin: .tmdb([TMDBSource(path: path, type: kind)]))
    }

    /// "See all". A rail that starts on a later page for variety opens its grid from the first one.
    var grid: TMDBGridRoute? {
        guard case .tmdb(let sources) = origin else { return nil }
        return TMDBGridRoute(title: title, sources: sources.map { var s = $0; s.pinnedPage = nil; return s })
    }

    @MainActor func load() async -> [MetaItem] {
        switch origin {
        case .tmdb(let sources):
            let first = await HomeTMDB.merged(sources)
            guard first.count < 8, let relaxed else { return first }
            var seen = Set<String>()
            return (first + (await HomeTMDB.list(relaxed))).filter { seen.insert($0.id).inserted }
        case .cinemeta(let type, let id, let genre):
            return (try? await AddonStore.shared.cinemetaCatalog(type: type, id: id, genre: genre)) ?? []
        case .awards:
            await AwardsStore.shared.ensureLoaded()
            return AwardsStore.shared.recentWinners()
        }
    }
}

/// Loads a page's rails a few at a time, as they come into view.
@MainActor
@Observable
final class BrowseRailsModel {
    private(set) var rails: [BrowseRail] = []
    private(set) var metas: [String: [MetaItem]] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var affinity: BrowseAffinity?
    @ObservationIgnored private var seen = BrowseSeenSet()
    @ObservationIgnored var onShown: ((String) -> Void)?

    func show(_ rails: [BrowseRail], affinity: BrowseAffinity? = nil) {
        guard rails != self.rails else { return }
        self.rails = rails
        self.affinity = affinity
        seen = affinity == nil ? BrowseSeenSet() : .watched()
        metas = [:]; loading = []
    }

    func load(_ rail: BrowseRail) async {
        guard metas[rail.id] == nil, loading.insert(rail.id).inserted else { return }
        var found = await rail.load().filter { $0.posterURL != nil }
        loading.remove(rail.id)
        guard rails.contains(rail) else { return }
        if let affinity {
            found = found.filter { !seen.contains($0) } + found.filter { seen.contains($0) }
            if rail.origin != .awards { found = affinity.ranked(found) }
        }
        metas[rail.id] = found
        if !found.isEmpty { onShown?(rail.id) }
    }

    var isEmpty: Bool { !rails.isEmpty && rails.allSatisfy { metas[$0.id]?.isEmpty == true } }
    func retry() { metas = metas.filter { !$0.value.isEmpty } }
}

/// The rails of a browse page, one under another.
struct BrowseRailsList: View {
    let model: BrowseRailsModel

    var body: some View {
        ForEach(model.rails) { rail in
            Group {
                if let metas = model.metas[rail.id] {
                    if !metas.isEmpty {
                        if Studio.on { StudioBrowseRail(rail: rail, metas: metas).studioFade() }
                        else { PosterRail(title: rail.title, metas: metas, destination: rail.grid) }
                    }
                } else {
                    RailSkeleton()
                }
            }
            .task { await model.load(rail) }
        }
        if model.isEmpty {
            EmptyStateView(symbol: "wifi.exclamationmark", title: "Nothing to show", message: "Check the connection and try again.",
                           actionTitle: "Try again") {
                model.retry()
                Task { for rail in model.rails { await model.load(rail) } }
            }
        }
    }
}

/// Studio's rail: the title with the place it comes from beside it.
private struct StudioBrowseRail: View {
    let rail: BrowseRail
    let metas: [MetaItem]

    private var source: String {
        switch rail.origin {
        case .tmdb: "TMDB"
        case .cinemeta: "Cinemeta"
        case .awards: "Winners of the top film prizes"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.headerGap) {
            SectionHeader(title: rail.title, subtitle: source, destination: rail.grid)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Spacing.rail) {
                    ForEach(metas) { meta in
                        NavigationLink(value: meta) { PosterCard(meta: meta, width: 118, showTitle: true) }
                            .buttonStyle(.pressScale)
                            .metaContextMenu(meta)
                    }
                }
                .padding(.horizontal, Spacing.page)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }
}

/// Says that a page needs a TMDB key, with the way to add one.
struct BrowseKeyNotice: View {
    var title = "Add a TMDB key for more"
    var message = "A free TMDB key brings mood rows, streaming services, studios and collections."

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        NavigationLink(value: BrowseRoute.keys) {
            StudioRow(title: title, detail: message) {
                Image(systemName: "key.horizontal").font(.system(size: 17, weight: .regular)).foregroundStyle(Color.inkMuted).frame(width: 24)
            } trailing: {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
            }
            .padding(.horizontal, 14)
            .studioGroup()
        }
        .buttonStyle(.pressScale)
        .padding(.horizontal, Spacing.page)
    }

    private var classic: some View {
        NavigationLink(value: BrowseRoute.keys) {
            HStack(spacing: 14) {
                Image(systemName: "key.horizontal.fill").font(.system(size: 20)).foregroundStyle(Color.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Text(message).font(.footnote).foregroundStyle(Color.inkMuted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkSubtle)
            }
            .padding(14)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .padding(.horizontal, Spacing.page)
    }
}
