import Foundation

/// One page of an OPDS catalog, 1.2 (Atom) or 2.0 (JSON), read into the same shape. Links are made whole against
/// the page's own address.
struct OPDSFeed {
    struct Link { var rel: String; var type: String; var href: URL; var title: String?; var count: Int?; var lastRead: Int?
        /// The address as written, for templates that aren't valid addresses yet.
        var template: String }
    struct Entry {
        var id: String
        var title: String
        var author: String?
        var summary: String?
        var links: [Link] = []

        var cover: URL? {
            links.first { $0.rel == "http://opds-spec.org/image/thumbnail" || $0.rel == "x-stanza-cover-image-thumbnail" }?.href
                ?? links.first { $0.rel == "http://opds-spec.org/image" || $0.rel == "http://opds-spec.org/cover" || $0.rel == "x-stanza-cover-image" || $0.rel == "cover" }?.href
        }
        /// Where the entry leads, when it is a shelf and not a book.
        var folder: URL? {
            guard !isPublication else { return nil }
            return links.first { $0.type.contains("application/atom+xml") || $0.type.contains("application/opds+json") || $0.rel == "subsection" || $0.rel == "navigation" }?.href
                ?? links.first { !$0.rel.contains("image") && !$0.rel.contains("cover") && $0.rel != "self" && $0.rel != "alternate" }?.href
        }
        private func acquisition(_ types: [String], _ ends: [String]) -> Link? {
            links.first { l in l.rel.contains("opds-spec.org/acquisition") && !l.rel.hasSuffix("/buy") && !l.rel.hasSuffix("/borrow") && !l.rel.hasSuffix("/subscribe") && !l.rel.hasSuffix("/sample")
                && (types.contains { l.type.hasPrefix($0) } || ends.contains { l.href.path.lowercased().hasSuffix($0) }) }
        }
        var epub: Link? { acquisition(["application/epub+zip"], [".epub"]) }
        var comicFile: Link? { acquisition(["application/vnd.comicbook+zip", "application/x-cbz", "application/zip"], [".cbz", ".zip"]) }
        var stream: Link? { links.first { $0.rel == "http://vaemendis.net/opds-pse/stream" && ($0.count ?? 0) > 0 && $0.template.contains("{pageNumber}") } }
        /// A readium manifest listing the pages.
        var pageManifest: Link? { links.first { $0.type.hasPrefix("application/divina+json") } }
        var isPublication: Bool { links.contains { $0.rel.contains("opds-spec.org/acquisition") || $0.rel == "http://vaemendis.net/opds-pse/stream" } || pageManifest != nil }
        var isComic: Bool { stream != nil || pageManifest != nil || (comicFile != nil && epub == nil) }
    }

    var title = ""
    var entries: [Entry] = []
    var next: URL?
    /// A template, or the address of an OpenSearch description.
    var search: Link?

    static func parse(_ data: Data, type: String?, at url: URL) -> OPDSFeed? {
        let start = data.first { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 || $0 == 0xEF || $0 == 0xBB || $0 == 0xBF) }
        return start == UInt8(ascii: "{") ? json(data, at: url) : OPDSAtomReader.read(data, at: url)
    }

    static func resolve(_ href: String, _ base: URL) -> URL? {
        let h = href.trimmingCharacters(in: .whitespacesAndNewlines)
        // Braces and spaces aren't allowed in an address but turn up in templates and file names.
        let safe = h.replacingOccurrences(of: "{", with: "%7B").replacingOccurrences(of: "}", with: "%7D").replacingOccurrences(of: " ", with: "%20")
        return URL(string: safe, relativeTo: base)?.absoluteURL
    }

    // MARK: 2.0

    private static func json(_ data: Data, at url: URL) -> OPDSFeed? {
        let root = J.object(try? JSONSerialization.jsonObject(with: data))
        guard root["metadata"] != nil, root["navigation"] != nil || root["publications"] != nil || root["groups"] != nil || root["links"] != nil else { return nil }
        var feed = OPDSFeed(title: J.text(J.object(root["metadata"])["title"]) ?? "")
        let links = J.list(root["links"]).flatMap { jsonLinks($0, url) }
        feed.next = links.first { $0.rel == "next" }?.href
        feed.search = links.first { $0.rel == "search" }
        func take(_ o: JSONObject) {
            for n in J.list(o["navigation"]) {
                guard var link = jsonLinks(n, url).first else { continue }
                link.rel = "subsection"
                feed.entries.append(Entry(id: link.href.absoluteString, title: link.title ?? "Untitled", links: [link]))
            }
            for p in J.list(o["publications"]) { if let e = publication(p, url) { feed.entries.append(e) } }
        }
        take(root)
        for group in J.list(root["groups"]) { take(group) }
        var seen = Set<String>()
        feed.entries = feed.entries.filter { seen.insert($0.id).inserted }
        return feed
    }

    private static func jsonLinks(_ o: JSONObject, _ base: URL) -> [Link] {
        guard let href = J.text(o["href"]), let url = resolve(href, base) else { return [] }
        let rels = (o["rel"] as? [String]) ?? [J.text(o["rel"]) ?? ""]
        let props = J.object(o["properties"])
        return rels.map { Link(rel: $0, type: J.text(o["type"])?.lowercased() ?? "", href: url, title: J.text(o["title"]), count: J.int(props["numberOfItems"]), template: href) }
    }

    private static func publication(_ o: JSONObject, _ base: URL) -> Entry? {
        let meta = J.object(o["metadata"])
        func word(_ v: Any?) -> String? {
            if let s = J.text(v) { return s }
            let o = J.object(v)
            return J.text(o["name"]) ?? J.text(o["en"]) ?? o.values.lazy.compactMap { J.text($0) }.first
        }
        guard let title = word(meta["title"]) else { return nil }
        let authors = (meta["author"] as? [Any]) ?? [meta["author"] as Any]
        var links = J.list(o["links"]).flatMap { jsonLinks($0, base) }
        // Open catalogs sometimes leave the kind of link out.
        for i in links.indices where links[i].rel.isEmpty && links[i].type.hasPrefix("application/epub") { links[i].rel = "http://opds-spec.org/acquisition" }
        // Smallest picture that is still sharp.
        let images = J.list(o["images"])
        let image = images.filter { (J.int($0["width"]) ?? J.int($0["height"]) ?? 0) >= 300 }.min { (J.int($0["width"]) ?? 0) < (J.int($1["width"]) ?? 0) } ?? images.first
        if let image { links += jsonLinks(image, base).map { var l = $0; l.rel = "http://opds-spec.org/image/thumbnail"; return l } }
        let id = J.text(meta["identifier"]) ?? links.first { $0.rel == "self" }?.href.absoluteString ?? links.first?.href.absoluteString ?? title
        return Entry(id: id, title: title, author: authors.compactMap(word).prefix(3).joined(separator: ", ").nilIfEmpty, summary: J.plain(J.text(meta["description"])), links: links)
    }

    /// Fills "{searchTerms}", "{?query}" and the optional parts of a search address.
    static func fill(_ template: String, query: String) -> String {
        let q = OwnServerHTTP.encode(query)
        var out = template.replacingOccurrences(of: "{searchTerms}", with: q)
        if let r = out.range(of: "\\{\\?[^}]*\\}", options: .regularExpression) {
            let names = out[r].dropFirst(2).dropLast().split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "* ")) }
            let name = names.first { ["query", "q", "searchterms", "search"].contains($0.lowercased()) } ?? names.first ?? "query"
            out.replaceSubrange(r, with: (out.contains("?") && !out[r].hasPrefix("{?") ? "&" : "?") + "\(name)=\(q)")
        }
        out = out.replacingOccurrences(of: "{startPage?}", with: "1").replacingOccurrences(of: "{startIndex?}", with: "0").replacingOccurrences(of: "{count?}", with: "50")
        return out.replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
    }
}

/// Reads an Atom feed, and the small OpenSearch file that says how to search one.
private final class OPDSAtomReader: NSObject, XMLParserDelegate {
    private var feed = OPDSFeed()
    private var entry: OPDSFeed.Entry?
    private var authors: [String] = []
    private var text = ""
    private var inAuthor = false
    private var isFeed = false
    private var summary: (String, isContent: Bool)?
    private let base: URL

    private init(base: URL) { self.base = base }

    static func read(_ data: Data, at url: URL) -> OPDSFeed? {
        let reader = OPDSAtomReader(base: url)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        _ = parser.parse()
        return reader.isFeed ? reader.feed : nil
    }

    private func link(_ a: [String: String]) -> OPDSFeed.Link? {
        guard let href = a["href"], let url = OPDSFeed.resolve(href, base) else { return nil }
        // "pse:count", whatever the feed calls the prefix.
        func extra(_ name: String) -> Int? { (a["pse:" + name] ?? a.first { $0.key.hasSuffix(":" + name) }?.value).flatMap { Int($0) } }
        return .init(rel: a["rel"] ?? "", type: (a["type"] ?? "").lowercased(), href: url, title: a["title"], count: extra("count"), lastRead: extra("lastRead"), template: href)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        // Markup inside a description is only read for its words.
        if name != "link" || entry == nil || namespaceURI?.contains("Atom") != false { if !["p", "br", "div", "span", "i", "b", "em", "strong", "a"].contains(name) { text = "" } }
        switch name {
        case "feed": isFeed = true
        case "entry":
            if !isFeed { isFeed = true }     // a book's own page
            entry = .init(id: "", title: ""); authors = []; summary = nil
        case "author": inAuthor = true
        case "link":
            guard let l = link(a) else { return }
            if entry != nil { entry?.links.append(l); return }
            if l.rel == "next" { feed.next = l.href }
            if l.rel == "search", feed.search == nil || l.type.contains("atom") { feed.search = l }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(data: block, encoding: .utf8) ?? "" }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "name" where inAuthor: if !value.isEmpty { authors.append(value) }
        case "author": inAuthor = false
        case "id" where entry != nil && !inAuthor: entry?.id = value
        case "title": if entry != nil { entry?.title = value } else { feed.title = value }
        case "summary", "content":
            if entry != nil, !value.isEmpty, summary == nil || summary?.isContent == true { summary = (value, name == "content") }
        case "entry":
            guard var e = entry else { return }
            e.author = authors.prefix(3).joined(separator: ", ").nilIfEmpty
            e.summary = J.plain(summary?.0)
            if e.id.isEmpty { e.id = e.links.first?.href.absoluteString ?? e.title }
            if e.title.isEmpty { e.title = "Untitled" }
            feed.entries.append(e)
            entry = nil
        default: break
        }
    }
}

/// The `<Url>` of an OpenSearch description that answers with a feed.
final class OpenSearchReader: NSObject, XMLParserDelegate {
    private var found: (template: String, atom: Bool)?

    static func template(_ data: Data) -> String? {
        let reader = OpenSearchReader(), parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        _ = parser.parse()
        return reader.found?.template
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        guard name == "Url", let t = a["template"], t.contains("{searchTerms") else { return }
        let atom = (a["type"] ?? "").contains("atom")
        if found == nil || (atom && found?.atom == false) { found = (t, atom) }
    }
}
