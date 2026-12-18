import Foundation

/// JSON files in Application Support. Small, synchronous, good enough for app state.
enum Storage {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Harbor", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(name), options: .atomic)
    }

    static func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
}

extension Set {
    /// In if it wasn't, out if it was.
    mutating func toggle(_ member: Element) {
        if contains(member) { remove(member) } else { insert(member) }
    }
}

enum HTTPError: LocalizedError {
    case badURL
    case status(Int)
    case empty
    case addonError
    var errorDescription: String? {
        switch self {
        case .badURL: "That address isn't valid."
        case .status(let code): "The server answered with an error (\(code))."
        case .empty: "The server sent nothing back."
        case .addonError: "It answered with an error."
        }
    }
}

enum HTTP {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 60
        c.requestCachePolicy = .useProtocolCachePolicy
        c.urlCache = URLCache(memoryCapacity: 24 << 20, diskCapacity: 200 << 20)
        c.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: c)
    }()

    static func data(_ url: URL, headers: [String: String] = [:], timeout: TimeInterval? = nil) async throws -> Data {
        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let timeout { req.timeoutInterval = timeout }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode)
        }
        return data
    }

    static func json<T: Decodable>(_ type: T.Type, _ url: URL, headers: [String: String] = [:],
                                   timeout: TimeInterval? = nil) async throws -> T {
        let d = try await data(url, headers: headers, timeout: timeout)
        return try JSONDecoder().decode(type, from: d)
    }

    static func json<T: Decodable>(_ type: T.Type, _ string: String, timeout: TimeInterval? = nil) async throws -> T {
        guard let url = URL(string: string) else { throw HTTPError.badURL }
        return try await json(type, url, timeout: timeout)
    }

    static func postJSON<T: Decodable>(_ type: T.Type, _ url: URL, body: [String: Any]) async throws -> T {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode)
        }
        return try JSONDecoder().decode(type, from: data)
    }
}

extension String {
    /// Percent-encodes a value for use as one Stremio path segment.
    var stremioPathEncoded: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Double {
    /// "1:02:03" / "4:05".
    var clockString: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let t = Int(self.rounded())
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension Int64 {
    /// "14.2 GB" / "850 MB".
    var byteString: String {
        let gb = Double(self) / 1_073_741_824
        if gb >= 1 { return String(format: gb >= 10 ? "%.0f GB" : "%.1f GB", gb) }
        return String(format: "%.0f MB", Double(self) / 1_048_576)
    }
}
