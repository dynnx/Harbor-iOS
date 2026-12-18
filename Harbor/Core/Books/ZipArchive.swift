import CryptoKit
import Foundation
import zlib

/// Reads files out of a .zip (which .epub and .cbz are). The archive is untrusted: names are only ever looked up, never
/// used as paths, and nothing grows past the limit it is given.
final class ZipArchive: @unchecked Sendable {
    private struct Item { var method: UInt16; var packed: Int; var size: Int; var header: Int; var isLocked: Bool }
    private let bytes: Data
    private var items: [String: Item] = [:]
    private(set) var names: [String] = []

    convenience init?(file: URL) {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        self.init(data: data)
    }

    init?(data: Data) {
        bytes = data.startIndex == 0 ? data : Data(data)
        guard bytes.count >= 22, let end = Self.findEnd(bytes) else { return nil }
        var count = Int(u16(end + 10)), start = Int(u32(end + 16))
        // Big archives keep the real numbers in a second record.
        if count == 0xFFFF || start == 0xFFFF_FFFF, end >= 20, u32(end - 20) == 0x0706_4B50 {
            let record = Int(clamping: u64(end - 12))
            guard record <= bytes.count - 56, u32(record) == 0x0606_4B50 else { return nil }
            count = Int(clamping: u64(record + 32)); start = Int(clamping: u64(record + 48))
        }
        var at = start
        for _ in 0..<min(count, 200_000) {
            guard at <= bytes.count - 46, u32(at) == 0x0201_4B50 else { break }
            let flags = u16(at + 8), nameLength = Int(u16(at + 28)), extraLength = Int(u16(at + 30)), commentLength = Int(u16(at + 32))
            guard at + 46 + nameLength + extraLength <= bytes.count else { break }
            let raw = bytes[(at + 46)..<(at + 46 + nameLength)]
            let name = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) ?? ""
            var item = Item(method: u16(at + 10), packed: Int(u32(at + 20)), size: Int(u32(at + 24)), header: Int(u32(at + 42)), isLocked: flags & 1 == 1)
            if item.packed == 0xFFFF_FFFF || item.size == 0xFFFF_FFFF || item.header == 0xFFFF_FFFF { large(&item, at + 46 + nameLength, extraLength) }
            if !name.isEmpty, !name.hasSuffix("/"), items[name] == nil { items[name] = item; names.append(name) }
            at += 46 + nameLength + extraLength + commentLength
        }
        guard !items.isEmpty else { return nil }
    }

    private func u16(_ i: Int) -> UInt16 { i >= 0 && i + 2 <= bytes.count ? UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 : 0 }
    private func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
    private func u64(_ i: Int) -> UInt64 { UInt64(u32(i)) | UInt64(u32(i + 4)) << 32 }

    private static func findEnd(_ d: Data) -> Int? {
        var i = d.count - 22
        let stop = max(0, d.count - 22 - 65_535)
        while i >= stop {
            if d[i] == 0x50, d[i + 1] == 0x4B, d[i + 2] == 0x05, d[i + 3] == 0x06 { return i }
            i -= 1
        }
        return nil
    }

    private func large(_ item: inout Item, _ start: Int, _ length: Int) {
        var at = start
        while at + 4 <= start + length {
            let id = u16(at), size = Int(u16(at + 2))
            if id == 1 {
                var p = at + 4
                let end = p + size
                func next() -> Int? { guard p + 8 <= end else { return nil }; defer { p += 8 }; return Int(clamping: u64(p)) }
                if item.size == 0xFFFF_FFFF { item.size = next() ?? item.size }
                if item.packed == 0xFFFF_FFFF { item.packed = next() ?? item.packed }
                if item.header == 0xFFFF_FFFF { item.header = next() ?? item.header }
                return
            }
            at += 4 + size
        }
    }

    /// The named file, or nil when it is missing, locked, broken or bigger than `limit`.
    func data(_ name: String, limit: Int = 64 << 20) -> Data? {
        guard let item = items[name], !item.isLocked, item.size <= limit, item.packed <= bytes.count,
              item.header <= bytes.count - 30, u32(item.header) == 0x0403_4B50 else { return nil }
        let start = item.header + 30 + Int(u16(item.header + 26)) + Int(u16(item.header + 28))
        guard start + item.packed <= bytes.count else { return nil }
        let packed = bytes[start..<(start + item.packed)]
        switch item.method {
        case 0: return Data(packed)
        case 8: return Self.inflate(packed, size: item.size, limit: limit)
        default: return nil
        }
    }

    /// Finds a file even when the book spells its name in another case.
    func name(like wanted: String) -> String? {
        if items[wanted] != nil { return wanted }
        let low = wanted.lowercased()
        return names.first { $0.lowercased() == low }
    }

    private static func inflate(_ packed: Data, size: Int, limit: Int) -> Data? {
        var stream = z_stream()
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var out = Data()
        out.reserveCapacity(min(size, limit))
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        return packed.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(raw.count)
            while true {
                var status = Z_OK
                let made: Int = buffer.withUnsafeMutableBufferPointer { b in
                    stream.next_out = b.baseAddress
                    stream.avail_out = uInt(b.count)
                    status = zlib.inflate(&stream, Z_NO_FLUSH)
                    return b.count - Int(stream.avail_out)
                }
                guard out.count + made <= limit else { return nil }
                out.append(contentsOf: buffer[0..<made])
                if status == Z_STREAM_END { return out }
                if status != Z_OK || (made == 0 && stream.avail_in == 0) { return nil }
            }
        }
    }

    static func isPicture(_ name: String) -> Bool {
        let last = (name as NSString).lastPathComponent
        return !name.hasPrefix("__MACOSX") && !last.hasPrefix(".")
            && ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic", "jxl", "bmp"].contains((last as NSString).pathExtension.lowercased())
    }

    /// A short name that is the same every time, for files named after long addresses.
    static func stableName(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }
}
