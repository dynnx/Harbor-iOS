// Vendored from Subling (ios/Subling/Runtime/WebScheme.swift); see Harbor/Subling/README.md. Changes are marked "Harbor:".
import Foundation
import UniformTypeIdentifiers
import WebKit

/// Serves the bundled web code (the "Web" folder, built by `npm run build:ios`) at
/// `subling://app/<path>`: the engine page, Reader, Settings and Library, with their scripts.
/// One origin for all of them, like an extension's own pages.
final class WebScheme: NSObject, WKURLSchemeHandler {
    static let scheme = "subling"
    static let host = "app"
    /// (resourceURL: the bundle itself on iPhone, Contents/Resources in a Mac app.)
    static var root: URL { (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("SublingWeb", isDirectory: true) } // Harbor: folder name

    static func url(_ path: String) -> URL {
        URL(string: "\(scheme)://\(host)/" + path.drop(while: { $0 == "/" }))!
    }

    /// The bundled file behind a subling:// address, or nil.
    static func file(for url: URL) -> URL? {
        guard url.scheme == scheme, url.host == host else { return nil }
        let path = url.path.removingPercentEncoding ?? url.path
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.contains(".."), !parts.isEmpty else { return nil }
        let file = parts.reduce(root) { $0.appendingPathComponent($1) }
        return file.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) ? file : nil
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let file = Self.file(for: url), let data = try? Data(contentsOf: file) else {
            let res = HTTPURLResponse(url: task.request.url ?? Self.url(""), statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/plain"])!
            task.didReceive(res)
            task.didReceive(Data("Not found".utf8))
            task.didFinish()
            return
        }
        let type = Self.mime(file.pathExtension)
        var headers = [
            "Content-Type": type,
            "Content-Length": String(data.count),
            "Cache-Control": "no-cache",
        ]
        if type.hasPrefix("text/html") { headers["Content-Security-Policy"] = Self.csp }
        let res = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(res)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    /// The pages here can reach the app's storage (the sync token too) through the `sl` handler, so,
    /// like an extension's pages in a browser, they run only their own script files: no inline
    /// scripts, `on…=` attributes, `javascript:` links or plugins, whatever text ends up in a page.
    /// (The shim and the app's own calls are user scripts, which this doesn't affect.)
    static let csp = "script-src 'self' \(scheme):; object-src 'none'; base-uri 'none'"

    static func mime(_ ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "woff2": return "font/woff2"
        default: return UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}
