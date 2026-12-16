import Foundation

/// Where one person's data lives. A store that belongs to a person takes `ProfileSpace.current` when it is
/// made and reads and writes through it, so anything still running after a switch keeps writing to its own person.
///
/// The first profile keeps the plain names, so everything saved before there were profiles is simply theirs.
///
/// To make a store follow the profiles:
/// 1. `private let space = ProfileSpace.current`
/// 2. `space.defaults` instead of `UserDefaults.standard`, `space.file("x.json")` with `Storage`,
///    `space.vault("x")` with the Keychain.
/// 3. `static var shared` with `static func useActiveProfile() { shared = Self.init() }`, called from
///    `ProfileStore.reopenStores()`.
struct ProfileSpace: Equatable, Sendable {
    static let firstID = "default"
    static let activeKey = "harbor.activeProfile"

    let id: String

    static var current: ProfileSpace {
        ProfileSpace(id: UserDefaults.standard.string(forKey: activeKey) ?? firstID)
    }

    var isFirst: Bool { id == Self.firstID }

    var defaults: UserDefaults {
        isFirst ? .standard : UserDefaults(suiteName: suite) ?? .standard
    }
    var suite: String { "harbor.profile.\(id)" }

    /// A file name for `Storage`.
    func file(_ name: String) -> String {
        guard !isFirst else { return name }
        let dir = Storage.url("Profiles/\(id)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return "Profiles/\(id)/\(name)"
    }

    /// A Keychain account name.
    func vault(_ name: String) -> String { isFirst ? name : "profile.\(id).\(name)" }
}

extension Notification.Name {
    /// Posted after the person watching changes.
    static let harborProfileChanged = Notification.Name("harbor.profileChanged")
}
