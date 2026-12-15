import Foundation

/// Validates tracker announce URLs coming from untrusted magnet links, .torrent
/// files, or user input before they are handed to the engine.
public enum TrackerValidator {
    public enum Rejection: Error, Equatable, Sendable {
        case invalidURL
        case tooLong
        case unsupportedScheme(String)
        case missingHost
        case embeddedCredentials
        case localHost
        case invalidPort
    }

    public static let allowedSchemes: Set<String> = ["http", "https", "udp"]
    public static let maxLength = 2048

    /// Returns a normalized URL string, or the reason the tracker was rejected.
    public static func validate(_ raw: String) -> Swift.Result<String, Rejection> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.invalidURL) }
        guard trimmed.utf8.count <= maxLength else { return .failure(.tooLong) }
        guard !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || $0 == " " }) else {
            return .failure(.invalidURL)
        }
        guard let components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased() else {
            return .failure(.invalidURL)
        }
        guard allowedSchemes.contains(scheme) else { return .failure(.unsupportedScheme(scheme)) }
        guard let host = components.host, !host.isEmpty else { return .failure(.missingHost) }
        if components.user != nil || components.password != nil { return .failure(.embeddedCredentials) }
        if let port = components.port, !(1...65535).contains(port) { return .failure(.invalidPort) }
        if isLocalHost(host) { return .failure(.localHost) }

        var normalized = components
        normalized.scheme = scheme
        if !host.contains(":") {
            normalized.host = host.lowercased()
        }
        normalized.fragment = nil
        guard let string = normalized.string else { return .failure(.invalidURL) }
        return .success(string)
    }

    public static func isValid(_ raw: String) -> Bool {
        if case .success = validate(raw) { return true }
        return false
    }

    /// Validates and de-duplicates a list, preserving the first occurrence order.
    public static func sanitize(_ list: [String]) -> (accepted: [String], rejected: [String]) {
        var seen = Set<String>()
        var accepted: [String] = []
        var rejected: [String] = []
        for raw in list {
            switch validate(raw) {
            case .success(let url):
                if seen.insert(url).inserted { accepted.append(url) }
            case .failure:
                rejected.append(raw)
            }
        }
        return (accepted, rejected)
    }

    static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h.hasSuffix(".localhost") { return true }
        if h == "0.0.0.0" || h == "::" || h == "::1" { return true }
        if h.hasPrefix("127.") {
            let parts = h.split(separator: ".")
            if parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) { return true }
        }
        return false
    }
}

public extension TrackerValidator.Rejection {
    var localizedReason: String {
        switch self {
        case .invalidURL: return "Not a valid URL"
        case .tooLong: return "URL is too long"
        case .unsupportedScheme(let s): return "Unsupported scheme \"\(s)\" (use http, https or udp)"
        case .missingHost: return "Missing host"
        case .embeddedCredentials: return "URLs with embedded credentials are not allowed"
        case .localHost: return "Local addresses are not allowed"
        case .invalidPort: return "Invalid port"
        }
    }
}

/// Sanitizes path components from torrent metadata so a malicious torrent cannot
/// escape the download directory or create unrepresentable names.
public enum PathSanitizer {
    public static let maxComponentBytes = 255

    /// Returns a safe single path component, or nil if nothing usable remains.
    public static func sanitizeComponent(_ raw: String) -> String? {
        var scalars = String.UnicodeScalarView()
        for s in raw.unicodeScalars {
            if s.value < 0x20 || s.value == 0x7F { continue }
            if s == "/" || s == "\\" || s == ":" {
                scalars.append("_")
            } else {
                scalars.append(s)
            }
        }
        var result = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        if result == "." || result == ".." || result.isEmpty { return nil }
        while result.utf8.count > maxComponentBytes {
            result.removeLast()
        }
        return result.isEmpty ? nil : result
    }

    /// Sanitizes each component; returns nil if any component is unusable.
    public static func sanitizeComponents(_ raw: [String]) -> [String]? {
        guard !raw.isEmpty else { return nil }
        var out: [String] = []
        for c in raw {
            guard let s = sanitizeComponent(c) else { return nil }
            out.append(s)
        }
        return out
    }

    /// Resolves `relative` against `base`, returning nil if the result would escape `base`.
    public static func resolve(relative: String, against base: URL) -> URL? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if parts.contains(where: { $0 == ".." || $0 == "." }) { return nil }
        var url = base
        for p in parts { url.appendPathComponent(p) }
        let basePath = base.standardizedFileURL.path
        let resolved = url.standardizedFileURL.path
        guard resolved == basePath || resolved.hasPrefix(basePath.hasSuffix("/") ? basePath : basePath + "/") else {
            return nil
        }
        return url
    }

    /// Path of `url` relative to `base` for display, so absolute container paths are never shown.
    public static func displayPath(of url: URL, relativeTo base: URL) -> String {
        let basePath = base.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path == basePath { return "" }
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        if path.hasPrefix(prefix) { return String(path.dropFirst(prefix.count)) }
        return url.lastPathComponent
    }
}
