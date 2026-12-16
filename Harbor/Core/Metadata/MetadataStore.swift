import Foundation
import Observation
import Security

/// Keychain storage for the optional metadata keys (OMDb, RPDB). Device-only.
enum MetadataKeychain {
    private static let service = "app.harbor.metadata"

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

/// The user's own keys for the optional metadata services, plus the watch region.
/// Keys live in the Keychain; everything else in UserDefaults under `metadata.*`.
@MainActor
@Observable
final class MetadataStore {
    static let shared = MetadataStore()
    @ObservationIgnored private let d = UserDefaults.standard

    /// OMDb key (IMDb, Rotten Tomatoes and Metascore ratings on detail pages).
    private(set) var omdbKey: String
    /// RPDB key (posters with ratings baked in).
    private(set) var rpdbKey: String
    /// MDBList key (Letterboxd, Trakt and audience scores).
    private(set) var mdblistKey: String
    /// Fanart.tv key (clearer logos, more backdrops).
    private(set) var fanartKey: String

    /// OMDb rejected the stored key. Cleared when a new key is saved or a request succeeds.
    var omdbKeyInvalid: Bool { didSet { d.set(omdbKeyInvalid, forKey: "metadata.omdb.invalid") } }
    /// OMDb's daily limit was hit; no more requests until this time (next UTC midnight).
    var omdbExhaustedUntil: Date? { didSet { d.set(omdbExhaustedUntil, forKey: "metadata.omdb.exhaustedUntil") } }
    /// RPDB kept failing this session (bad key, service down), so posters are back to normal until the key changes.
    private(set) var rpdbSuspended = false
    @ObservationIgnored private var rpdbFailures = 0

    private init() {
        omdbKey = MetadataKeychain.get("omdb") ?? ""
        rpdbKey = MetadataKeychain.get("rpdb") ?? ""
        mdblistKey = MetadataKeychain.get("mdblist") ?? ""
        fanartKey = MetadataKeychain.get("fanart") ?? ""
        omdbKeyInvalid = d.bool(forKey: "metadata.omdb.invalid")
        omdbExhaustedUntil = d.object(forKey: "metadata.omdb.exhaustedUntil") as? Date
    }

    var hasOMDB: Bool { !omdbKey.isEmpty }
    var hasRPDB: Bool { !rpdbKey.isEmpty }

    func setOMDBKey(_ key: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { MetadataKeychain.remove("omdb") } else { MetadataKeychain.set(k, for: "omdb") }
        omdbKey = k
        omdbKeyInvalid = false
        omdbExhaustedUntil = nil
    }

    func setMDBListKey(_ key: String) { mdblistKey = Self.keep(key, as: "mdblist") }
    func setFanartKey(_ key: String) { fanartKey = Self.keep(key, as: "fanart") }

    private static func keep(_ key: String, as account: String) -> String {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { MetadataKeychain.remove(account) } else { MetadataKeychain.set(k, for: account) }
        return k
    }

    func setRPDBKey(_ key: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { MetadataKeychain.remove("rpdb") } else { MetadataKeychain.set(k, for: "rpdb") }
        rpdbKey = k
        rpdbFailures = 0
        rpdbSuspended = false
    }

    /// Called by the image loader after each rating-poster attempt. Three failures in a row with no
    /// success turn rating posters off for this session, so a bad key doesn't slow every poster down.
    func recordRPDB(success: Bool) {
        if success {
            rpdbFailures = 0
        } else {
            rpdbFailures += 1
            if rpdbFailures >= 3, !rpdbSuspended { rpdbSuspended = true }
        }
    }

    // MARK: Language

    /// The language TMDB answers in, like "es" or "pt-BR". Empty is English.
    var language: String = UserDefaults.standard.string(forKey: "metadata.language") ?? "" {
        didSet { d.set(language, forKey: "metadata.language") }
    }
    /// Off keeps English names, so only descriptions change language.
    var translatesTitles: Bool = UserDefaults.standard.object(forKey: "metadata.translateTitles") as? Bool ?? true {
        didSet { d.set(translatesTitles, forKey: "metadata.translateTitles") }
    }
    /// For lists, where the name is what is read.
    var listLanguage: String? { translatesTitles && !language.isEmpty ? language : nil }

    // MARK: Region

    /// ISO 3166-1 region used for "Watch on" availability and streaming rails.
    /// One setting for the whole app: this is the same value the Home streaming rails use.
    var region: String {
        get { HomeRailsStore.shared.region }
        set { HomeRailsStore.shared.region = newValue.uppercased() }
    }

    /// The device's region, or US when it has none.
    static var localeRegion: String { Locale.current.region?.identifier ?? "US" }

    /// Regions offered in the picker (the set desktop Harbor ships), with the current one always included.
    static let regionCodes = ["AE", "AR", "AU", "BH", "BR", "CA", "CL", "CN", "CO", "DE", "DK", "DZ", "EG", "ES", "FI",
                              "FR", "GB", "HK", "ID", "IE", "IN", "IQ", "IT", "JO", "JP", "KR", "KW", "LB", "LY", "MA",
                              "MX", "MY", "NL", "NO", "NZ", "OM", "PH", "PL", "PS", "PT", "QA", "RU", "SA", "SD", "SE",
                              "SG", "SY", "TH", "TN", "TR", "TW", "US", "YE", "ZA"]

    static func regionName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    var regionOptions: [String] {
        var all = Set(Self.regionCodes)
        all.formUnion(HomeRailsStore.regions)
        all.insert(region)
        all.insert(Self.localeRegion)
        return all.sorted { Self.regionName($0).localizedCaseInsensitiveCompare(Self.regionName($1)) == .orderedAscending }
    }
}
