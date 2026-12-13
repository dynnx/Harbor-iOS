import Foundation

/// Rating Poster Database: posters with the scores drawn on. Port of the stock-RPDB path of desktop
/// `src/lib/providers/rpdb.ts` (`artPath`). Needs the user's own key (`MetadataStore.rpdbKey`).
@MainActor
enum RPDB {
    private static let base = "https://api.ratingposterdb.com"

    /// The rating-poster address for a title, or nil when there is no key, the service is failing,
    /// or the id is one RPDB can't look up. Always load it with the normal poster as fallback.
    static func posterURL(for meta: MetaItem) -> URL? {
        let store = MetadataStore.shared
        guard store.hasRPDB, !store.rpdbSuspended else { return nil }
        guard meta.type == "movie" || meta.type == "series" || meta.type == "anime",
              !meta.isLandscapePoster, !meta.isSquarePoster else { return nil }
        guard let key = store.rpdbKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) else { return nil }
        if let imdb = meta.imdb {
            return URL(string: "\(base)/\(key)/imdb/poster-default/\(imdb).jpg?fallback=true")
        }
        if meta.id.hasPrefix("tmdb:"), let id = meta.id.split(separator: ":").last.flatMap({ Int($0) }) {
            let kind = meta.type == "movie" ? "movie" : "series"
            return URL(string: "\(base)/\(key)/tmdb/poster-default/\(kind)-\(id).jpg?fallback=true")
        }
        if meta.id.hasPrefix("tvdb:"), let id = Int(meta.id.dropFirst(5)) {
            return URL(string: "\(base)/\(key)/tvdb/poster-default/series-\(id).jpg?fallback=true")
        }
        return nil
    }

    static func record(success: Bool) { MetadataStore.shared.recordRPDB(success: success) }

    /// Checks a key against RPDB's own endpoint. Nil when the service couldn't be reached.
    static func validate(_ candidate: String) async -> Bool? {
        let k = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty,
              let seg = k.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))),
              let url = URL(string: "\(base)/\(seg)/isValid") else { return false }
        do {
            let data = try await HTTP.data(url, timeout: 12)
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            return (json?["valid"] as? Bool) ?? true
        } catch HTTPError.status(let code) where (400..<500).contains(code) {
            return false
        } catch {
            return nil
        }
    }
}
