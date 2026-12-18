import Foundation
import Security

/// Tokens, pairing codes and the comparisons that guard them.
enum PhoneLinkSecurity {
    /// 128 random bits, URL-safe (22 characters).
    static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max, using: &generator) }
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Four digits, shown here and typed once on the other device.
    static func randomPairingCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return String(format: "%04d", Int.random(in: 0...9999, using: &generator))
    }

    /// Compares without stopping at the first difference, so response timing does not reveal how much of a guess was right.
    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = UInt8(x.count == y.count ? 0 : 1)
        // Always walk the full length of the secret (`b`), whatever the guess looks like.
        for i in y.indices {
            diff |= y[i] ^ (i < x.count ? x[i] : 0xff)
        }
        return diff == 0 && x.count == y.count
    }

    /// True for addresses a phone on the same home network can have (private ranges, link-local, loopback).
    static func isLocalPeer(ipv4 octets: [UInt8]) -> Bool {
        guard octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, let b): return (16...31).contains(b)
        default: return false
        }
    }
}
