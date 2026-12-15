import Foundation

/// A parsed and validated magnet URI (BEP 9 / BEP 53 subset).
public struct MagnetLink: Equatable, Sendable {
    public enum ParseError: Error, Equatable, Sendable {
        case empty
        case notAMagnetLink
        case tooLong
        case missingInfoHash
        case invalidInfoHash(String)
        case conflictingInfoHashes
    }

    public static let maxLength = 16 * 1024

    /// Lowercase hex SHA-1 info hash (40 chars), if present.
    public let infoHashV1: String?
    /// Lowercase hex SHA-256 info hash (64 chars), if present.
    public let infoHashV2: String?
    public let displayName: String?
    public let trackers: [String]
    public let rejectedTrackers: [String]
    public let webSeeds: [String]
    public let exactLength: Int64?

    /// Engine key, matching libtorrent's `info_hash_t::get_best()`.
    public var infoHashKey: String {
        InfoHashKey.make(v1: infoHashV1, v2: infoHashV2) ?? ""
    }

    public init(infoHashV1: String?, infoHashV2: String?, displayName: String?, trackers: [String],
                rejectedTrackers: [String] = [], webSeeds: [String] = [], exactLength: Int64? = nil) {
        self.infoHashV1 = infoHashV1
        self.infoHashV2 = infoHashV2
        self.displayName = displayName
        self.trackers = trackers
        self.rejectedTrackers = rejectedTrackers
        self.webSeeds = webSeeds
        self.exactLength = exactLength
    }

    public static func isMagnet(_ string: String) -> Bool {
        string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("magnet:?")
    }

    public static func parse(_ input: String) throws -> MagnetLink {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ParseError.empty }
        guard trimmed.utf8.count <= maxLength else { throw ParseError.tooLong }
        guard trimmed.lowercased().hasPrefix("magnet:?") else { throw ParseError.notAMagnetLink }

        let query = trimmed.dropFirst("magnet:?".count)
        var v1: String?
        var v2: String?
        var name: String?
        var rawTrackers: [String] = []
        var rawWebSeeds: [String] = []
        var length: Int64?

        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2 else { continue }
            // Indexed parameters like "tr.1" share the base key.
            let key = kv[0].split(separator: ".").first.map { $0.lowercased() } ?? ""
            let rawValue = String(kv[1])

            switch key {
            case "xt":
                let value = (rawValue.removingPercentEncoding ?? rawValue)
                let lower = value.lowercased()
                if lower.hasPrefix("urn:btih:") {
                    let hash = try parseBTIH(String(value.dropFirst("urn:btih:".count)))
                    if let existing = v1, existing != hash { throw ParseError.conflictingInfoHashes }
                    v1 = hash
                } else if lower.hasPrefix("urn:btmh:") {
                    let hash = try parseBTMH(String(value.dropFirst("urn:btmh:".count)))
                    if let existing = v2, existing != hash { throw ParseError.conflictingInfoHashes }
                    v2 = hash
                }
            case "dn":
                let plusDecoded = rawValue.replacingOccurrences(of: "+", with: " ")
                let decoded = plusDecoded.removingPercentEncoding ?? plusDecoded
                name = sanitizeDisplayName(decoded)
            case "tr":
                rawTrackers.append(rawValue.removingPercentEncoding ?? rawValue)
            case "ws":
                rawWebSeeds.append(rawValue.removingPercentEncoding ?? rawValue)
            case "xl":
                if let l = Int64(rawValue), l >= 0 { length = l }
            default:
                continue
            }
        }

        guard v1 != nil || v2 != nil else { throw ParseError.missingInfoHash }

        let trackers = TrackerValidator.sanitize(rawTrackers)
        let webSeeds = rawWebSeeds.filter { seed in
            guard let c = URLComponents(string: seed), let s = c.scheme?.lowercased(),
                  s == "http" || s == "https", let host = c.host, !host.isEmpty,
                  !TrackerValidator.isLocalHost(host) else { return false }
            return seed.utf8.count <= TrackerValidator.maxLength
        }

        return MagnetLink(infoHashV1: v1, infoHashV2: v2, displayName: name,
                          trackers: trackers.accepted, rejectedTrackers: trackers.rejected,
                          webSeeds: webSeeds, exactLength: length)
    }

    /// A rebuilt magnet URI containing only validated fields. This is what is handed
    /// to the engine, so rejected trackers are never contacted.
    public var canonicalURI: String {
        var parts: [String] = []
        if let v1 = infoHashV1 { parts.append("xt=urn:btih:\(v1)") }
        if let v2 = infoHashV2 { parts.append("xt=urn:btmh:1220\(v2)") }
        if let displayName { parts.append("dn=\(Self.encode(displayName))") }
        if let exactLength { parts.append("xl=\(exactLength)") }
        for t in trackers { parts.append("tr=\(Self.encode(t))") }
        for w in webSeeds { parts.append("ws=\(Self.encode(w))") }
        return "magnet:?" + parts.joined(separator: "&")
    }

    private static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func parseBTIH(_ raw: String) throws -> String {
        if raw.utf8.count == 40, Hex.decode(raw) != nil { return raw.lowercased() }
        if raw.utf8.count == 32, let bytes = Base32.decode(raw), bytes.count == 20 { return Hex.encode(bytes) }
        throw ParseError.invalidInfoHash(raw)
    }

    private static func parseBTMH(_ raw: String) throws -> String {
        // Multihash: 0x12 (sha2-256) 0x20 (32 bytes) followed by the digest.
        let lower = raw.lowercased()
        guard lower.hasPrefix("1220") else { throw ParseError.invalidInfoHash(raw) }
        let digest = String(lower.dropFirst(4))
        guard Hex.isHex(digest, length: 64) else { throw ParseError.invalidInfoHash(raw) }
        return digest
    }

    static func sanitizeDisplayName(_ raw: String) -> String? {
        let cleaned = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(512))
    }
}

public extension MagnetLink.ParseError {
    var localizedReason: String {
        switch self {
        case .empty: return "The link is empty."
        case .notAMagnetLink: return "This is not a magnet link. Magnet links start with \"magnet:?\"."
        case .tooLong: return "The magnet link is too long."
        case .missingInfoHash: return "The magnet link has no BitTorrent info hash (xt=urn:btih:… or urn:btmh:…)."
        case .invalidInfoHash: return "The magnet link's info hash is malformed."
        case .conflictingInfoHashes: return "The magnet link contains conflicting info hashes."
        }
    }
}
