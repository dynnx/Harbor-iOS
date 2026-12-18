import Foundation

/// An EPUB 2 or 3 book, read from its .epub file.
final class EpubBook: Sendable {
    struct Part: Hashable, Sendable {
        var href: String
        var title: String?
        /// Files read on after this one, on the same page.
        var more: [String] = []
    }
    struct Chapter: Hashable, Identifiable, Sendable {
        var id: Int
        var title: String
        /// Which part it starts in, and where in that part.
        var part: Int
        var anchor: String?
        var level = 0
    }

    struct Failure: LocalizedError { var errorDescription: String? { message }; var message: String }

    let title: String
    let author: String?
    /// The files read in order.
    let parts: [Part]
    let chapters: [Chapter]
    let coverName: String?
    private let zip: ZipArchive
    private let index: [String: Int]

    init(file: URL) throws {
        guard let zip = ZipArchive(file: file) else { throw Failure(message: "This file isn't a book Harbor can open.") }
        self.zip = zip
        guard let container = zip.name(like: "META-INF/container.xml").flatMap({ zip.data($0, limit: 1 << 20) }),
              let opfName = XMLTree.parse(container)?.first("rootfile")?.attributes["full-path"].flatMap({ zip.name(like: $0) }),
              let opf = zip.data(opfName, limit: 16 << 20).flatMap(XMLTree.parse) else { throw Failure(message: "This book is damaged and can't be opened.") }
        if let rights = zip.name(like: "META-INF/encryption.xml").flatMap({ zip.data($0, limit: 4 << 20) }).flatMap(XMLTree.parse),
           rights.all("EncryptionMethod").contains(where: { !($0.attributes["Algorithm"] ?? "").lowercased().contains("obfuscation") && !($0.attributes["Algorithm"] ?? "").contains("font") }) {
            throw Failure(message: "This book is copy-protected, so it can't be opened here.")
        }
        let folder = (opfName as NSString).deletingLastPathComponent
        let metadata = opf.first("metadata")
        title = metadata?.first("title")?.text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? file.deletingPathExtension().lastPathComponent
        author = metadata?.all("creator").map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(3).joined(separator: ", ").nilIfEmpty

        struct Item { var id: String; var name: String; var type: String; var properties: String }
        var items: [String: Item] = [:]
        for i in opf.first("manifest")?.all("item") ?? [] {
            guard let id = i.attributes["id"], let href = i.attributes["href"], let name = Self.resolve(href, from: folder).flatMap({ zip.name(like: $0.path) }) else { continue }
            items[id] = Item(id: id, name: name, type: i.attributes["media-type"] ?? "", properties: i.attributes["properties"] ?? "")
        }
        let spine = opf.first("spine")
        var order: [Part] = [], seen: [String: Int] = [:]
        for ref in spine?.all("itemref") ?? [] {
            guard let item = ref.attributes["idref"].flatMap({ items[$0] }), seen[item.name] == nil,
                  item.type.contains("html") || item.type.contains("xml") || item.name.lowercased().hasSuffix("html") || item.name.lowercased().hasSuffix("htm") else { continue }
            seen[item.name] = order.count
            order.append(Part(href: item.name))
        }
        guard !order.isEmpty else { throw Failure(message: "There is nothing to read in this book.") }

        let coverId = metadata?.all("meta").first { $0.attributes["name"] == "cover" }?.attributes["content"]
        coverName = items.values.first { $0.properties.split(separator: " ").contains("cover-image") }?.name
            ?? coverId.flatMap { items[$0] }.flatMap { $0.type.hasPrefix("image/") ? $0.name : nil }
            ?? items.values.first { $0.type.hasPrefix("image/") && $0.id.lowercased().contains("cover") }?.name

        // The table of contents: EPUB 3's nav page, else EPUB 2's ncx.
        var toc: [(title: String, href: String, base: String, level: Int)] = []
        if let nav = items.values.first(where: { $0.properties.split(separator: " ").contains("nav") }), let tree = zip.data(nav.name, limit: 8 << 20).flatMap(XMLTree.parse) {
            let navs = tree.all("nav")
            let pick = navs.first { ($0.attributes["epub:type"] ?? $0.attributes["type"] ?? "").contains("toc") } ?? navs.first
            func walk(_ node: XMLTree, _ level: Int) {
                for li in node.children where li.name == "li" {
                    if let a = li.children.first(where: { $0.name == "a" }) ?? li.children.first(where: { $0.name == "span" }) {
                        if let href = a.attributes["href"] { toc.append((a.words, href, (nav.name as NSString).deletingLastPathComponent, level)) }
                    }
                    for ol in li.children where ol.name == "ol" { walk(ol, level + 1) }
                }
            }
            for ol in pick?.children ?? [] where ol.name == "ol" { walk(ol, 0) }
        }
        if toc.isEmpty, let ncx = spine?.attributes["toc"].flatMap({ items[$0] }) ?? items.values.first(where: { $0.type == "application/x-dtbncx+xml" }),
           let tree = zip.data(ncx.name, limit: 8 << 20).flatMap(XMLTree.parse) {
            func walk(_ node: XMLTree, _ level: Int) {
                for p in node.children where p.name == "navPoint" {
                    if let href = p.children.first(where: { $0.name == "content" })?.attributes["src"] {
                        toc.append((p.children.first { $0.name == "navLabel" }?.words ?? "", href, (ncx.name as NSString).deletingLastPathComponent, level))
                    }
                    walk(p, level + 1)
                }
            }
            if let map = tree.first("navMap") { walk(map, 0) }
        }
        var list: [Chapter] = []
        for t in toc.prefix(5000) {
            guard let target = Self.resolve(t.href, from: t.base), let part = zip.name(like: target.path).flatMap({ seen[$0] }) else { continue }
            if order[part].title == nil, target.anchor == nil || list.last?.part != part { order[part].title = t.title.nilIfEmpty }
            list.append(Chapter(id: list.count, title: t.title.nilIfEmpty ?? "Chapter \(list.count + 1)", part: part, anchor: target.anchor, level: min(t.level, 3)))
        }
        if list.isEmpty {
            // An empty contents page would open the book on a blank screen.
            let blank = Set(items.values.filter { $0.properties.split(separator: " ").contains("nav") }.map(\.name))
            if order.contains(where: { !blank.contains($0.href) }) { order.removeAll { blank.contains($0.href) } }
            order = Self.joinScans(order)
            seen = [:]
            for (i, p) in order.enumerated() { for name in [p.href] + p.more { seen[name] = i } }
            list = order.indices.map { Chapter(id: $0, title: order[$0].title ?? (order.count == 1 ? "Start" : "Part \($0 + 1)"), part: $0) }
        }
        parts = order
        chapters = list
        index = seen
    }

    /// The Internet Archive makes a file of every scanned page. Read one by one they'd be hundreds of tiny chapters, so twenty go together.
    private static func joinScans(_ order: [Part]) -> [Part] {
        func page(_ p: Part) -> Int? {
            let name = ((p.href as NSString).lastPathComponent as NSString).deletingPathExtension
            return name.hasPrefix("page_") ? Int(name.dropFirst(5)) : nil
        }
        guard order.count > 20, order.filter({ page($0) != nil }).count * 10 > order.count * 9 else { return order }
        var out: [Part] = [], first = 0, count = 0
        for p in order {
            guard let n = page(p) else { out.append(p); count = 0; continue }
            if count == 0 || count == 20 { out.append(p); first = n; count = 1 } else { out[out.count - 1].more.append(p.href); count += 1 }
            out[out.count - 1].title = first == n ? "Page \(n)" : "Pages \(first) to \(n)"
        }
        return out
    }

    func partIndex(_ href: String) -> Int? {
        if let hit = index[href] { return hit }
        let low = href.lowercased()
        return parts.firstIndex { $0.href.lowercased() == low } ?? parts.firstIndex { $0.href.lowercased().hasSuffix("/" + low) || low.hasSuffix("/" + $0.href.lowercased()) }
    }

    /// The chapter a place falls in. Anchors inside a part can't be told apart without laying it out, so the first one is named.
    func chapter(at part: Int) -> Chapter? { chapters.first { $0.part == part } ?? chapters.last { $0.part < part } }

    /// A part as safe HTML. Pictures become "<scheme>://book/<path>", links inside the book "<scheme>://part/<n>#<anchor>".
    func html(part n: Int, scheme: String) -> String {
        let missing = "<p>This part of the book is missing.</p>"
        guard parts.indices.contains(n) else { return missing }
        let files = ([parts[n].href] + parts[n].more).compactMap { html(file: $0, part: n, scheme: scheme) }
        return files.isEmpty ? missing : files.joined(separator: "\n")
    }

    private func html(file: String, part n: Int, scheme: String) -> String? {
        guard let data = zip.data(file, limit: 24 << 20) else { return nil }
        let folder = (file as NSString).deletingLastPathComponent
        // The Internet Archive puts this above every scanned page, however good its text is.
        let text = Self.decode(data).replacingOccurrences(of: "<b>The text on this page is estimated to be only [0-9.]+% accurate</b>", with: "", options: .regularExpression)
        return BookHTML.clean(text, picture: { src in
            guard let name = Self.resolve(src, from: folder).flatMap({ self.zip.name(like: $0.path) }) else { return nil }
            return "\(scheme)://book/" + name.split(separator: "/").map { OwnServerHTTP.encode(String($0)) }.joined(separator: "/")
        }, link: { href in
            if href.hasPrefix("#") { return "\(scheme)://part/\(n)#" + OwnServerHTTP.encode(String(href.dropFirst())) }
            guard let target = Self.resolve(href, from: folder), let part = self.zip.name(like: target.path).flatMap({ self.index[$0] }) else { return nil }
            return "\(scheme)://part/\(part)" + (target.anchor.map { "#" + OwnServerHTTP.encode($0) } ?? "")
        }).html
    }

    /// Only pictures are handed out.
    func picture(_ path: String) -> (data: Data, type: String)? {
        guard let name = zip.name(like: path), let data = zip.data(name, limit: 40 << 20), let type = Self.pictureType(data) else { return nil }
        return (data, type)
    }
    var cover: Data? { coverName.flatMap { zip.data($0, limit: 40 << 20) } }

    static func pictureType(_ d: Data) -> String? {
        let h = [UInt8](d.prefix(12))
        guard h.count == 12 else { return nil }
        if h[0] == 0xFF, h[1] == 0xD8 { return "image/jpeg" }
        if h[0] == 0x89, h[1] == 0x50 { return "image/png" }
        if h[0] == 0x47, h[1] == 0x49, h[2] == 0x46 { return "image/gif" }
        if h[0] == 0x52, h[1] == 0x49, h[8] == 0x57, h[9] == 0x45 { return "image/webp" }
        if h[4] == 0x66, h[5] == 0x74, h[6] == 0x79, h[7] == 0x70 { return "image/avif" }
        return nil
    }

    static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) ?? "" }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
    }

    /// A link inside the book as a path from its top, or nil when it leads out of it.
    static func resolve(_ href: String, from folder: String) -> (path: String, anchor: String?)? {
        let raw = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("//") || raw.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil { return nil }
        let split = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let file = (split[0].split(separator: "?", omittingEmptySubsequences: false).first.map(String.init) ?? "")
        let path = file.removingPercentEncoding ?? file
        guard !path.isEmpty else { return nil }
        var out = path.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for piece in path.split(separator: "/").map(String.init) {
            if piece == "." { continue }
            if piece == ".." { if out.isEmpty { return nil }; out.removeLast(); continue }
            out.append(piece)
        }
        let anchor = split.count > 1 ? split[1].removingPercentEncoding ?? split[1] : nil
        return (out.joined(separator: "/"), anchor?.nilIfEmpty)
    }
}

/// A small XML document in memory.
final class XMLTree: NSObject, XMLParserDelegate {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XMLTree] = []
    private(set) var text = ""
    private var stack: [XMLTree] = []

    private init(_ name: String, _ attributes: [String: String]) { self.name = name; self.attributes = attributes }

    static func parse(_ data: Data) -> XMLTree? {
        let root = XMLTree("", [:])
        root.stack = [root]
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = root
        _ = parser.parse()
        root.stack = []
        return root.children.isEmpty ? nil : root
    }

    /// All below this one with the name, whatever their prefix.
    func all(_ name: String) -> [XMLTree] { children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }
    func first(_ name: String) -> XMLTree? {
        for c in children { if c.name == name { return c }; if let hit = c.first(name) { return hit } }
        return nil
    }
    /// The text of this and everything in it, on one line.
    var words: String {
        func gather(_ n: XMLTree) -> String { n.text + n.children.map { gather($0) }.joined(separator: " ") }
        return gather(self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        guard stack.count < 400 else { return parser.abortParsing() }
        let node = XMLTree(name.split(separator: ":").last.map(String.init) ?? name, attributes)
        stack.last?.children.append(node)
        stack.append(node)
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { if stack.count > 1 { stack.removeLast() } }
    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
}
