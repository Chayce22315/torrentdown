import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// SHA-1, used only to compute BitTorrent v1 info hashes (it is the protocol's
/// identifier, not a security primitive).
public enum SHA1 {
    public static func digest(_ data: Data) -> [UInt8] {
        var h0: UInt32 = 0x6745_2301
        var h1: UInt32 = 0xEFCD_AB89
        var h2: UInt32 = 0x98BA_DCFE
        var h3: UInt32 = 0x1032_5476
        var h4: UInt32 = 0xC3D2_E1F0

        var message = [UInt8](data)
        let bitLength = UInt64(message.count) &* 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for i in (0..<8).reversed() {
            message.append(UInt8(truncatingIfNeeded: bitLength >> (UInt64(i) * 8)))
        }

        var w = [UInt32](repeating: 0, count: 80)
        var chunk = 0
        while chunk < message.count {
            for i in 0..<16 {
                let j = chunk + i * 4
                w[i] = UInt32(message[j]) << 24 | UInt32(message[j + 1]) << 16
                    | UInt32(message[j + 2]) << 8 | UInt32(message[j + 3])
            }
            for i in 16..<80 {
                w[i] = rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1)
            }
            var a = h0, b = h1, c = h2, d = h3, e = h4
            for i in 0..<80 {
                let f: UInt32
                let k: UInt32
                switch i {
                case 0..<20:
                    f = (b & c) | (~b & d); k = 0x5A82_7999
                case 20..<40:
                    f = b ^ c ^ d; k = 0x6ED9_EBA1
                case 40..<60:
                    f = (b & c) | (b & d) | (c & d); k = 0x8F1B_BCDC
                default:
                    f = b ^ c ^ d; k = 0xCA62_C1D6
                }
                let temp = rotl(a, 5) &+ f &+ e &+ k &+ w[i]
                e = d
                d = c
                c = rotl(b, 30)
                b = a
                a = temp
            }
            h0 = h0 &+ a
            h1 = h1 &+ b
            h2 = h2 &+ c
            h3 = h3 &+ d
            h4 = h4 &+ e
            chunk += 64
        }

        var out: [UInt8] = []
        out.reserveCapacity(20)
        for h in [h0, h1, h2, h3, h4] {
            out.append(UInt8(truncatingIfNeeded: h >> 24))
            out.append(UInt8(truncatingIfNeeded: h >> 16))
            out.append(UInt8(truncatingIfNeeded: h >> 8))
            out.append(UInt8(truncatingIfNeeded: h))
        }
        return out
    }

    public static func hexDigest(_ data: Data) -> String {
        Hex.encode(digest(data))
    }

    private static func rotl(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x << n) | (x >> (32 - n))
    }
}

public enum SHA256Hash {
    /// Returns nil on platforms without CryptoKit.
    public static func hexDigest(_ data: Data) -> String? {
        #if canImport(CryptoKit)
        return Hex.encode(Array(SHA256.hash(data: data)))
        #else
        return nil
        #endif
    }
}

public enum Hex {
    public static func encode<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        let digits = Array("0123456789abcdef")
        var s = ""
        for b in bytes {
            s.append(digits[Int(b >> 4)])
            s.append(digits[Int(b & 0x0F)])
        }
        return s
    }

    /// Decodes an even-length hex string (either case). Returns nil on any invalid character.
    public static func decode(_ string: String) -> [UInt8]? {
        let chars = Array(string.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            out.append(hi << 4 | lo)
            i += 2
        }
        return out
    }

    public static func isHex(_ string: String, length: Int) -> Bool {
        string.utf8.count == length && decode(string) != nil
    }

    private static func nibble(_ c: UInt8) -> UInt8? {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return c - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return c - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return c - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
}

/// RFC 4648 base32 (used by older magnet links for btih).
public enum Base32 {
    public static func decode(_ string: String) -> [UInt8]? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".utf8)
        var lookup = [UInt8: UInt8]()
        for (i, c) in alphabet.enumerated() { lookup[c] = UInt8(i) }

        var buffer: UInt32 = 0
        var bits = 0
        var out: [UInt8] = []
        for raw in string.uppercased().utf8 {
            if raw == UInt8(ascii: "=") { break }
            guard let v = lookup[raw] else { return nil }
            buffer = (buffer << 5) | UInt32(v)
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits)))
            }
        }
        return out
    }
}

/// libtorrent identifies a torrent by `info_hash_t::get_best()`: the v2 hash truncated
/// to 20 bytes when present, otherwise the v1 hash. We use the same key everywhere.
public enum InfoHashKey {
    public static func make(v1: String?, v2: String?) -> String? {
        if let v2, v2.count >= 40 { return String(v2.prefix(40)).lowercased() }
        if let v1, Hex.isHex(v1, length: 40) { return v1.lowercased() }
        return nil
    }
}
