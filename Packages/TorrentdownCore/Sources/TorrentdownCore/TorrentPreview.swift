import Foundation

/// Metadata shown before a torrent starts, so the user can choose files.
/// Produced either by the Swift parser below (validation / fallback) or by the
/// engine (authoritative file indexes).
public struct TorrentPreview: Equatable, Sendable {
    public struct File: Equatable, Sendable, Identifiable {
        /// Index in the engine's file list. Priorities are addressed by this index.
        public let index: Int
        /// Display path relative to the download folder, "/"-separated, sanitized.
        public let path: String
        public let size: Int64
        /// Alignment padding inserted by the torrent creator; never shown or downloaded.
        public let isPadding: Bool

        public var id: Int { index }
        public var name: String { path.split(separator: "/").last.map(String.init) ?? path }

        public init(index: Int, path: String, size: Int64, isPadding: Bool = false) {
            self.index = index
            self.path = path
            self.size = size
            self.isPadding = isPadding
        }
    }

    public var name: String
    public var infoHashV1: String?
    public var infoHashV2: String?
    public var files: [File]
    public var trackers: [String]
    public var rejectedTrackers: [String]
    public var webSeeds: [String]
    public var isPrivate: Bool
    public var comment: String?
    public var createdBy: String?
    public var creationDate: Date?
    public var pieceLength: Int64
    public var pieceCount: Int

    public init(name: String, infoHashV1: String?, infoHashV2: String?, files: [File], trackers: [String],
                rejectedTrackers: [String] = [], webSeeds: [String] = [], isPrivate: Bool = false,
                comment: String? = nil, createdBy: String? = nil, creationDate: Date? = nil,
                pieceLength: Int64 = 0, pieceCount: Int = 0) {
        self.name = name
        self.infoHashV1 = infoHashV1
        self.infoHashV2 = infoHashV2
        self.files = files
        self.trackers = trackers
        self.rejectedTrackers = rejectedTrackers
        self.webSeeds = webSeeds
        self.isPrivate = isPrivate
        self.comment = comment
        self.createdBy = createdBy
        self.creationDate = creationDate
        self.pieceLength = pieceLength
        self.pieceCount = pieceCount
    }

    public var infoHashKey: String { InfoHashKey.make(v1: infoHashV1, v2: infoHashV2) ?? "" }
    public var visibleFiles: [File] { files.filter { !$0.isPadding } }
    public var totalSize: Int64 { visibleFiles.reduce(0) { $0 + $1.size } }

    /// Priority vector for the engine: 4 (normal) for selected, 0 for everything else.
    public func priorities(selecting selected: Set<Int>) -> [Int] {
        let count = (files.map(\.index).max() ?? -1) + 1
        var result = [Int](repeating: 0, count: count)
        for f in files where !f.isPadding && selected.contains(f.index) {
            result[f.index] = FilePriority.normal
        }
        return result
    }
}

public enum FilePriority {
    public static let skip = 0
    public static let normal = 4
    public static let high = 7
}

/// Parses .torrent files (BEP 3 / BEP 52) with strict size and structure limits.
public enum TorrentFileParser {
    public enum ParseError: Error, Equatable, Sendable {
        case empty
        case tooLarge
        case malformed(String)
        case missingInfo
        case invalidField(String)
        case noFiles
        case unsafePath
    }

    public static let maxFileSize = 64 * 1024 * 1024
    public static let maxFileCount = 100_000

    public static func parse(_ data: Data) throws -> TorrentPreview {
        guard !data.isEmpty else { throw ParseError.empty }
        guard data.count <= maxFileSize else { throw ParseError.tooLarge }

        let decoded: BencodeDecoder.Result
        do {
            decoded = try BencodeDecoder().decodeWithInfoRange(data)
        } catch {
            throw ParseError.malformed(String(describing: error))
        }
        guard case .dictionary = decoded.value else { throw ParseError.malformed("root is not a dictionary") }
        guard let info = decoded.value["info"], case .dictionary = info, let infoRange = decoded.infoRange else {
            throw ParseError.missingInfo
        }

        let rawName = (info["name.utf-8"]?.stringValue ?? info["name"]?.stringValue)
        guard let rawName, let name = PathSanitizer.sanitizeComponent(rawName) else {
            throw ParseError.invalidField("name")
        }
        guard let pieceLength = info["piece length"]?.integerValue, pieceLength > 0, pieceLength <= 1 << 30 else {
            throw ParseError.invalidField("piece length")
        }

        let metaVersion = info["meta version"]?.integerValue ?? 1
        let hasV1 = info["pieces"] != nil
        let hasV2 = metaVersion == 2 && info["file tree"] != nil
        guard hasV1 || hasV2 else { throw ParseError.invalidField("pieces") }

        var pieceCount = 0
        if hasV1 {
            guard let pieces = info["pieces"]?.dataValue, pieces.count % 20 == 0 else {
                throw ParseError.invalidField("pieces")
            }
            pieceCount = pieces.count / 20
        }

        var files: [TorrentPreview.File]
        if hasV1 {
            files = try parseV1Files(info: info, name: name)
        } else {
            files = try parseV2FileTree(info["file tree"]!, name: name)
        }
        guard !files.filter({ !$0.isPadding }).isEmpty else { throw ParseError.noFiles }
        if pieceCount == 0 {
            let total = files.reduce(Int64(0)) { $0 + $1.size }
            pieceCount = Int((total + pieceLength - 1) / pieceLength)
        }

        let infoBytes = data.subdata(in: (data.startIndex + infoRange.lowerBound)..<(data.startIndex + infoRange.upperBound))
        let v1 = hasV1 ? SHA1.hexDigest(infoBytes) : nil
        let v2 = hasV2 ? SHA256Hash.hexDigest(infoBytes) : nil

        var rawTrackers: [String] = []
        if let tiers = decoded.value["announce-list"]?.listValue {
            for tier in tiers {
                for t in tier.listValue ?? [] {
                    if let s = t.stringValue { rawTrackers.append(s) }
                }
            }
        }
        if let announce = decoded.value["announce"]?.stringValue {
            rawTrackers.insert(announce, at: 0)
        }
        let trackers = TrackerValidator.sanitize(rawTrackers)

        var webSeeds: [String] = []
        if let list = decoded.value["url-list"]?.listValue {
            webSeeds = list.compactMap(\.stringValue)
        } else if let single = decoded.value["url-list"]?.stringValue {
            webSeeds = [single]
        }
        webSeeds = webSeeds.filter { $0.lowercased().hasPrefix("http://") || $0.lowercased().hasPrefix("https://") }

        let creation = decoded.value["creation date"]?.integerValue.flatMap { ts -> Date? in
            ts > 0 && ts < 32_503_680_000 ? Date(timeIntervalSince1970: TimeInterval(ts)) : nil
        }

        return TorrentPreview(
            name: name,
            infoHashV1: v1,
            infoHashV2: v2,
            files: files,
            trackers: trackers.accepted,
            rejectedTrackers: trackers.rejected,
            webSeeds: webSeeds,
            isPrivate: info["private"]?.integerValue == 1,
            comment: decoded.value["comment"]?.stringValue.map { String($0.prefix(2000)) },
            createdBy: decoded.value["created by"]?.stringValue.map { String($0.prefix(200)) },
            creationDate: creation,
            pieceLength: pieceLength,
            pieceCount: pieceCount
        )
    }

    private static func parseV1Files(info: BencodeValue, name: String) throws -> [TorrentPreview.File] {
        if let length = info["length"]?.integerValue {
            guard length >= 0 else { throw ParseError.invalidField("length") }
            return [TorrentPreview.File(index: 0, path: name, size: length)]
        }
        guard let list = info["files"]?.listValue, !list.isEmpty else { throw ParseError.noFiles }
        guard list.count <= maxFileCount else { throw ParseError.tooLarge }

        var files: [TorrentPreview.File] = []
        files.reserveCapacity(list.count)
        for (index, entry) in list.enumerated() {
            guard let length = entry["length"]?.integerValue, length >= 0 else {
                throw ParseError.invalidField("files.length")
            }
            let pathValue = entry["path.utf-8"]?.listValue ?? entry["path"]?.listValue
            guard let rawComponents = pathValue?.map({ $0.stringValue ?? "" }), !rawComponents.isEmpty else {
                throw ParseError.invalidField("files.path")
            }
            let isPadding = (entry["attr"]?.stringValue ?? "").contains("p")
            guard let components = PathSanitizer.sanitizeComponents(rawComponents) else {
                if isPadding {
                    files.append(TorrentPreview.File(index: index, path: name + "/.pad/\(index)", size: length, isPadding: true))
                    continue
                }
                throw ParseError.unsafePath
            }
            files.append(TorrentPreview.File(index: index, path: ([name] + components).joined(separator: "/"),
                                             size: length, isPadding: isPadding))
        }
        return files
    }

    private static func parseV2FileTree(_ tree: BencodeValue, name: String) throws -> [TorrentPreview.File] {
        var files: [TorrentPreview.File] = []

        func walk(_ node: BencodeValue, components: [String], depth: Int) throws {
            guard depth < 64 else { throw ParseError.malformed("file tree too deep") }
            guard let dict = node.dictionaryValue else { throw ParseError.invalidField("file tree") }
            // Sort keys so the order is deterministic (bencode dictionaries are sorted).
            for key in dict.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                let child = dict[key]!
                if key.isEmpty {
                    guard let length = child["length"]?.integerValue, length >= 0 else {
                        throw ParseError.invalidField("file tree length")
                    }
                    files.append(TorrentPreview.File(index: files.count, path: components.joined(separator: "/"), size: length))
                    if files.count > maxFileCount { throw ParseError.tooLarge }
                } else {
                    guard let rawKey = String(data: key, encoding: .utf8),
                          let component = PathSanitizer.sanitizeComponent(rawKey) else {
                        throw ParseError.unsafePath
                    }
                    try walk(child, components: components + [component], depth: depth + 1)
                }
            }
        }

        try walk(tree, components: [], depth: 0)
        // Single-file v2 torrents put the file directly under the name; multi-file ones nest under it.
        if files.count == 1 {
            return [TorrentPreview.File(index: 0, path: name, size: files[0].size)]
        }
        return files.map { TorrentPreview.File(index: $0.index, path: name + "/" + $0.path, size: $0.size) }
    }
}

public extension TorrentFileParser.ParseError {
    var localizedReason: String {
        switch self {
        case .empty: return "The file is empty."
        case .tooLarge: return "The torrent file is too large to import safely."
        case .malformed: return "This is not a valid .torrent file."
        case .missingInfo: return "The torrent file is missing its info section."
        case .invalidField(let f): return "The torrent file has an invalid \"\(f)\" field."
        case .noFiles: return "The torrent does not contain any files."
        case .unsafePath: return "The torrent contains an unsafe file path and was rejected."
        }
    }
}
