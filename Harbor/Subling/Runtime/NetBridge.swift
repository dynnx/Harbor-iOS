// Vendored unchanged from Subling (ios/Subling/Runtime/NetBridge.swift); see Harbor/Subling/README.md.
import Foundation

/// `fetch` for the engine and the extension pages. A browser extension may read any site
/// (host_permissions <all_urls>); a page in a web view may not, so their http(s) requests come
/// here and go out through URLSession, without cookies (like `credentials: 'omit'`).
/// The answer carries status, headers, the final address after redirects and the body (base64).
final class NetBridge: NSObject, @unchecked Sendable {
    struct Request: Decodable {
        var id: String
        var url: String
        var method: String?
        var headers: [String: String]?
        var body: String?
        var redirect: String?
    }

    private let session: URLSession
    private let lock = NSLock()
    private var tasks: [String: Task<Void, Never>] = [:]
    /// The engine's own user agent, used when a request sets none.
    var userAgent: String?

    override init() {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 120
        c.waitsForConnectivity = false
        session = URLSession(configuration: c)
        super.init()
    }

    /// Runs one request; `reply` gets the JSON text the shim turns into a Response.
    func fetch(_ r: Request, reply: @escaping @Sendable (String) -> Void) {
        guard let url = URL(string: r.url), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            reply(#"{"error":"Bad URL"}"#)
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = (r.method ?? "GET").uppercased()
        for (k, v) in r.headers ?? [:] { req.setValue(v, forHTTPHeaderField: k) }
        if req.value(forHTTPHeaderField: "User-Agent") == nil, let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        if let b = r.body, let d = Data(base64Encoded: b) { req.httpBody = d }
        let mode = r.redirect ?? "follow"
        let delegate = RedirectPolicy(mode: mode)
        let id = r.id
        let task = Task { [session, weak self] in
            defer { self?.forget(id) }
            do {
                let (data, response) = try await session.data(for: req, delegate: delegate)
                guard let http = response as? HTTPURLResponse else {
                    reply(#"{"error":"Not an HTTP response"}"#)
                    return
                }
                var headers: [[String]] = []
                for (k, v) in http.allHeaderFields {
                    let name = String(describing: k).lowercased()
                    // URLSession already decoded the body.
                    if name == "content-encoding" || name == "content-length" { continue }
                    headers.append([name, String(describing: v)])
                }
                let final = http.url?.absoluteString ?? r.url
                let out: [String: Any] = [
                    "status": http.statusCode,
                    "statusText": HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                    "headers": headers,
                    "url": final,
                    "redirected": final != r.url && http.statusCode < 300,
                    "body": data.base64EncodedString(),
                ]
                let json = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) }
                reply(json ?? #"{"error":"Bad response"}"#)
            } catch is CancellationError {
                reply(#"{"error":"Aborted"}"#)
            } catch {
                let msg = (error as NSError).localizedDescription
                let json = (try? JSONSerialization.data(withJSONObject: ["error": msg])).flatMap { String(data: $0, encoding: .utf8) }
                reply(json ?? #"{"error":"Load failed"}"#)
            }
        }
        lock.lock()
        tasks[id] = task
        lock.unlock()
    }

    func abort(_ id: String) {
        lock.lock()
        let t = tasks.removeValue(forKey: id)
        lock.unlock()
        t?.cancel()
    }

    private func forget(_ id: String) {
        lock.lock()
        tasks.removeValue(forKey: id)
        lock.unlock()
    }
}

/// `redirect: 'follow' | 'manual' | 'error'` for one request. With 'manual' the 3xx answer itself
/// comes back (bg/net.js reads its Location to spot Google's captcha page).
private final class RedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let mode: String
    init(mode: String) { self.mode = mode }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        switch mode {
        case "manual": return nil
        case "error":
            task.cancel()
            return nil
        default: return request
        }
    }
}
