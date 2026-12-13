// Vendored from Subling (ios/Subling/Runtime/StorageStore.swift); see Harbor/Subling/README.md. Changes are marked "Harbor:".
import Foundation

/// The extension's `chrome.storage` (local, sync, session) for the whole app: the engine, the
/// Watch browser's content scripts, the extension pages and the native screens all read and write
/// this one store. Values are kept as the JSON text JavaScript wrote, so nothing is lost or
/// reformatted on the way. `local` and `sync` are saved to a file in Application Support a moment
/// after each change; `session` lives while the app runs.
///
/// A saved file that can't be read is never written over: one that can't be decoded is kept aside
/// (`subling-storage.unreadable-<time>.json`), and one that can't be opened yet (its data protection
/// before the first unlock) is read again before the next save, with this session's changes on top.
@MainActor
final class StorageStore {
    static let areas = ["local", "sync", "session"]

    /// area → key → JSON text
    private(set) var data: [String: [String: String]] = ["local": [:], "sync": [:], "session": [:]]
    /// Called after every change with the area and the keys that changed.
    var observers: [(String, Set<String>) -> Void] = []

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?
    private let ephemeral: Bool
    /// The saved file exists but couldn't be opened: not written until it has been read.
    private(set) var loadPending = false
    /// Keys changed while `loadPending` (area → keys), laid over the file once it is read.
    private var touched: [String: Set<String>] = [:]

    init(fileURL: URL? = nil, ephemeral: Bool = false) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Harbor: Subling's words, cards and settings stay apart from Harbor's own files.
        let dir = support.appendingPathComponent("Subling", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? dir.appendingPathComponent("subling-storage.json")
        self.ephemeral = ephemeral
        guard !ephemeral else { return }
        switch Self.read(self.fileURL) {
        case .loaded(let saved): for a in ["local", "sync"] { data[a] = saved[a] ?? [:] }
        case .missing: break
        case .unopenable: loadPending = true
        case .undecodable: setAside()
        }
    }

    private enum ReadResult {
        case loaded([String: [String: String]]), missing, unopenable, undecodable
    }

    private static func read(_ url: URL) -> ReadResult {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let raw = try? Data(contentsOf: url) else { return .unopenable }
        guard let saved = try? JSONDecoder().decode([String: [String: String]].self, from: raw) else { return .undecodable }
        return .loaded(saved)
    }

    /// Keeps a file that can't be decoded next to the new one instead of replacing it.
    private func setAside() {
        let stamp = Int(Date().timeIntervalSince1970)
        let name = fileURL.deletingPathExtension().lastPathComponent + ".unreadable-\(stamp)." + fileURL.pathExtension
        try? FileManager.default.moveItem(at: fileURL, to: fileURL.deletingLastPathComponent().appendingPathComponent(name))
    }

    /// Reads the file that couldn't be opened at start, keeping what changed since on top.
    /// False while it still can't be read.
    private func finishLoading() -> Bool {
        guard loadPending else { return true }
        let saved: [String: [String: String]]
        switch Self.read(fileURL) {
        case .unopenable: return false
        case .loaded(let s): saved = s
        case .missing: saved = [:]
        case .undecodable:
            setAside()
            saved = [:]
        }
        loadPending = false
        let changed = touched
        touched = [:]
        for a in ["local", "sync"] {
            var merged = saved[a] ?? [:]
            for k in changed[a] ?? [] { merged[k] = data[a]?[k] }
            let before = data[a] ?? [:]
            data[a] = merged
            let keys = Set(before.keys).union(merged.keys).filter { before[$0] != merged[$0] }
            if !keys.isEmpty { for o in observers { o(a, keys) } }
        }
        return true
    }

    // MARK: reads

    func text(_ area: String, _ key: String) -> String? { data[area]?[key] }

    func value(_ area: String, _ key: String) -> JSONValue? {
        guard let t = data[area]?[key] else { return nil }
        return try? JSONValue.parse(Data(t.utf8))
    }

    func keys(_ area: String) -> [String] { Array((data[area] ?? [:]).keys) }

    /// `{ "key": <value>, … }` for these keys (all when nil), as JSON text.
    func getJSON(_ area: String, keys: [String]?) -> String {
        let a = data[area] ?? [:]
        let list = keys ?? Array(a.keys)
        var parts: [String] = []
        parts.reserveCapacity(list.count)
        for k in list { if let v = a[k] { parts.append(Self.quote(k) + ":" + v) } }
        return "{" + parts.joined(separator: ",") + "}"
    }

    // MARK: writes (each returns the onChanged payload as JSON text, or nil when nothing changed)

    func set(_ area: String, items: [String: String]) -> String? {
        guard Self.areas.contains(area) else { return nil }
        var a = data[area] ?? [:]
        var changes: [String] = []
        var keys = Set<String>()
        for (k, v) in items {
            let old = a[k]
            if old == v { continue }
            a[k] = v
            keys.insert(k)
            changes.append(Self.quote(k) + ":{" + (old.map { "\"oldValue\":" + $0 + "," } ?? "") + "\"newValue\":" + v + "}")
        }
        guard !changes.isEmpty else { return nil }
        data[area] = a
        didChange(area, keys)
        return "{" + changes.joined(separator: ",") + "}"
    }

    func remove(_ area: String, keys list: [String]) -> String? {
        guard var a = data[area] else { return nil }
        var changes: [String] = []
        var keys = Set<String>()
        for k in list {
            guard let old = a.removeValue(forKey: k) else { continue }
            keys.insert(k)
            changes.append(Self.quote(k) + ":{\"oldValue\":" + old + "}")
        }
        guard !changes.isEmpty else { return nil }
        data[area] = a
        didChange(area, keys)
        return "{" + changes.joined(separator: ",") + "}"
    }

    func clear(_ area: String) -> String? { remove(area, keys: keys(area)) }

    private func didChange(_ area: String, _ keys: Set<String>) {
        if loadPending, area != "session" { touched[area, default: []].formUnion(keys) }
        if area != "session" { scheduleSave() }
        for o in observers { o(area, keys) }
    }

    // MARK: saving

    private func scheduleSave() {
        guard !ephemeral else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Writes now (the app is going to the background).
    func save() {
        guard !ephemeral else { return }
        saveTask?.cancel()
        saveTask = nil
        guard finishLoading() else { return }
        let snapshot = ["local": data["local"] ?? [:], "sync": data["sync"] ?? [:]]
        let url = fileURL
        guard let out = try? JSONEncoder().encode(snapshot) else { return }
        try? out.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        out.reserveCapacity(s.utf8.count + 2)
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{2028}": out += "\\u2028"
            case "\u{2029}": out += "\\u2029"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}
