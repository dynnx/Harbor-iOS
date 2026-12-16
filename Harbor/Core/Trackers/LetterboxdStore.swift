import Foundation
import Observation

/// Letterboxd lists, read through Stremboxd the way desktop Harbor's `lib/stremboxd` does. Only a public username is used;
/// nothing is written to Letterboxd and no password is asked for.
@MainActor
@Observable
final class LetterboxdStore {
    private(set) static var shared = LetterboxdStore()
    static func useActiveProfile() { shared = LetterboxdStore() }
    @ObservationIgnored private let space = ProfileSpace.current

    enum Shelf: String, CaseIterable, Identifiable {
        case watchlist = "letterboxd-watchlist", liked = "letterboxd-liked-films", popular = "letterboxd-popular", top = "letterboxd-top250"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .watchlist: "Watchlist"
            case .liked: "Liked films"
            case .popular: "Popular this week"
            case .top: "Top 250"
            }
        }
        var homeTitle: String {
            switch self {
            case .watchlist: "Your Letterboxd Watchlist"
            case .liked: "Liked on Letterboxd"
            case .popular: "Popular on Letterboxd"
            case .top: "Letterboxd Top 250"
            }
        }
    }

    private(set) var username: String
    private(set) var displayName: String?
    /// The lists shown as rows on Home. None until picked.
    var homeShelves: Set<String> { didSet { space.defaults.set(homeShelves.sorted(), forKey: "letterboxd.home") } }
    private(set) var isWorking = false
    private(set) var failure: String?

    var isConnected: Bool { !username.isEmpty }

    private init() {
        let d = ProfileSpace.current.defaults
        username = d.string(forKey: "letterboxd.username") ?? ""
        displayName = d.string(forKey: "letterboxd.name")
        homeShelves = Set(d.stringArray(forKey: "letterboxd.home") ?? [])
    }

    private static let base = "https://api.stremboxd.com"

    func connect(_ typed: String) async {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "@")))
        guard !name.isEmpty, !isWorking else { return }
        isWorking = true; failure = nil
        defer { isWorking = false }
        struct Answer: Decodable { var valid: Bool; var username: String?; var displayName: String? }
        do {
            let answer = try await HTTP.postJSON(Answer.self, URL(string: Self.base + "/auth/validate-username")!, body: ["username": name])
            guard answer.valid else { failure = "Letterboxd has no member called \(name)."; return }
            username = answer.username ?? name
            displayName = answer.displayName
            space.defaults.set(username, forKey: "letterboxd.username")
            space.defaults.set(displayName, forKey: "letterboxd.name")
            Haptics.success()
        } catch { failure = "Couldn't check that name. \(error.localizedDescription)" }
    }

    func disconnect() {
        username = ""; displayName = nil; homeShelves = []; failure = nil
        for key in ["letterboxd.username", "letterboxd.name", "letterboxd.home"] { space.defaults.removeObject(forKey: key) }
    }

    /// The service takes its options inside the address.
    private var segment: String {
        struct Options: Encodable {
            struct Lists: Encodable { var popular = true, top250 = true, watchlist = true, likedFilms = true }
            var u: String, c = Lists(), l: [String] = [], r = false
        }
        let data = (try? JSONEncoder().encode(Options(u: username))) ?? Data()
        return data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func films(_ shelf: Shelf, skip: Int = 0) async throws -> [MetaItem] {
        guard isConnected, let url = URL(string: "\(Self.base)/\(segment)/catalog/movie/\(shelf.rawValue)\(skip > 0 ? "/skip=\(skip)" : "").json") else { return [] }
        return try await HTTP.json(AddonClient.CatalogResponse.self, url, timeout: 30).metas.filter { !$0.id.isEmpty }
    }
}
