import Foundation
import Observation

/// Optional Stremio account: pulls the account's addons and library, and mirrors progress back.
@MainActor
@Observable
final class StremioAccount {
    private(set) static var shared = StremioAccount()
    static func useActiveProfile() { shared = StremioAccount() }
    @ObservationIgnored private let space = ProfileSpace.current
    private static let api = "https://api.strem.io/api"

    private(set) var email: String?
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    var lastError: String?
    var syncLibrary: Bool { didSet { space.defaults.set(syncLibrary, forKey: "stremio.syncLibrary") } }

    @ObservationIgnored private var authKey: String?
    /// Raw library items exactly as the API returned them, so pushes never drop fields we don't model.
    @ObservationIgnored private var rawItems: [String: [String: Any]] = [:]

    var isSignedIn: Bool { authKey != nil }

    private init() {
        authKey = Keychain.get(ProfileSpace.current.vault("stremio.authKey"))
        email = ProfileSpace.current.defaults.string(forKey: "stremio.email")
        syncLibrary = ProfileSpace.current.defaults.object(forKey: "stremio.syncLibrary") as? Bool ?? true
        lastSync = ProfileSpace.current.defaults.object(forKey: "stremio.lastSync") as? Date
        if let data = try? Data(contentsOf: Storage.url(ProfileSpace.current.file("stremio-library.json"))),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for item in arr { if let id = item["_id"] as? String { rawItems[id] = item } }
        }
    }

    struct APIError: LocalizedError { let message: String; var errorDescription: String? { message } }

    private func call(_ path: String, _ body: [String: Any]) async throws -> Any {
        guard let url = URL(string: "\(Self.api)/\(path)") else { throw HTTPError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 25
        let (data, _) = try await HTTP.session.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError(message: "Stremio sent an unexpected response.")
        }
        if let err = json["error"] as? [String: Any] {
            throw APIError(message: (err["message"] as? String) ?? "Stremio rejected the request.")
        }
        return json["result"] ?? NSNull()
    }

    // MARK: Session

    func signIn(email: String, password: String) async throws {
        let result = try await call("login", ["type": "Login", "email": email, "password": password, "facebook": false])
        guard let dict = result as? [String: Any], let key = dict["authKey"] as? String else {
            throw APIError(message: "Sign-in failed. Check your email and password.")
        }
        authKey = key
        Keychain.set(key, for: space.vault("stremio.authKey"))
        let userEmail = (dict["user"] as? [String: Any])?["email"] as? String ?? email
        self.email = userEmail
        space.defaults.set(userEmail, forKey: "stremio.email")
        await sync()
    }

    /// The sign-in as `key|stremio` in the sealed sync file. The password never leaves; only the session key does.
    var sharedSession: LinkValue? {
        guard let authKey else { return nil }
        return .object(email.map { ["authKey": .string(authKey), "email": .string($0)] } ?? ["authKey": .string(authKey)])
    }
    func adoptShared(_ value: LinkValue) {
        guard let key = value["authKey"]?.token, key != authKey else { return }
        authKey = key
        Keychain.set(key, for: space.vault("stremio.authKey"))
        email = value["email"]?.text(200)
        if let email { space.defaults.set(email, forKey: "stremio.email") } else { space.defaults.removeObject(forKey: "stremio.email") }
        Task { await sync() }
    }

    func signOut() {
        if let key = authKey { Task { _ = try? await call("logout", ["type": "Logout", "authKey": key]) } }
        authKey = nil; email = nil; rawItems = [:]; lastSync = nil
        Keychain.set(nil, for: space.vault("stremio.authKey"))
        space.defaults.removeObject(forKey: "stremio.email")
        space.defaults.removeObject(forKey: "stremio.lastSync")
        Storage.remove(space.file("stremio-library.json"))
    }

    // MARK: Sync

    /// Pulls addons and library from the account and merges them into the local stores.
    func sync() async {
        guard let key = authKey, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }
        do {
            // Addons
            let addonResult = try await call("addonCollectionGet", ["type": "AddonCollectionGet", "authKey": key, "update": true])
            guard self === Self.shared else { return }     // someone else is watching now
            if let dict = addonResult as? [String: Any], let list = dict["addons"],
               let data = try? JSONSerialization.data(withJSONObject: list),
               let addons = try? JSONDecoder().decode([FailableBox<Addon>].self, from: data) {
                AddonStore.shared.merge(accountAddons: addons.compactMap(\.value))
            }
            // Library
            if syncLibrary {
                let result = try await call("datastoreGet", ["authKey": key, "collection": "libraryItem", "ids": [], "all": true])
                guard self === Self.shared else { return }
                if let items = result as? [[String: Any]] {
                    let before = rawItems
                    rawItems = [:]
                    for item in items { if let id = item["_id"] as? String { rawItems[id] = item } }
                    persistRaw()
                    LibraryStore.shared.merge(remote: items.compactMap(Self.entry(from:)), takenOff: items.compactMap { Self.takenOff($0, before: before) })
                }
            }
            lastSync = Date()
            space.defaults.set(lastSync, forKey: "stremio.lastSync")
        } catch {
            lastError = error.localizedDescription
            if error.localizedDescription.localizedCaseInsensitiveContains("session") { signOut() }
        }
    }

    private func persistRaw() {
        if let data = try? JSONSerialization.data(withJSONObject: Array(rawItems.values)) {
            try? data.write(to: Storage.url(space.file("stremio-library.json")), options: .atomic)
        }
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    /// A title that was in the library when last seen and was taken out of it somewhere else since.
    private static func takenOff(_ item: [String: Any], before: [String: [String: Any]]) -> String? {
        guard let id = item["_id"] as? String, item["removed"] as? Bool == true, let last = before[id], last["removed"] as? Bool == false,
              let now = (item["_mtime"] as? String).flatMap(DateParsing.parse), let then = (last["_mtime"] as? String).flatMap(DateParsing.parse), now > then else { return nil }
        return id
    }

    private static func entry(from item: [String: Any]) -> LibraryEntry? {
        guard let id = item["_id"] as? String, let type = item["type"] as? String, let name = item["name"] as? String,
              type == "movie" || type == "series" || type == "anime" else { return nil }
        let removed = item["removed"] as? Bool ?? false
        let temp = item["temp"] as? Bool ?? false
        let state = item["state"] as? [String: Any] ?? [:]
        let offset = (state["timeOffset"] as? Double ?? 0) / 1000
        let duration = (state["duration"] as? Double ?? 0) / 1000
        let lastWatched = (state["lastWatched"] as? String).flatMap(DateParsing.parse)
        let mtime = (item["_mtime"] as? String).flatMap(DateParsing.parse) ?? Date()
        let inList = !removed && !temp
        guard inList || offset > 0 else { return nil }
        var e = LibraryEntry(id: id, type: type, name: name)
        e.poster = item["poster"] as? String
        e.inWatchlist = inList
        e.addedAt = (item["_ctime"] as? String).flatMap(DateParsing.parse) ?? mtime
        e.lastWatched = lastWatched
        if offset > 0, duration > 0, let videoId = state["video_id"] as? String, !videoId.isEmpty {
            let parts = videoId.split(separator: ":")
            let season = parts.count >= 3 ? Int(parts[parts.count - 2]) : nil
            let episode = parts.count >= 3 ? Int(parts[parts.count - 1]) : nil
            let p = WatchProgress(videoId: videoId, position: offset, duration: duration, season: season,
                                  episode: episode, episodeTitle: nil, updatedAt: lastWatched ?? mtime)
            if p.fraction < LibraryStore.finishedRatio {
                e.progress = p
                e.positions[videoId] = p
            } else {
                e.watched.insert(videoId)
            }
        }
        return e
    }

    /// Mirrors one title's watchlist flag and progress to the account. Best-effort and fire-and-forget.
    /// `clears`: it was taken off Continue Watching, which the account shows as no position at all.
    func pushLibraryItem(metaId: String, clears: Bool = false) {
        guard let key = authKey, syncLibrary, let e = LibraryStore.shared.entry(metaId) else { return }
        guard e.type == "movie" || e.type == "series" else { return }
        let now = Self.iso.string(from: Date())
        var item = rawItems[metaId] ?? [
            "_id": metaId, "name": e.name, "type": e.type, "posterShape": "poster",
            "_ctime": now, "removed": true, "temp": true,
            "behaviorHints": ["defaultVideoId": NSNull(), "featuredVideoId": NSNull(), "hasScheduledVideos": false],
        ]
        var state = item["state"] as? [String: Any] ?? [
            "timeWatched": 0, "overallTimeWatched": 0, "timesWatched": 0, "flaggedWatched": 0,
            "watched": NSNull(), "noNotif": false,
        ]
        if let poster = e.poster { item["poster"] = poster }
        if e.inWatchlist {
            item["removed"] = false; item["temp"] = false
        } else if (item["temp"] as? Bool) != true {
            item["removed"] = true
        }
        if clears {
            state["timeOffset"] = 0
        } else if let p = e.progress, !p.upNext {
            state["timeOffset"] = Int(p.position * 1000)
            state["duration"] = Int(p.duration * 1000)
            state["video_id"] = p.videoId
        } else if e.type == "movie", e.watched.contains(metaId) {
            state["timeOffset"] = 0
            state["flaggedWatched"] = 1
            state["timesWatched"] = max(state["timesWatched"] as? Int ?? 0, 1)
        } else if let p = e.progress, p.upNext {
            // Stremio represents "next episode queued" as offset 1 ms on the next video.
            state["timeOffset"] = 1
            state["duration"] = 0
            state["video_id"] = p.videoId
        }
        if let lw = e.lastWatched { state["lastWatched"] = Self.iso.string(from: lw) }
        item["state"] = state
        item["_mtime"] = now
        rawItems[metaId] = item
        persistRaw()
        Task {
            _ = try? await call("datastorePut", ["authKey": key, "collection": "libraryItem", "changes": [item]])
        }
    }
}
