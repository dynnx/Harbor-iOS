import Foundation
import Observation

/// One title saved in a custom list. Carries enough to draw a poster and open the detail page.
struct UserListItem: Codable, Hashable, Identifiable {
    var id: String          // meta id
    var type: String
    var name: String
    var poster: String?
    var background: String?
    var addedAt: Date = Date()

    init(meta: MetaItem) {
        id = meta.id; type = meta.type; name = meta.name; poster = meta.poster; background = meta.background
    }

    var meta: MetaItem { MetaItem(id: id, type: type, name: name, poster: poster, background: background) }
}

/// A user-created, named, ordered list of titles.
struct UserList: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var items: [UserListItem] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    func contains(_ metaId: String) -> Bool { items.contains { $0.id == metaId } }
}

/// Custom lists, kept apart from the watchlist. Stored as `lists.json` in Application Support.
@MainActor
@Observable
final class ListsStore {
    private(set) static var shared = ListsStore()
    static func useActiveProfile() { shared = ListsStore() }
    @ObservationIgnored private let space = ProfileSpace.current
    private static let file = "lists.json"

    private(set) var lists: [UserList] = []

    private init() {
        lists = Storage.load([UserList].self, from: ProfileSpace.current.file(Self.file)) ?? []
    }

    private func save() { Storage.save(lists, to: space.file(Self.file)) }

    private func update(_ listId: String, _ change: (inout UserList) -> Void) {
        guard let i = lists.firstIndex(where: { $0.id == listId }) else { return }
        change(&lists[i])
        lists[i].updatedAt = Date()
        save()
    }

    // MARK: Queries

    func list(_ id: String) -> UserList? { lists.first { $0.id == id } }
    func contains(_ metaId: String, in listId: String) -> Bool { list(listId)?.contains(metaId) ?? false }
    func lists(containing metaId: String) -> [UserList] { lists.filter { $0.contains(metaId) } }

    /// A name that isn't taken yet ("Favourites", "Favourites 2", …). Blank input becomes "New List".
    func availableName(_ raw: String, excluding listId: String? = nil) -> String {
        let base = raw.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "New List"
        let taken = Set(lists.filter { $0.id != listId }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    // MARK: Lists

    @discardableResult
    func create(name: String, adding meta: MetaItem? = nil) -> UserList {
        var list = UserList(name: availableName(name))
        if let meta { list.items.append(UserListItem(meta: meta)) }
        lists.insert(list, at: 0)
        save()
        return list
    }

    func rename(_ listId: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let final = availableName(trimmed, excluding: listId)
        update(listId) { $0.name = final }
    }

    /// A list as a linked device has it, or nil when it was deleted there.
    func adopt(_ listId: String, _ change: UserList?) {
        guard change != list(listId) else { return }
        if let i = lists.firstIndex(where: { $0.id == listId }) {
            if let change { lists[i] = change } else { lists.remove(at: i) }
        } else if let change { lists.append(change) }
        save()
    }

    func delete(_ listId: String) {
        lists.removeAll { $0.id == listId }
        save()
    }

    func deleteLists(at offsets: IndexSet) {
        lists.remove(atOffsets: offsets)
        save()
    }

    func moveLists(from source: IndexSet, to destination: Int) {
        lists.move(fromOffsets: source, toOffset: destination)
        save()
    }

    // MARK: Titles

    func add(_ meta: MetaItem, to listId: String) {
        update(listId) { list in
            guard !list.contains(meta.id) else { return }
            list.items.insert(UserListItem(meta: meta), at: 0)
        }
    }

    func remove(_ metaId: String, from listId: String) {
        update(listId) { $0.items.removeAll { $0.id == metaId } }
    }

    /// Adds the title if it's missing, removes it otherwise. Returns true when it ended up in the list.
    @discardableResult
    func toggle(_ meta: MetaItem, in listId: String) -> Bool {
        if contains(meta.id, in: listId) { remove(meta.id, from: listId); return false }
        add(meta, to: listId)
        return true
    }

    func removeItems(at offsets: IndexSet, from listId: String) {
        update(listId) { $0.items.remove(atOffsets: offsets) }
    }

    func moveItems(in listId: String, from source: IndexSet, to destination: Int) {
        update(listId) { $0.items.move(fromOffsets: source, toOffset: destination) }
    }
}
