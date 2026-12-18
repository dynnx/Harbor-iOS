import Foundation

/// Stateless HTTP client for the Stremio addon protocol.
enum AddonClient {
    struct CatalogResponse: Decodable {
        let metas: [MetaItem]
        enum CodingKeys: String, CodingKey { case metas, metasDetailed }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            metas = c.lossyArray(MetaItem.self, .metas) ?? c.lossyArray(MetaItem.self, .metasDetailed) ?? []
        }
    }
    private struct MetaResponse: Decodable { let meta: MetaItem? }
    private struct StreamResponse: Decodable {
        let streams: [AddonStream]
        enum CodingKeys: String, CodingKey { case streams }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            streams = c.lossyArray(AddonStream.self, .streams) ?? []
        }
    }
    private struct SubtitleResponse: Decodable {
        let subtitles: [SubtitleTrack]
        enum CodingKeys: String, CodingKey { case subtitles }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            subtitles = c.lossyArray(SubtitleTrack.self, .subtitles) ?? []
        }
    }

    /// Turns anything a user might paste (stremio:// link, bare host, configure URL) into a manifest URL.
    static func normalizeManifestURL(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.lowercased().hasPrefix("stremio://") { s = "https://" + s.dropFirst("stremio://".count) }
        if s.lowercased().hasPrefix("harbor://") { s = "https://" + s.dropFirst("harbor://".count) }
        if !s.contains("://") { s = "https://" + s }
        guard var comps = URLComponents(string: s), comps.host != nil else { return nil }
        var path = comps.path
        if path.hasSuffix("/configure") { path = String(path.dropLast("/configure".count)) }
        if !path.hasSuffix("/manifest.json") {
            while path.hasSuffix("/") { path.removeLast() }
            path += "/manifest.json"
        }
        comps.path = path
        return comps.string
    }

    static func install(from raw: String) async throws -> Addon {
        guard let s = normalizeManifestURL(raw), let url = URL(string: s) else { throw HTTPError.badURL }
        let manifest = try await HTTP.json(AddonManifest.self, url, timeout: 20)
        guard !manifest.id.isEmpty else { throw HTTPError.empty }
        return Addon(transportUrl: s, manifest: manifest)
    }

    private static func resourceURL(_ addon: Addon, _ resource: String, _ type: String, _ id: String,
                                    extra: [(String, String)] = []) -> URL? {
        var s = "\(addon.baseURL)/\(resource)/\(type.stremioPathEncoded)/\(id.stremioPathEncoded)"
        if !extra.isEmpty {
            s += "/" + extra.map { "\($0.0.stremioPathEncoded)=\($0.1.stremioPathEncoded)" }.joined(separator: "&")
        }
        s += ".json"
        // Keep any query the transport URL carried (some self-hosted addons use ?token=).
        if let q = URLComponents(string: addon.transportUrl)?.query, !q.isEmpty { s += "?" + q }
        return URL(string: s)
    }

    static func catalog(_ addon: Addon, type: String, id: String, extra: [(String, String)] = []) async throws -> [MetaItem] {
        guard let url = resourceURL(addon, "catalog", type, id, extra: extra) else { throw HTTPError.badURL }
        return try await HTTP.json(CatalogResponse.self, url).metas.filter { !$0.id.isEmpty && !$0.isErrorCard }
    }

    static func meta(_ addon: Addon, type: String, id: String) async throws -> MetaItem? {
        guard let url = resourceURL(addon, "meta", type, id) else { throw HTTPError.badURL }
        return try await HTTP.json(MetaResponse.self, url).meta
    }

    static func streams(_ addon: Addon, type: String, id: String, timeout: TimeInterval = 25) async throws -> [AddonStream] {
        guard let url = resourceURL(addon, "stream", type, id) else { throw HTTPError.badURL }
        let rows = try await HTTP.json(StreamResponse.self, url, timeout: timeout).streams
        let kept = rows.filter { !$0.isErrorRow }
        if kept.count < rows.count, !kept.contains(where: \.isSource) { throw HTTPError.addonError }
        return kept
    }

    /// Asks with each id in turn until one brings a source. An addon that answers one id with an error may still know the
    /// next; one that never answered would only time out again.
    static func streams(_ addon: Addon, type: String, ids: [String], timeout: TimeInterval = 25) async throws -> [AddonStream] {
        var first: Result<[AddonStream], Error>?
        for id in ids {
            do {
                let rows = try await streams(addon, type: type, id: id, timeout: timeout)
                if rows.contains(where: \.isSource) { return rows }
                if first == nil { first = .success(rows) }
            } catch let error as HTTPError {
                if first == nil { first = .failure(error) }
            }
        }
        return try first?.get() ?? []
    }

    static func subtitles(_ addon: Addon, type: String, id: String, extra: [(String, String)] = []) async throws -> [SubtitleTrack] {
        guard let url = resourceURL(addon, "subtitles", type, id, extra: extra) else { throw HTTPError.badURL }
        return try await HTTP.json(SubtitleResponse.self, url, timeout: 15).subtitles.filter { !$0.url.isEmpty }
    }
}

/// Tiny Keychain wrapper for secrets (Stremio auth key, playlist passwords).
enum Keychain {
    private static let service = "io.github.dynnx.harbor"

    static func set(_ value: String?, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
