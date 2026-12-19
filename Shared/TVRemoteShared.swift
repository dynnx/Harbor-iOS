import Foundation
import Security

// What the phone knows about Harbor on an Apple TV, a Google TV or a Mac, and the calls it makes to it. The other side of this API is
// HarborTV/Services/Remote and, on Google TV and the Mac, src/lib/tv-link.

/// A paired screen. The token is the secret it handed out when its code was typed in.
struct TVRemoteTarget: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var host: String
    var port: Int
    var token: String
    /// "googletv", "mac" or "browser", or nothing for an Apple TV.
    var kind: String?
    /// The screen's own key, shown while pairing. Without one no channel lists or keys are exchanged.
    var key: String?
    /// The profile on this phone it was paired from; nothing for the first one.
    var profile: String?
    /// "Keep in sync"; on until turned off.
    var sync: Bool?
    /// "Channel lists and keys"; nothing until the question was answered.
    var share: Bool?

    var brand: String { Self.brand(kind) }
    var symbol: String { Self.symbol(kind) }
    var keepsInSync: Bool { sync != false }

    static func brand(_ kind: String?) -> String {
        switch kind {
        case "googletv": "Google TV"
        case "mac": "Mac"
        case "browser": "Browser"
        default: "Apple TV"
        }
    }
    /// Has a ".fill" twin.
    static func symbol(_ kind: String?) -> String {
        switch kind {
        case "googletv": "tv"
        case "mac", "browser": "desktopcomputer"
        default: "appletv"
        }
    }
}

struct TVRemoteTrack: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var selected: Bool
}

struct TVRemotePlayer: Codable, Hashable {
    struct Subling: Codable, Hashable { var available: Bool; var enabled: Bool }

    var sessionId: String
    var metaId: String?
    var type: String?
    var videoId: String?
    var title: String
    var subtitle: String?
    var artwork: String?
    var isLive: Bool?
    var paused: Bool
    var buffering: Bool?
    var position: Double
    var duration: Double
    var rate: Double?
    /// When the TV read `position`, unix milliseconds on the TV's clock.
    var at: Double?
    var hasNext: Bool?
    var skipLabel: String?
    var audio: [TVRemoteTrack]?
    var subtitles: [TVRemoteTrack]?
    var subling: Subling?
    /// Why playback stopped on the TV, when it failed.
    var error: String?

    var live: Bool { isLive == true || duration <= 0 }
    var artworkURL: URL? { artwork.flatMap(URL.init(string:)) }
}

struct TVRemoteState: Codable, Hashable {
    struct Opening: Codable, Hashable { var title: String?; var poster: String? }
    /// A text field open on the TV. A secret one never says what is in it.
    struct Typing: Codable, Hashable { var label: String; var secret: Bool; var value: String? }

    var rev: Int
    var player: TVRemotePlayer?
    /// Set while the TV looks for a source for something opened from the phone.
    var opening: Opening?
    var openError: String?
    var kind: String?
    /// The TV takes a remote's keys, volume and text from the phone.
    var keys: Bool?
    var typing: Typing?
    /// The pages the TV's profile shows. Missing on a TV that doesn't say.
    var pages: [String]?
    /// Extras this TV has: hold, cancel, show, channel.
    var can: [String]?
    /// Phone time at which `player.position` was true. Set on arrival, never sent by the TV.
    var sampled: Date?

    /// The TV's position right now, worked out from the last answer.
    func position(at date: Date = .now) -> Double {
        guard let player else { return 0 }
        guard !player.paused, player.buffering != true, let sampled else { return player.position }
        let moved = player.position + max(0, date.timeIntervalSince(sampled)) * (player.rate ?? 1)
        return player.duration > 0 ? min(moved, player.duration) : moved
    }
}

enum TVRemoteError: LocalizedError, Equatable {
    case unreachable, notPaired, wrongCode, codeExpired, nothingPlaying, refused(String), server(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: "The TV isn't answering. Open Pier on it and check both are on the same Wi-Fi."
        case .notPaired: "This iPhone isn't paired with the TV any more. Pair it again."
        case .wrongCode: "That code didn't match. Check the number on the TV."
        case .codeExpired: "That code has run out. Choose the TV again for a new one."
        case .refused(let message): message
        case .nothingPlaying: "Nothing is playing on the TV."
        case .server(429): "Too many tries. Wait a minute, then pair again."
        case .server(let code): "The TV couldn't do that (\(code))."
        }
    }
}

/// The TV's HTTP API. Values only; safe to use from any actor.
struct TVRemoteAPI: Sendable {
    var host: String
    var port: Int
    var token: String?

    init(host: String, port: Int, token: String? = nil) {
        self.host = host
        self.port = port
        self.token = token
    }
    init(_ target: TVRemoteTarget) { self.init(host: target.host, port: target.port, token: target.token) }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    private func call(_ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil,
                      timeout: TimeInterval = 6) async throws -> Data {
        var parts = URLComponents()
        parts.scheme = "http"
        parts.host = host
        parts.port = port
        parts.path = "/remote/v1" + path
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw TVRemoteError.unreachable }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw TVRemoteError.unreachable
        }
        struct Problem: Codable { var error: String?; var message: String? }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let problem = (200..<300).contains(status) ? nil : try? JSONDecoder().decode(Problem.self, from: data)
        if let message = problem?.message, !message.isEmpty { throw TVRemoteError.refused(message) }
        switch status {
        case 200..<300: return data
        case 401: throw TVRemoteError.notPaired
        case 403: throw problem?.error == "expired" ? TVRemoteError.codeExpired : .wrongCode
        case 409: throw TVRemoteError.nothingPlaying
        case let code: throw TVRemoteError.server(code)
        }
    }

    private func state(from data: Data) throws -> TVRemoteState {
        guard var state = try? JSONDecoder().decode(TVRemoteState.self, from: data) else { throw TVRemoteError.server(0) }
        let now = Date()
        // Trust the TV's clock only when it roughly agrees with the phone's.
        let age = state.player?.at.map { now.timeIntervalSince1970 - $0 / 1000 } ?? 0
        state.sampled = now.addingTimeInterval((0...3).contains(age) ? -age : 0)
        return state
    }

    /// `sync` is missing on a screen that can't keep things in sync yet.
    struct Info: Codable { var app: String; var api: Int; var id: String; var name: String; var sync: Int?; var kind: String? }

    func info() async throws -> Info {
        guard let info = try? JSONDecoder().decode(Info.self, from: await call("/info")) else { throw TVRemoteError.unreachable }
        return info
    }

    func startPairing(deviceId: String, deviceName: String) async throws {
        _ = try await call("/pair/start", body: ["deviceId": deviceId, "deviceName": deviceName])
    }

    struct Paired: Codable { var token: String; var key: String? }

    /// `key` is this phone's own, which lets the two exchange channel lists and keys later.
    func finishPairing(deviceId: String, code: String, key: String?) async throws -> Paired {
        var body = ["deviceId": deviceId, "code": code]
        body["key"] = key
        let data = try await call("/pair/finish", body: body)
        guard let paired = try? JSONDecoder().decode(Paired.self, from: data), !paired.token.isEmpty else { throw TVRemoteError.server(0) }
        return paired
    }

    /// One request of the link between stores. Gives back whatever the screen answered, with its status.
    func link(_ path: String, body: Data? = nil) async throws -> (status: Int, data: Data) {
        guard let url = URL(string: "http://\(host):\(port)/remote/v1\(path)") else { throw TVRemoteError.unreachable }
        var request = URLRequest(url: url, timeoutInterval: 12)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        do {
            let (data, response) = try await Self.session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw TVRemoteError.unreachable
        }
    }

    /// Waits up to `wait` seconds for something to change after `since`; answers at once without `since`.
    func state(since: Int? = nil, wait: Int = 25) async throws -> TVRemoteState {
        var query: [URLQueryItem] = []
        if let since { query = [.init(name: "since", value: String(since)), .init(name: "wait", value: String(wait))] }
        return try state(from: await call("/state", query: query, timeout: since == nil ? 6 : Double(wait) + 8))
    }

    func command(_ name: String, value: Double? = nil, id: String? = nil, text: String? = nil) async throws -> TVRemoteState {
        var body: [String: Any] = ["command": name]
        if let value { body["value"] = value }
        if let id { body["id"] = id }
        if let text { body["text"] = text }
        return try state(from: await call("/command", body: body))
    }

    func open(type: String, id: String, name: String, poster: String?, videoId: String?, position: Double?) async throws {
        var body: [String: Any] = ["type": type, "id": id, "name": name]
        if let poster { body["poster"] = poster }
        if let videoId { body["videoId"] = videoId }
        if let position, position > 0 { body["position"] = position }
        _ = try await call("/open", body: body)
    }

    /// Opens a title's page without playing it.
    func show(type: String, id: String, name: String, poster: String?) async throws {
        var body: [String: Any] = ["type": type, "id": id, "name": name, "show": true]
        if let poster { body["poster"] = poster }
        _ = try await call("/open", body: body)
    }

    /// Tunes the TV to its own channel of this name. No address is sent: it can hold a playlist's password.
    func openChannel(name: String, guideID: String?) async throws {
        var body: [String: Any] = ["type": "channel", "name": name]
        if let guideID { body["id"] = guideID }
        _ = try await call("/open", body: body)
    }

    /// `action` is sync, open or extensions; TVMangaLink knows what goes in and comes out.
    func manga(_ action: String, body: [String: Any], timeout: TimeInterval = 10) async throws -> Data {
        try await call("/manga/" + action, body: body, timeout: timeout)
    }
}

/// The paired screens, in a keychain group the extension can read too.
enum TVRemoteVault {
    /// The one the remote controls, on its own: the extension and older versions know only this.
    private static let selectedAccount = "tvRemoteTarget"
    private static let allAccount = "tvRemoteTargets"
    private static let sharedGroup = Bundle.main.object(forInfoDictionaryKey: "HarborSharedKeychainGroup") as? String

    /// The shared group, or the app's own when the signature has no shared one (installed with AltStore, Sideloadly, ...).
    /// The lock screen extension can't read the latter, but the remote in the app works.
    private static let group: String? = {
        guard let sharedGroup else { return nil }
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "io.github.dynnx.harbor.tvremote",
                                    kSecAttrAccount as String: selectedAccount,
                                    kSecAttrAccessGroup as String: sharedGroup]
        return SecItemCopyMatching(probe as CFDictionary, nil) == errSecMissingEntitlement ? nil : sharedGroup
    }()

    private static func base(_ account: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "io.github.dynnx.harbor.tvremote",
                                    kSecAttrAccount as String: account]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    private static func read<T: Decodable>(_ account: String) -> T? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult
    private static func write(_ value: (some Encodable)?, _ account: String) -> Bool {
        SecItemDelete(base(account) as CFDictionary)
        guard let value, let data = try? JSONEncoder().encode(value) else { return value == nil }
        var add = base(account)
        add[kSecValueData as String] = data
        // Readable while the phone is locked, so the lock screen's buttons work.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> TVRemoteTarget? { read(selectedAccount) }
    @discardableResult
    static func save(_ target: TVRemoteTarget?) -> Bool { write(target, selectedAccount) }

    /// Every paired screen. Before there could be several there was only the one.
    static func loadAll() -> [TVRemoteTarget] {
        let all: [TVRemoteTarget] = read(allAccount) ?? []
        guard let selected = load(), !all.contains(where: { $0.id == selected.id }) else { return all }
        return all + [selected]
    }
    static func saveAll(_ targets: [TVRemoteTarget]) { write(targets.isEmpty ? nil : targets, allAccount) }
}
