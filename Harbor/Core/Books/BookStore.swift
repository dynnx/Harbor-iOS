import Foundation
import Observation

/// Something the book reader can open.
enum BookToRead: Codable, Hashable, Identifiable, Sendable {
    /// An EPUB on one of the person's servers.
    case book(BookItem)
    /// A novel read chapter by chapter from a `NovelSource`.
    case novel(NovelSummary)

    var id: String { switch self { case .book(let b): b.id; case .novel(let n): n.id } }
    var title: String { switch self { case .book(let b): b.title; case .novel(let n): n.title } }
    var author: String? { switch self { case .book(let b): b.author; case .novel(let n): n.author } }
    var cover: String? { switch self { case .book(let b): b.cover; case .novel(let n): n.cover } }
    var sourceId: String { switch self { case .book(let b): b.serverId; case .novel(let n): n.sourceId } }
}

/// A book that was opened on this phone, and where its reader is.
struct SavedBook: Codable, Hashable, Identifiable, Sendable {
    var book: BookToRead
    /// For a novel `href` is the chapter's key.
    var place: BookPlace?
    var chapter: String?
    /// Of the whole book, 0 to 1.
    var fraction = 0.0
    var finished = false
    var openedAt = Date()
    var id: String { book.id }
}

/// Books this person reads: places, downloaded files, and how the page looks.
@Observable @MainActor
final class BookStore {
    private(set) static var shared = BookStore()
    static func useActiveProfile() { shared.flush(); shared = BookStore() }
    @ObservationIgnored private let space = ProfileSpace.current
    private static let file = "books.json", lookKey = "books.look"

    /// Newest first.
    private(set) var books: [SavedBook]
    private(set) var downloading: Set<String> = []
    /// Names of the files that are here, so views notice a change.
    private(set) var files: Set<String> = []
    var look: BookLook {
        didSet { if let d = try? JSONEncoder().encode(look) { space.defaults.set(d, forKey: Self.lookKey) } }
    }
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private let folder: URL

    private init() {
        let space = ProfileSpace.current
        books = (Storage.load([SavedBook].self, from: space.file(Self.file)) ?? []).sorted { $0.openedAt > $1.openedAt }
        look = space.defaults.data(forKey: Self.lookKey).flatMap { try? JSONDecoder().decode(BookLook.self, from: $0) } ?? BookLook()
        folder = Storage.url(space.file("Books"))
        files = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    var reading: [SavedBook] { books.filter { !$0.finished && $0.place != nil } }
    func saved(_ id: String) -> SavedBook? { books.first { $0.id == id } }

    // MARK: Places

    func move(_ book: BookToRead, to place: BookPlace, chapter: String?, fraction: Double, finished: Bool) {
        let entry = SavedBook(book: book, place: place, chapter: chapter, fraction: min(1, max(0, fraction)), finished: finished, openedAt: Date())
        if books.first?.id == book.id { books[0] = entry } else {
            books.removeAll { $0.id == book.id }
            books.insert(entry, at: 0)
        }
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.flush() }
        }
    }

    func flush() {
        saving?.cancel(); saving = nil
        Storage.save(books, to: space.file(Self.file))
    }

    /// Forgets the place and the file.
    func remove(_ id: String) {
        books.removeAll { $0.id == id }
        removeFile(id)
        flush()
    }

    // MARK: Files

    private func fileName(_ id: String) -> String { ZipArchive.stableName(id) + ".epub" }
    func isDownloaded(_ id: String) -> Bool { files.contains(fileName(id)) }

    func removeFile(_ id: String) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName(id)))
        files.remove(fileName(id))
    }

    /// The book's file, fetched from its server the first time.
    func epub(_ book: BookItem) async throws -> URL {
        let name = fileName(book.id), file = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let server = OwnServerStore.shared.books(book.serverId) else {
            throw OwnServerError(kind: .missing, message: "The server this book came from is no longer added.")
        }
        downloading.insert(book.id)
        defer { downloading.remove(book.id) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Books can be fetched again, so they stay out of the phone's backup.
        var dir = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        try await server.download(book, to: file)
        files.insert(name)
        return file
    }
}
