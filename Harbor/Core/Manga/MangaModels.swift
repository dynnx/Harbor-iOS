import Foundation
import Security

// Port of desktop's manga model (src/lib/manga/model.ts, manga-progress.ts, manga-favorites.tsx).
// Ids keep desktop's Suwayomi encoding: a title is "sourceId~mangaId", a chapter "sourceId~mangaId~index".

struct MangaSummary: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var cover: String?
    var author: String?
    var status: String?
    var description: String?
    /// The Harbor source (server) the title belongs to.
    var serverId: String = ""
    var year: Int?
    var genres: [String]?
    var altTitles: [String]?
    /// Languages the source has chapters in (MangaDex codes), when it says.
    var languages: [String]?
    var anilistId: Int?
    var malId: Int?
}

struct MangaChapter: Codable, Hashable, Identifiable {
    var id: String
    var chapter: String?
    var title: String?
    var pages: Int
    var language: String
    var group: String?
    var publishAt: Date?
    var downloaded: Bool = false
    var serverRead: Bool = false
    var serverPage: Int?
    /// Set when the publisher hosts the chapter itself; it opens there instead of in the reader.
    var externalURL: String?
    var volume: String?

    private static let publishers = ["mangaplus.shueisha.co.jp": "MANGA Plus", "viz.com": "VIZ", "kmanga.kodansha.com": "K MANGA", "comikey.com": "Comikey",
                                     "bookwalker.jp": "BookWalker", "webtoons.com": "WEBTOON", "tapas.io": "Tapas", "azuki.co": "Azuki", "j-novel.club": "J-Novel Club"]
    /// The whole chapter number trackers count in: 12 for "12.5", nil for unnumbered extras.
    var trackedNumber: Int? { chapter.flatMap(Double.init).map { Int($0) }.flatMap { $0 > 0 ? $0 : nil } }
    var externalSite: String? {
        guard let host = externalURL.flatMap({ URL(string: $0)?.host })?.replacingOccurrences(of: "www.", with: "") else { return nil }
        return Self.publishers.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? host
    }

    /// What the source lacks between the last chapter read and this one: "Chapters 1001–1147 aren't on this source."
    func gap(after last: Double?) -> String? {
        guard let last, let n = chapter.flatMap(Double.init) else { return nil }
        let from = Int(last) + 1, to = Int(n.rounded(.up)) - 1
        guard from <= to else { return nil }
        return from == to ? "Chapter \(from) isn't on this source." : "Chapters \(from)–\(to) aren't on this source."
    }

    /// "Chapter 12" / the source's own name when it carries no number.
    var label: String {
        if let chapter { return "Chapter \(MangaFormat.number(chapter))" }
        return title?.nilIfEmpty ?? "Chapter"
    }
    /// The source's chapter name, when it adds something to the number.
    var subtitle: String? {
        guard chapter != nil, let title = title?.nilIfEmpty else { return nil }
        return title
    }
}

/// A browse filter of a server: one of its extensions ("Sources") or library categories.
struct MangaTag: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var group: String
}

struct SuwayomiSource: Hashable, Identifiable {
    var id: String
    var name: String
    var lang: String
    var iconUrl: String?
    var supportsLatest: Bool
    var isNsfw: Bool
    var isLocal: Bool
}

/// A Suwayomi server the user added (desktop's `kind: "suwayomi"` source). The password lives in the keychain.
struct MangaServer: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var baseUrl: String
    var username: String?

    var host: String { URL(string: baseUrl)?.host ?? baseUrl }
}

/// Desktop's MangaProgressEntry. `page` is 1-based, like desktop.
struct MangaProgressEntry: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var cover: String?
    var sourceId: String?
    var chapterId: String
    var chapterNumber: String?
    var chapterLabel: String
    var page: Int
    var totalPages: Int
    var updatedAt: Double
    var completed: Bool?

    var fraction: Double { totalPages > 0 ? min(1, Double(page) / Double(totalPages)) : 0 }
    var summary: MangaSummary { MangaSummary(id: id, title: title, cover: cover, serverId: sourceId ?? "") }
}

/// Desktop's MangaFavEntry.
struct MangaFavEntry: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var cover: String?
    var sourceId: String?
    var addedAt: Double

    var summary: MangaSummary { MangaSummary(id: id, title: title, cover: cover, serverId: sourceId ?? "") }
}

enum MangaReaderMode: String, Codable, CaseIterable, Identifiable {
    /// Desktop's "long": one continuous vertical strip.
    case long
    /// Desktop's "paged": one page at a time.
    case paged
    var id: String { rawValue }
    var title: String { self == .long ? "Vertical scroll" : "Paged" }
    var symbol: String { self == .long ? "arrow.up.and.down" : "rectangle.portrait.on.rectangle.portrait" }
}

enum MangaReaderBackground: String, Codable, CaseIterable, Identifiable {
    case dark, gray, light
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Desktop's BG_HEX.
    var hex: UInt32 { self == .dark ? 0x0B0B0D : (self == .gray ? 0x262626 : 0xF5F5F5) }
}

/// The subset of desktop's ReaderPrefs a phone reader uses, with desktop's defaults.
struct MangaReaderPrefs: Codable, Hashable {
    var mode: MangaReaderMode = .long
    var bg: MangaReaderBackground = .dark
    var rtl: Bool = true
    var autoNextChapter: Bool = true
    var keepAwake: Bool = true
    /// Language chapters are listed in (MangaDex). Suwayomi servers decide their own.
    var language: String = "en"
    /// Smaller, recompressed pages from MangaDex.
    var dataSaver: Bool = false
    /// Webtoons scroll and manga turns pages; `mode` is for when this is off.
    var autoLayout: Bool = true
    /// How much darker and warmer than the screen's own setting pages are shown, 0 to 1.
    var dim: Double = 0
    var warmth: Double = 0
    var pageGap: Bool = false
    var cropMargins: Bool = false
    /// Turning the phone sideways turns the reader, and shows facing pages together.
    var rotates: Bool = true
    var spreads: Bool = true
    /// The first page stays on its own when two are shown together.
    var singleCover: Bool = true
    /// Wide scans stay on their own, so the pages after them still face the right way.
    var smartSpreads: Bool = true
    var invert: Bool = false
    var blackAndWhite: Bool = false
    /// Dimming, warmth and inverted pages only at certain hours; minutes after midnight.
    var nightOnly: Bool = false
    var nightStart: Int = 21 * 60
    var nightEnd: Int = 7 * 60
    /// Points per second.
    var scrollSpeed: Double = 60
    /// Unread chapters kept on the device ahead of the one being read.
    var keepSaved: Int = 0
    var deleteRead: Bool = false

    static let languages = ["en", "es", "es-la", "fr", "pt-br", "pt", "de", "it", "id", "vi", "tr", "pl", "ru", "uk", "ar", "th", "ja", "ko", "zh", "zh-hk"]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decode(MangaReaderMode.self, forKey: .mode)) ?? .long
        bg = (try? c.decode(MangaReaderBackground.self, forKey: .bg)) ?? .dark
        rtl = (try? c.decode(Bool.self, forKey: .rtl)) ?? true
        autoNextChapter = (try? c.decode(Bool.self, forKey: .autoNextChapter)) ?? true
        keepAwake = (try? c.decode(Bool.self, forKey: .keepAwake)) ?? true
        language = (try? c.decode(String.self, forKey: .language)) ?? "en"
        dataSaver = (try? c.decode(Bool.self, forKey: .dataSaver)) ?? false
        autoLayout = (try? c.decode(Bool.self, forKey: .autoLayout)) ?? true
        dim = (try? c.decode(Double.self, forKey: .dim)) ?? 0
        warmth = (try? c.decode(Double.self, forKey: .warmth)) ?? 0
        pageGap = (try? c.decode(Bool.self, forKey: .pageGap)) ?? false
        cropMargins = (try? c.decode(Bool.self, forKey: .cropMargins)) ?? false
        rotates = (try? c.decode(Bool.self, forKey: .rotates)) ?? true
        spreads = (try? c.decode(Bool.self, forKey: .spreads)) ?? true
        singleCover = (try? c.decode(Bool.self, forKey: .singleCover)) ?? true
        smartSpreads = (try? c.decode(Bool.self, forKey: .smartSpreads)) ?? true
        invert = (try? c.decode(Bool.self, forKey: .invert)) ?? false
        blackAndWhite = (try? c.decode(Bool.self, forKey: .blackAndWhite)) ?? false
        nightOnly = (try? c.decode(Bool.self, forKey: .nightOnly)) ?? false
        nightStart = (try? c.decode(Int.self, forKey: .nightStart)) ?? 21 * 60
        nightEnd = (try? c.decode(Int.self, forKey: .nightEnd)) ?? 7 * 60
        scrollSpeed = (try? c.decode(Double.self, forKey: .scrollSpeed)) ?? 60
        keepSaved = (try? c.decode(Int.self, forKey: .keepSaved)) ?? 0
        deleteRead = (try? c.decode(Bool.self, forKey: .deleteRead)) ?? false
    }

    /// Whether dimming, warmth and inverted pages apply at this moment. Hours may run past midnight.
    func isComfortable(at now: Date) -> Bool {
        guard nightOnly else { return true }
        let c = Calendar.current.dateComponents([.hour, .minute], from: now), m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return nightStart < nightEnd ? (nightStart..<nightEnd).contains(m) : nightStart > nightEnd && (m >= nightStart || m < nightEnd)
    }
}

struct MangaBookmark: Codable, Hashable, Identifiable {
    var manga: MangaSummary
    var chapterId: String
    var chapterLabel: String
    /// Counted from zero.
    var page: Int
    var totalPages: Int
    var addedAt: Date
    var id: String { "\(chapterId)|\(page)" }
}

enum MangaFormat {
    /// "12.0" → "12", "12.5" stays.
    static func number(_ s: String) -> String {
        guard let d = Double(s) else { return s }
        return d == d.rounded() ? String(Int(d)) : String(d)
    }

    /// model.ts LANGUAGE_NAMES, falling back to the system's name for the code.
    static func languageName(_ code: String) -> String {
        let key = code.lowercased()
        if let n = names[key] { return n }
        if let n = Locale(identifier: "en").localizedString(forLanguageCode: key), n.lowercased() != key { return n }
        return code.uppercased()
    }

    private static let names: [String: String] = [
        "en": "English", "ja": "Japanese", "es-la": "Spanish (LATAM)", "es": "Spanish", "pt-br": "Portuguese (BR)",
        "pt": "Portuguese", "fr": "French", "de": "German", "ru": "Russian", "id": "Indonesian", "it": "Italian",
        "pl": "Polish", "vi": "Vietnamese", "tr": "Turkish", "ar": "Arabic", "zh": "Chinese (Simp)",
        "zh-hk": "Chinese (Trad)", "ko": "Korean", "th": "Thai", "uk": "Ukrainian", "hu": "Hungarian", "nl": "Dutch",
        "fil": "Filipino",
    ]
}

/// Generic-password storage for Suwayomi basic-auth passwords, one item per server id, device-only.
enum MangaKeychain {
    private static let service = "app.harbor.manga"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        let update: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(account) as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query(account)
        add.merge(update) { _, new in new }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
