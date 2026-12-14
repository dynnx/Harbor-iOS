import Foundation

/// What surrounds a title on AniList.
struct MangaExtras: Codable {
    struct Relation: Codable, Hashable, Identifiable {
        var how: String
        var entry: AniListEntry
        var id: String { how + "\(entry.id)" }
        var label: String {
            switch how {
            case "ADAPTATION", "SOURCE": entry.kind == .anime ? (entry.format == "MOVIE" ? "Film" : "Anime") : "Original"
            case "SIDE_STORY": "Side story"
            case "SPIN_OFF": "Spin-off"
            case "PARENT": "Main story"
            case "ALTERNATIVE": "Other version"
            default: how.replacingOccurrences(of: "_", with: " ").capitalized
            }
        }
    }
    struct Character: Codable, Hashable, Identifiable {
        var id: Int
        var name: String
        var role: String
        var image: String?
        var url: String?
    }

    var relations: [Relation] = []
    var recommendations: [AniListEntry] = []
    var characters: [Character] = []
    var authors: [String] = []
    var tags: [String] = []
    var ratedRank: Int?
    var popularRank: Int?

    var anime: [Relation] { relations.filter { $0.entry.kind == .anime } }
    var manga: [Relation] { relations.filter { $0.entry.kind == .manga } }
}
