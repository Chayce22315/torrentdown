import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Builds BitTorrent v1 (BEP 3) metainfo for local files and folders.
///
/// Hashing streams each file through a single piece-sized buffer, so memory use
/// stays at one piece no matter how large the content is. The finished torrent is
/// parsed back with `TorrentFileParser`, so whatever is produced is exactly what
/// the importer would accept.
public enum TorrentCreator {
    public static let minPieceLength = 16 * 1024
    public static let maxPieceLength = 16 * 1024 * 1024
    /// Every power of two from 16 KiB to 16 MiB.
    public static let pieceLengths: [Int] = (14...24).map { 1 << $0 }
    /// Automatic piece sizing grows the piece until there are at most this many pieces.
    public static let targetPieceCount: Int64 = 1500
    public static let maxFiles = 50_000
    public static let maxCommentLength = 2000
    public static let maxSourceLength = 200
    public static let maxFolderDepth = 64

    // MARK: - Types

    /// What will go into the torrent, found by `scan(_:)`.
    public struct Content: Equatable, Sendable {
        public struct File: Equatable, Sendable {
            public let url: URL
            /// Components below the torrent's name; empty for a single-file torrent.
            public let path: [String]
            public let size: Int64

            public init(url: URL, path: [String], size: Int64) {
                self.url = url
                self.path = path
                self.size = size
            }
        }

        /// The torrent's name: the file or folder name, unchanged, so the content can be seeded in place.
        public let name: String
        public let root: URL
        public let isDirectory: Bool
        public let files: [File]

        public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

        public init(name: String, root: URL, isDirectory: Bool, files: [File]) {
            self.name = name
            self.root = root
            self.isDirectory = isDirectory
            self.files = files
        }
    }

    public struct Options: Equatable, Sendable {
        /// Announce URLs, each in its own tier, in order. Blank entries are ignored.
        public var trackers: [String]
        /// HTTP(S) web seeds (BEP 19).
        public var webSeeds: [String]
        public var comment: String?
        /// Optional "source" tag inside the info dictionary (changes the info hash; used by private trackers).
        public var source: String?
        public var isPrivate: Bool
        /// A value from `pieceLengths`, or nil to choose automatically.
        public var pieceLength: Int?
        public var createdBy: String?
        /// Omit for a byte-for-byte reproducible torrent.
        public var creationDate: Date?

        public init(trackers: [String] = [], webSeeds: [String] = [], comment: String? = nil, source: String? = nil,
                    isPrivate: Bool = false, pieceLength: Int? = nil, createdBy: String? = "torrentdown",
                    creationDate: Date? = nil) {
            self.trackers = trackers
            self.webSeeds = webSeeds
            self.comment = comment
            self.source = source
            self.isPrivate = isPrivate
            self.pieceLength = pieceLength
            self.createdBy = createdBy
            self.creationDate = creationDate
        }
    }

    public struct HashingProgress: Equatable, Sendable {
        public let bytesHashed: Int64
        public let totalBytes: Int64
        public let piecesHashed: Int
        public let pieceCount: Int

        public init(bytesHashed: Int64, totalBytes: Int64, piecesHashed: Int, pieceCount: Int) {
            self.bytesHashed = bytesHashed
            self.totalBytes = totalBytes
            self.piecesHashed = piecesHashed
            self.pieceCount = pieceCount
        }

        public var fraction: Double {
            totalBytes > 0 ? min(1, Double(bytesHashed) / Double(totalBytes)) : 0
        }
    }

    public struct Output: Sendable {
        /// The encoded .torrent file.
        public let data: Data
        /// The torrent as the importer sees it (info hash, files, trackers).
        public let preview: TorrentPreview
        public let magnetURI: String
        public let pieceLength: Int
    }

    public enum CreationError: Error, Equatable, Sendable {
        case notFound
        case emptyContent
        case tooManyFiles
        case folderTooDeep
        case unsafeName(String)
        case unreadable(String)
        case changedWhileHashing(String)
        case invalidTracker(String)
        case invalidWebSeed(String)
        case invalidPieceLength
        case fieldTooLong(String)
        case cancelled
        case internalFailure(String)

        public var localizedReason: String {
            switch self {
            case .notFound: return "The file or folder no longer exists."
            case .emptyContent: return "There's nothing to share: the selection is empty or every file is 0 bytes."
            case .tooManyFiles: return "The folder has more than \(TorrentCreator.maxFiles) files."
            case .folderTooDeep: return "The folder is nested too deeply."
            case .unsafeName(let name): return "\"\(name)\" can't be used in a torrent. Rename it and try again."
            case .unreadable(let name): return "\"\(name)\" couldn't be read."
            case .changedWhileHashing(let name): return "\"\(name)\" changed while it was being hashed. Try again when it's finished changing."
            case .invalidTracker(let url): return "\"\(url)\" isn't a valid public http, https or udp tracker."
            case .invalidWebSeed(let url): return "\"\(url)\" isn't a valid http or https web seed."
            case .invalidPieceLength: return "Piece size must be a power of two from 16 KiB to 16 MiB."
            case .fieldTooLong(let field): return "The \(field) is too long."
            case .cancelled: return "Torrent creation was cancelled."
            case .internalFailure(let detail): return "The torrent couldn't be built (\(detail))."
            }
        }
    }

    // MARK: - Scanning

    /// Lists the files a torrent of `url` would contain. Hidden files (starting
    /// with ".") and symbolic links are skipped; files are ordered by name so the
    /// result is deterministic.
    public static func scan(_ url: URL, includeHidden: Bool = false) throws -> Content {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard fm.fileExists(atPath: url.path) else { throw CreationError.notFound }
        let name = url.lastPathComponent
        guard PathSanitizer.sanitizeComponent(name) == name else { throw CreationError.unsafeName(name) }

        let values = try? url.resourceValues(forKeys: keys)
        if values?.isSymbolicLink == true { throw CreationError.unreadable(name) }

        if values?.isDirectory != true {
            guard let size = values?.fileSize else { throw CreationError.unreadable(name) }
            let content = Content(name: name, root: url, isDirectory: false,
                                  files: [Content.File(url: url, path: [], size: Int64(size))])
            guard content.totalSize > 0 else { throw CreationError.emptyContent }
            return content
        }

        var files: [Content.File] = []
        func walk(_ directory: URL, prefix: [String], depth: Int) throws {
            guard depth < maxFolderDepth else { throw CreationError.folderTooDeep }
            let children: [URL]
            do {
                children = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [])
            } catch {
                throw CreationError.unreadable(directory.lastPathComponent)
            }
            let sorted = children.sorted { $0.lastPathComponent.utf8.lexicographicallyPrecedes($1.lastPathComponent.utf8) }
            for child in sorted {
                let childName = child.lastPathComponent
                if !includeHidden && childName.hasPrefix(".") { continue }
                guard let v = try? child.resourceValues(forKeys: keys) else { throw CreationError.unreadable(childName) }
                if v.isSymbolicLink == true { continue }
                guard PathSanitizer.sanitizeComponent(childName) == childName else {
                    throw CreationError.unsafeName(childName)
                }
                if v.isDirectory == true {
                    try walk(child, prefix: prefix + [childName], depth: depth + 1)
                } else if v.isRegularFile == true {
                    files.append(Content.File(url: child, path: prefix + [childName], size: Int64(v.fileSize ?? 0)))
                    if files.count > maxFiles { throw CreationError.tooManyFiles }
                }
            }
        }
        try walk(url, prefix: [], depth: 0)

        let content = Content(name: name, root: url, isDirectory: true, files: files)
        guard !files.isEmpty, content.totalSize > 0 else { throw CreationError.emptyContent }
        return content
    }

    // MARK: - Piece size

    /// The smallest power-of-two piece (16 KiB...16 MiB) that keeps the torrent at
    /// or under `targetPieceCount` pieces.
    public static func automaticPieceLength(for totalSize: Int64) -> Int {
        var length = minPieceLength
        while length < maxPieceLength && (totalSize + Int64(length) - 1) / Int64(length) > targetPieceCount {
            length *= 2
        }
        return length
    }

    // MARK: - Validation

    /// Validates and de-duplicates tracker URLs. Throws on the first invalid one.
    public static func validatedTrackers(_ raw: [String]) throws -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            switch TrackerValidator.validate(trimmed) {
            case .success(let url):
                if seen.insert(url).inserted { out.append(url) }
            case .failure:
                throw CreationError.invalidTracker(trimmed)
            }
        }
        return out
    }

    /// Validates and de-duplicates web seed URLs (http/https, a host, no credentials).
    public static func validatedWebSeeds(_ raw: [String]) throws -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard trimmed.utf8.count <= TrackerValidator.maxLength,
                  !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || $0 == " " }),
                  let components = URLComponents(string: trimmed),
                  let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = components.host, !host.isEmpty,
                  components.user == nil, components.password == nil
            else { throw CreationError.invalidWebSeed(trimmed) }
            if seen.insert(trimmed).inserted { out.append(trimmed) }
        }
        return out
    }

    // MARK: - Creating

    /// Hashes `content` and builds the torrent. `progress` is called as data is
    /// read; return false from it to cancel (throws `CreationError.cancelled`).
    public static func create(_ content: Content, options: Options,
                              progress: (HashingProgress) -> Bool = { _ in true }) throws -> Output {
        let trackers = try validatedTrackers(options.trackers)
        let webSeeds = try validatedWebSeeds(options.webSeeds)
        let comment = options.comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = options.source?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comment, comment.count > maxCommentLength { throw CreationError.fieldTooLong("comment") }
        if let source, source.count > maxSourceLength { throw CreationError.fieldTooLong("source") }
        guard PathSanitizer.sanitizeComponent(content.name) == content.name else {
            throw CreationError.unsafeName(content.name)
        }
        guard !content.files.isEmpty, content.totalSize > 0 else { throw CreationError.emptyContent }
        guard content.files.count <= maxFiles else { throw CreationError.tooManyFiles }

        let totalSize = content.totalSize
        let pieceLength = options.pieceLength ?? automaticPieceLength(for: totalSize)
        guard pieceLengths.contains(pieceLength) else { throw CreationError.invalidPieceLength }

        let pieces = try hashPieces(of: content, pieceLength: pieceLength, progress: progress)

        var info: [String: BencodeValue] = [
            "name": .string(content.name),
            "piece length": .integer(Int64(pieceLength)),
            "pieces": .bytes(pieces),
        ]
        if content.isDirectory {
            info["files"] = .list(content.files.map { file in
                BencodeValue.dict([
                    "length": .integer(file.size),
                    "path": .list(file.path.map { BencodeValue.string($0) }),
                ])
            })
        } else {
            info["length"] = .integer(totalSize)
        }
        if options.isPrivate { info["private"] = .integer(1) }
        if let source, !source.isEmpty { info["source"] = .string(source) }

        var root: [String: BencodeValue] = ["info": .dict(info)]
        if let first = trackers.first {
            root["announce"] = .string(first)
            root["announce-list"] = .list(trackers.map { BencodeValue.list([.string($0)]) })
        }
        if !webSeeds.isEmpty { root["url-list"] = .list(webSeeds.map { BencodeValue.string($0) }) }
        if let comment, !comment.isEmpty { root["comment"] = .string(comment) }
        if let createdBy = options.createdBy, !createdBy.isEmpty { root["created by"] = .string(String(createdBy.prefix(200))) }
        if let date = options.creationDate { root["creation date"] = .integer(Int64(date.timeIntervalSince1970)) }

        let data = BencodeEncoder.encode(.dict(root))
        let preview: TorrentPreview
        do {
            preview = try TorrentFileParser.parse(data)
        } catch {
            throw CreationError.internalFailure(String(describing: error))
        }
        let magnet = MagnetLink(infoHashV1: preview.infoHashV1, infoHashV2: nil, displayName: content.name,
                                trackers: trackers, webSeeds: webSeeds, exactLength: totalSize)
        return Output(data: data, preview: preview, magnetURI: magnet.canonicalURI, pieceLength: pieceLength)
    }

    /// SHA-1 of every piece, concatenated (20 bytes per piece).
    static func hashPieces(of content: Content, pieceLength: Int,
                           progress: (HashingProgress) -> Bool) throws -> Data {
        let totalSize = content.totalSize
        let pieceCount = Int((totalSize + Int64(pieceLength) - 1) / Int64(pieceLength))
        let readSize = min(pieceLength, 1 << 20)
        var hasher = PieceHasher(pieceLength: pieceLength, expectedPieces: pieceCount)
        var hashed: Int64 = 0

        guard progress(HashingProgress(bytesHashed: 0, totalBytes: totalSize, piecesHashed: 0, pieceCount: pieceCount)) else {
            throw CreationError.cancelled
        }
        for file in content.files where file.size > 0 {
            let displayName = file.path.last ?? content.name
            let handle: FileHandle
            do {
                handle = try FileHandle(forReadingFrom: file.url)
            } catch {
                throw CreationError.unreadable(displayName)
            }
            defer { try? handle.close() }

            var remaining = file.size
            while remaining > 0 {
                let want = Int(min(Int64(min(readSize, hasher.room)), remaining))
                let chunk = try withPool { () throws -> Data in
                    try Self.readChunk(handle, count: want, name: displayName)
                }
                guard !chunk.isEmpty else { throw CreationError.changedWhileHashing(displayName) }
                hasher.consume(chunk)
                remaining -= Int64(chunk.count)
                hashed += Int64(chunk.count)
                let update = HashingProgress(bytesHashed: hashed, totalBytes: totalSize,
                                             piecesHashed: hasher.count, pieceCount: pieceCount)
                guard progress(update) else { throw CreationError.cancelled }
            }
            let currentSize = (try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
            if let currentSize, currentSize != file.size { throw CreationError.changedWhileHashing(displayName) }
        }
        hasher.finish()
        guard hasher.count == pieceCount else { throw CreationError.internalFailure("piece count mismatch") }
        return hasher.pieces
    }

    private static func readChunk(_ handle: FileHandle, count: Int, name: String) throws -> Data {
        do {
            return try handle.read(upToCount: count) ?? Data()
        } catch {
            throw CreationError.unreadable(name)
        }
    }

    static func sha1(_ data: Data) -> Data {
        #if canImport(CryptoKit)
        return Data(Insecure.SHA1.hash(data: data))
        #else
        return Data(SHA1.digest(data))
        #endif
    }

    /// Drains autoreleased Foundation objects each read on Apple platforms, so
    /// hashing a large folder doesn't build up memory.
    private static func withPool<T>(_ body: () throws -> T) rethrows -> T {
        #if canImport(ObjectiveC)
        return try autoreleasepool(invoking: body)
        #else
        return try body()
        #endif
    }
}

/// Accumulates bytes into fixed-size pieces and records each piece's SHA-1.
struct PieceHasher {
    let pieceLength: Int
    private(set) var pieces: Data
    private(set) var count = 0
    private var buffer: Data

    init(pieceLength: Int, expectedPieces: Int) {
        self.pieceLength = pieceLength
        pieces = Data(capacity: max(0, expectedPieces) * 20)
        buffer = Data(capacity: pieceLength)
    }

    /// Bytes still needed to complete the current piece.
    var room: Int { pieceLength - buffer.count }

    /// Adds bytes; callers never pass more than `room`.
    mutating func consume(_ chunk: Data) {
        buffer.append(chunk)
        if buffer.count >= pieceLength { flush() }
    }

    /// Hashes the final, shorter piece if there is one.
    mutating func finish() {
        if !buffer.isEmpty { flush() }
    }

    private mutating func flush() {
        pieces.append(TorrentCreator.sha1(buffer))
        buffer.removeAll(keepingCapacity: true)
        count += 1
    }
}
