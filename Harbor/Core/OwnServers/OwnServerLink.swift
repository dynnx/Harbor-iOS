import Foundation

/// Own servers on the sealed part of the link between a person's devices, so a password is only typed once.
/// The names and fields are the Apple TV app's.
@MainActor
enum OwnServerLink {
    typealias Held = (server: OwnServer, secret: OwnServerSecret?)
    static let family = "key|server|"

    /// The same server on two devices, whatever each calls it.
    static func key(_ server: OwnServer, _ secret: OwnServerSecret?) -> String {
        let parts = [server.kind.rawValue, secret?.feed ?? server.base, server.usesKey ? "" : server.username ?? ""]
        return family + LinkSyncTable.stamp(Data(parts.joined(separator: "\n").utf8))
    }

    static func value(_ server: OwnServer, _ secret: OwnServerSecret) -> LinkValue {
        // What Audiobookshelf hands out for a password soon runs out and works on one device only.
        let ownToken = server.kind == .audiobookshelf && !server.usesKey
        return .object([
            "kind": .string(server.kind.rawValue), "name": .string(server.name), "address": .string(secret.feed ?? server.base),
            "username": .string(server.usesKey ? "" : server.username ?? ""), "password": .string(secret.password ?? ""),
            "key": .string(ownToken ? "" : secret.key ?? ""), "usesKey": .bool(server.usesKey),
        ])
    }

    /// Nil when one can't be used: it is then left as it is everywhere.
    static func values(_ held: [Held]) -> [String: LinkValue] {
        Dictionary(held.compactMap { h in h.secret.map { (key(h.server, $0), value(h.server, $0)) } }) { a, _ in a }
    }

    /// What changes from another device mean here.
    static func plan(_ changes: [String: LinkValue], held: [Held]) -> (remove: [String], save: [(server: OwnServer, secret: OwnServerSecret)]) {
        let known = Dictionary(held.map { (key($0.server, $0.secret), $0) }) { a, _ in a }
        var gone = changes.filter(\.value.isNull).keys.sorted().compactMap { known[$0] }
        var save: [(server: OwnServer, secret: OwnServerSecret)] = []
        for (name, value) in changes.sorted(by: { $0.key < $1.key }) where !value.isNull {
            guard var (server, secret) = read(value), key(server, secret) == name else { continue }
            var old = known[name]
            // Moved to another address: it stays the same server, with everything saved from it.
            let moved = gone.firstIndex { h in
                guard h.server.kind == server.kind, h.server.usesKey == server.usesKey else { return false }
                return server.usesKey ? h.secret?.key == secret.key : h.server.username == server.username
            }
            if old == nil, let moved { old = gone.remove(at: moved) }
            if let old {
                server.id = old.server.id
                if server.usesKey { server.username = old.server.username }
                // This device's own sign-in goes on working as long as the password is the same.
                if server.kind == .audiobookshelf, !server.usesKey, server.base == old.server.base, secret.password == old.secret?.password {
                    (secret.key, secret.refresh) = (old.secret?.key, old.secret?.refresh)
                }
                if server == old.server, secret == old.secret { continue }
            } else {
                let taken = Set(held.map(\.server.id) + save.map(\.server.id)), id = server.id
                var n = 2
                while taken.contains(server.id) { server.id = "\(id)-\(n)"; n += 1 }
            }
            save.append((server, secret))
        }
        return (gone.map(\.server.id), save)
    }

    private static func read(_ value: LinkValue) -> (server: OwnServer, secret: OwnServerSecret)? {
        guard let kind = value["kind"]?.string.flatMap(OwnServerKind.init(rawValue:)), let address = value["address"]?.text(2000),
              let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false, url.user == nil else { return nil }
        let usesKey = value["usesKey"]?.bool == true, user = usesKey ? nil : value["username"]?.text(300)
        let secret = OwnServerSecret(password: value["password"]?.text(400), key: value["key"]?.text(1000), feed: kind == .opds ? address : nil)
        guard kind == .opds || secret.password != nil || secret.key != nil else { return nil }
        let base = kind == .opds ? OwnServerHTTP.origin(url) : address
        return (OwnServer(id: OwnServer.makeId(kind, url, user: user, key: usesKey ? secret.key : nil), kind: kind, name: value["name"]?.text(120) ?? kind.name,
                          base: base, username: user, usesKey: usesKey), secret)
    }
}
