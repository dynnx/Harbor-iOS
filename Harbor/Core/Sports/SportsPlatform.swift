import Foundation
import Observation

// What the sports code needs from the app underneath it. The rest of this folder is shared with HarborTV.

extension HTTP {
    enum Failure: LocalizedError {
        case decoding(String)
        var errorDescription: String? {
            switch self {
            case .decoding(let what): "Harbor couldn't read the answer (\(what))."
            }
        }
    }

    private static let sportsCache = SportsResponseCache()

    /// Scores must never come from a stored copy, so these requests skip the URL cache; `ttl` keeps an answer in
    /// memory for that many seconds instead.
    static func data(_ string: String, headers: [String: String] = [:], ttl: TimeInterval = 0, timeout: TimeInterval = 12) async throws -> Data {
        guard let url = URL(string: string) else { throw HTTPError.badURL }
        if ttl > 0, let hit = await sportsCache.value(string, maxAge: ttl) { return hit }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw HTTPError.status(http.statusCode) }
        if ttl > 0 { await sportsCache.store(string, data) }
        return data
    }
}

private actor SportsResponseCache {
    private var entries: [String: (Date, Data)] = [:]
    func value(_ key: String, maxAge: TimeInterval) -> Data? {
        guard let (date, data) = entries[key], Date().timeIntervalSince(date) < maxAge else { return nil }
        return data
    }
    func store(_ key: String, _ data: Data) {
        if entries.count > 40 { entries = entries.filter { Date().timeIntervalSince($0.value.0) < 300 } }
        entries[key] = (Date(), data)
    }
}

/// Small JSON files the system may clear, such as a league's team list.
struct DiskCache: Sendable {
    static let data = DiskCache()
    private static let folder: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("HarborSports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private func url(_ key: String) -> URL {
        Self.folder.appendingPathComponent(String(key.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }))
    }
    func load<T: Decodable>(_ type: T.Type, _ key: String, maxAge: TimeInterval = .infinity) -> T? {
        let file = url(key)
        guard let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
              Date().timeIntervalSince(date) < maxAge, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    func save<T: Encodable>(_ key: String, _ value: T) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(key), options: .atomic)
    }
}

/// Live TV as the Sports pages see it: the viewer's channels, their guide, and playback through the Live TV store.
@MainActor
enum SportsLiveTV {
    static func channels() async -> [SportsChannelCandidate] {
        guard !ParentalStore.shared.hidesLiveTV else { return [] }
        let store = LiveTVStore.shared
        await store.bootstrap()
        return store.catalog.channels.map { channel in
            SportsChannelCandidate(id: channel.id, name: channel.name, group: channel.group, logo: channel.logoURL,
                                   streamURL: store.streamURL(for: channel), headers: channel.headers)
        }
    }

    static func programmes(channelIDs: [String], from: Date, to: Date) -> [String: [SportsChannelCandidate.Programme]] {
        let store = LiveTVStore.shared
        var out: [String: [SportsChannelCandidate.Programme]] = [:]
        for id in channelIDs {
            guard let channel = store.catalog.channel(id) else { continue }
            let rows = store.programmes(for: channel).filter { $0.endDate > from && $0.startDate < to }
            if !rows.isEmpty { out[id] = rows.map { .init(title: $0.title, start: $0.startDate, end: $0.endDate) } }
        }
        return out
    }

    static func play(_ candidate: SportsChannelCandidate, game: SportsGame) {
        if let channel = LiveTVStore.shared.catalog.channel(candidate.id) {
            LiveTVStore.shared.play(channel, in: [channel])
        } else if let url = candidate.streamURL {
            PlayerPresenter.shared.play(PlaybackRequest(url: url, headers: candidate.headers, title: candidate.name,
                                                        subtitle: game.title, artwork: candidate.logo, isLive: true))
        }
    }
}

/// Choices made on the Sports pages.
@MainActor
@Observable
final class SportsSettings {
    static let shared = SportsSettings()
    @ObservationIgnored private let d = UserDefaults.standard

    /// Hides scores until they are tapped.
    var hidesScores: Bool { didSet { d.set(hidesScores, forKey: "sports.hidesScores") } }
    /// Betting odds stay off unless asked for, and never show while a parental PIN is set.
    var showsOdds: Bool { didSet { d.set(showsOdds, forKey: "sports.showsOdds") } }
    /// Percentages from a public prediction market, as information only. Its own choice, off unless asked for.
    var showsMarketOdds: Bool { didSet { d.set(showsMarketOdds, forKey: "sports.showsMarketOdds") } }
    var esportsTitles: [String] { didSet { d.set(esportsTitles, forKey: "sports.esportsTitles") } }

    /// Games whose hidden score was tapped open.
    var revealed: Set<String> = []
    func shows(_ game: SportsGame) -> Bool { !hidesScores || game.state == .pre || revealed.contains(game.uid) }

    var oddsVisible: Bool { showsOdds && !ParentalStore.shared.hasPin }

    var marketOddsVisible: Bool { showsMarketOdds && !ParentalStore.shared.hasPin }

    private init() {
        showsMarketOdds = d.bool(forKey: "sports.showsMarketOdds")
        hidesScores = d.bool(forKey: "sports.hidesScores")
        showsOdds = d.bool(forKey: "sports.showsOdds")
        esportsTitles = d.stringArray(forKey: "sports.esportsTitles") ?? SportsEsportsTitle.allCases.map(\.rawValue)
    }
}
