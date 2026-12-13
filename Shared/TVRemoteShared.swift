import Foundation
import Security

// Shared by the app and the HarborTVMedia extension: what the phone knows about Harbor on an Apple TV, and the calls
// it makes to it. The TV side of this API is HarborTV/Services/PhoneLink.

/// A paired Apple TV. The token is the secret the TV handed out when its code was typed in.
struct TVRemoteTarget: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var host: String
    var port: Int
    var token: String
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

    var rev: Int
    var player: TVRemotePlayer?
    /// Set while the TV looks for a source for something opened from the phone.
    var opening: Opening?
    var openError: String?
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
        case .unreachable: "The Apple TV isn't answering. Open Harbor on it and check both are on the same Wi-Fi."
        case .notPaired: "This iPhone isn't paired with the Apple TV any more. Pair it again."
        case .wrongCode: "That code didn't match. Check the number on the TV."
        case .codeExpired: "That code has run out. Choose the Apple TV again for a new one."
        case .refused(let message): message
        case .nothingPlaying: "Nothing is playing on the Apple TV."
        case .server(429): "Too many tries. Wait a minute, then pair again."
        case .server(let code): "The Apple TV couldn't do that (\(code))."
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

    struct Info: Codable { var app: String; var api: Int; var id: String; var name: String }

    func info() async throws -> Info {
        guard let info = try? JSONDecoder().decode(Info.self, from: await call("/info")) else { throw TVRemoteError.unreachable }
        return info
    }

    func startPairing(deviceId: String, deviceName: String) async throws {
        _ = try await call("/pair/start", body: ["deviceId": deviceId, "deviceName": deviceName])
    }

    func finishPairing(deviceId: String, code: String) async throws -> String {
        struct Answer: Codable { var token: String }
        let data = try await call("/pair/finish", body: ["deviceId": deviceId, "code": code])
        guard let token = (try? JSONDecoder().decode(Answer.self, from: data))?.token, !token.isEmpty else { throw TVRemoteError.server(0) }
        return token
    }

    /// Waits up to `wait` seconds for something to change after `since`; answers at once without `since`.
    func state(since: Int? = nil, wait: Int = 25) async throws -> TVRemoteState {
        var query: [URLQueryItem] = []
        if let since { query = [.init(name: "since", value: String(since)), .init(name: "wait", value: String(wait))] }
        return try state(from: await call("/state", query: query, timeout: since == nil ? 6 : Double(wait) + 8))
    }

    func command(_ name: String, value: Double? = nil, id: String? = nil) async throws -> TVRemoteState {
        var body: [String: Any] = ["command": name]
        if let value { body["value"] = value }
        if let id { body["id"] = id }
        return try state(from: await call("/command", body: body))
    }

    func open(type: String, id: String, name: String, poster: String?, videoId: String?, position: Double?) async throws {
        var body: [String: Any] = ["type": type, "id": id, "name": name]
        if let poster { body["poster"] = poster }
        if let videoId { body["videoId"] = videoId }
        if let position, position > 0 { body["position"] = position }
        _ = try await call("/open", body: body)
    }
}

/// The paired TV, in a keychain group the extension can read too.
enum TVRemoteVault {
    private static let account = "tvRemoteTarget"
    private static let sharedGroup = Bundle.main.object(forInfoDictionaryKey: "HarborSharedKeychainGroup") as? String

    /// The shared group, or the app's own when the signature has no shared one (installed with AltStore, Sideloadly, ...).
    /// The lock screen extension can't read the latter, but the remote in the app works.
    private static let group: String? = {
        guard let sharedGroup else { return nil }
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "io.github.dynnx.harbor.tvremote",
                                    kSecAttrAccount as String: account,
                                    kSecAttrAccessGroup as String: sharedGroup]
        return SecItemCopyMatching(probe as CFDictionary, nil) == errSecMissingEntitlement ? nil : sharedGroup
    }()

    private static var base: [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "io.github.dynnx.harbor.tvremote",
                                    kSecAttrAccount as String: account]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    static func load() -> TVRemoteTarget? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(TVRemoteTarget.self, from: data)
    }

    @discardableResult
    static func save(_ target: TVRemoteTarget?) -> Bool {
        SecItemDelete(base as CFDictionary)
        guard let target, let data = try? JSONEncoder().encode(target) else { return target == nil }
        var add = base
        add[kSecValueData as String] = data
        // Readable while the phone is locked, so the lock screen's buttons work.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
