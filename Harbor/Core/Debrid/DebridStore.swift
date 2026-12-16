import Foundation
import Observation

/// The user's linked debrid services. Keys live in the Keychain; only account summaries are kept on disk.
@MainActor
@Observable
final class DebridStore {
    static let shared = DebridStore()

    enum Status: Equatable {
        case checking
        case ok
        case failed(String)
    }

    private(set) var accounts: [DebridService: DebridAccount] = [:]
    private(set) var status: [DebridService: Status] = [:]
    /// Services with a stored key, in the order they are tried.
    private(set) var linked: [DebridService] = []

    private static let cacheFile = "debrid-accounts.json"

    private init() {
        linked = DebridService.allCases.filter { Self.storedKey($0) != nil }
        if let saved = Storage.load([String: DebridAccount].self, from: Self.cacheFile) {
            for (slug, account) in saved {
                if let s = DebridService(rawValue: slug), linked.contains(s) { accounts[s] = account }
            }
        }
    }

    var hasLinked: Bool { !linked.isEmpty }

    func isLinked(_ service: DebridService) -> Bool { linked.contains(service) }

    private static func keychainName(_ s: DebridService) -> String { "debrid.\(s.rawValue)" }

    private static func storedKey(_ s: DebridService) -> String? {
        Keychain.get(keychainName(s)).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Checks the key with the service and stores it only if the service accepts it.
    func link(_ service: DebridService, key raw: String) async throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DebridError.unauthorized }
        status[service] = .checking
        do {
            let account = try await DebridClient(service: service, key: key).account()
            Keychain.set(key, for: Self.keychainName(service))
            accounts[service] = account
            status[service] = .ok
            if !linked.contains(service) { linked = DebridService.allCases.filter { $0 == service || linked.contains($0) } }
            persist()
        } catch {
            status[service] = isLinked(service) ? .failed(error.localizedDescription) : nil
            throw error
        }
    }

    /// The key itself, for a linked device the person shares keys with.
    func sharedKey(_ service: DebridService) -> String? { Self.storedKey(service) }

    /// A key that already works on a linked device. It is checked afterwards, so being offline doesn't lose it.
    func adopt(_ service: DebridService, key: String) {
        guard Self.storedKey(service) != key else { return }
        Keychain.set(key, for: Self.keychainName(service))
        if !linked.contains(service) { linked = DebridService.allCases.filter { $0 == service || linked.contains($0) } }
        persist()
        Task { await refresh() }
    }

    func unlink(_ service: DebridService) {
        Keychain.set(nil, for: Self.keychainName(service))
        accounts[service] = nil
        status[service] = nil
        linked.removeAll { $0 == service }
        persist()
    }

    /// Re-reads account details for every linked service.
    func refresh() async {
        for service in linked {
            guard let key = Self.storedKey(service) else { continue }
            status[service] = .checking
            do {
                accounts[service] = try await DebridClient(service: service, key: key).account()
                status[service] = .ok
            } catch is CancellationError {
                status[service] = nil
            } catch {
                status[service] = .failed(error.localizedDescription)
            }
        }
        persist()
    }

    private func persist() {
        var out: [String: DebridAccount] = [:]
        for (s, a) in accounts { out[s.rawValue] = a }
        Storage.save(out, to: Self.cacheFile)
    }

    /// Turns a torrent into a direct link using the linked services. Services the addon flagged as
    /// having the torrent cached go first; "not cached" on one service falls through to the next.
    func resolve(hash: String, hint: DebridFileHint, preferring flagged: [String] = []) async throws -> DebridLink {
        let order = linked.sorted { a, b in
            let fa = flagged.contains(a.rawValue), fb = flagged.contains(b.rawValue)
            return fa != fb ? fa : (linked.firstIndex(of: a) ?? 0) < (linked.firstIndex(of: b) ?? 0)
        }
        var last: Error = DebridError.notCached
        for service in order {
            guard let key = Self.storedKey(service) else { continue }
            do {
                return try await DebridClient(service: service, key: key).link(hash: hash, hint: hint)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                last = error
            }
        }
        throw last
    }
}
