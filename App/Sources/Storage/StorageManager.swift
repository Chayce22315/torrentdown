import Foundation
import TorrentdownCore

/// Owns every on-disk location the app uses. Paths are stored relative to the
/// Documents directory because the absolute container path can change between
/// launches and app updates, and should never be shown to the user.
final class StorageManager: @unchecked Sendable {
    let documentsURL: URL
    let downloadsURL: URL
    let importsURL: URL
    let supportURL: URL
    private let resumeURL: URL
    private let torrentsURL: URL
    private let fileManager = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    static let downloadsFolderName = "Downloads"
    static let importsFolderName = "Imported"
    static let createdTorrentsFolderName = "Created Torrents"

    init(documentsURL: URL? = nil, supportURL: URL? = nil) {
        let fm = FileManager.default
        let docs = documentsURL ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = supportURL
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("torrentdown", isDirectory: true)
        self.documentsURL = docs
        self.downloadsURL = docs.appendingPathComponent(Self.downloadsFolderName, isDirectory: true)
        self.importsURL = docs.appendingPathComponent(Self.importsFolderName, isDirectory: true)
        self.supportURL = support
        self.resumeURL = support.appendingPathComponent("Resume", isDirectory: true)
        self.torrentsURL = support.appendingPathComponent("Torrents", isDirectory: true)
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func prepareDirectories() throws {
        for url in [documentsURL, downloadsURL, importsURL, supportURL, resumeURL, torrentsURL] {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        // Downloads can be re-fetched and may be very large; keep them out of device backups.
        var downloads = downloadsURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? downloads.setResourceValues(values)
    }

    // MARK: - JSON state

    private func url(for name: String) -> URL { supportURL.appendingPathComponent(name) }

    private func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(for: name)) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, to name: String) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(for: name), options: [.atomic])
    }

    func loadSettings() -> AppSettings { load(AppSettings.self, from: "settings.json") ?? AppSettings() }
    func saveSettings(_ settings: AppSettings) { save(settings, to: "settings.json") }

    func loadTransfers() -> [TransferRecord] {
        (load([TransferRecord].self, from: "transfers.json") ?? []).filter { Hex.isHex($0.infoHash, length: 40) }
    }
    func saveTransfers(_ records: [TransferRecord]) { save(records, to: "transfers.json") }

    func loadHistory() -> [HistoryEntry] { load([HistoryEntry].self, from: "history.json") ?? [] }
    func saveHistory(_ history: [HistoryEntry]) { save(history, to: "history.json") }

    func loadSessionState() -> Data? { try? Data(contentsOf: url(for: "session.state")) }
    func saveSessionState(_ data: Data) { try? data.write(to: url(for: "session.state"), options: [.atomic]) }

    // MARK: - Resume data and torrent files

    private func resumeFile(_ infoHash: String) -> URL? {
        guard Hex.isHex(infoHash, length: 40) else { return nil }
        return resumeURL.appendingPathComponent(infoHash.lowercased() + ".fastresume")
    }

    func resumeData(for infoHash: String) -> Data? {
        resumeFile(infoHash).flatMap { try? Data(contentsOf: $0) }
    }

    func saveResumeData(_ data: Data, for infoHash: String) {
        guard let url = resumeFile(infoHash), data.count < 128 * 1024 * 1024 else { return }
        try? data.write(to: url, options: [.atomic])
    }

    func deleteResumeData(for infoHash: String) {
        if let url = resumeFile(infoHash) { try? fileManager.removeItem(at: url) }
    }

    private func torrentFile(_ id: UUID) -> URL {
        torrentsURL.appendingPathComponent(id.uuidString + ".torrent")
    }

    func torrentData(for id: UUID) -> Data? { try? Data(contentsOf: torrentFile(id)) }

    func saveTorrentData(_ data: Data, for id: UUID) throws {
        try data.write(to: torrentFile(id), options: [.atomic])
    }

    func deleteTorrentData(for id: UUID) { try? fileManager.removeItem(at: torrentFile(id)) }

    // MARK: - Download locations

    /// Picks a save directory for a torrent whose top-level item is `contentName`.
    /// Uses Downloads/ unless that name is taken, then Downloads/<name> (n)/.
    func savePathRelative(forContentName contentName: String, existing: [TransferRecord]) -> String {
        let base = Self.downloadsFolderName
        let taken = existing.contains { $0.savePathRelative == base && $0.name == contentName }
        let exists = fileManager.fileExists(atPath: downloadsURL.appendingPathComponent(contentName).path)
        guard taken || exists else { return base }
        var n = 2
        while true {
            let candidate = "\(contentName) (\(n))"
            let rel = base + "/" + candidate
            if !fileManager.fileExists(atPath: downloadsURL.appendingPathComponent(candidate).path)
                && !existing.contains(where: { $0.savePathRelative == rel }) {
                return rel
            }
            n += 1
        }
    }

    func absoluteURL(forRelative relative: String) -> URL? {
        PathSanitizer.resolve(relative: relative, against: documentsURL)
    }

    func ensureDirectory(relative: String) throws -> URL {
        guard let url = absoluteURL(forRelative: relative) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Deletes a transfer's downloaded content without the engine (used when the
    /// engine is not running). Only ever deletes inside Documents/Downloads.
    func deleteContent(savePathRelative: String, contentName: String) throws {
        guard let saveDir = absoluteURL(forRelative: savePathRelative),
              let component = PathSanitizer.sanitizeComponent(contentName) else { return }
        let target = saveDir.appendingPathComponent(component)
        guard PathSanitizer.resolve(relative: PathSanitizer.displayPath(of: target, relativeTo: downloadsURL),
                                    against: downloadsURL) != nil,
              target.standardizedFileURL.path.hasPrefix(downloadsURL.standardizedFileURL.path + "/") else { return }
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.removeItem(at: target)
        }
        // Remove a now-empty per-torrent folder such as "Downloads/Name (2)".
        if savePathRelative != Self.downloadsFolderName,
           let contents = try? fileManager.contentsOfDirectory(atPath: saveDir.path), contents.isEmpty {
            try? fileManager.removeItem(at: saveDir)
        }
    }

    func displayPath(_ url: URL) -> String {
        PathSanitizer.displayPath(of: url, relativeTo: documentsURL)
    }

    var availableCapacity: Int64? {
        let values = try? documentsURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    var totalCapacity: Int64? {
        let values = try? documentsURL.resourceValues(forKeys: [.volumeTotalCapacityKey])
        return values?.volumeTotalCapacity.map(Int64.init)
    }

    // MARK: - Importing user files

    /// Copies a user-picked file into Documents/Imported, never overwriting.
    func importFile(from source: URL) throws -> URL {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let name = PathSanitizer.sanitizeComponent(source.lastPathComponent) ?? "Imported file"
        var destination = importsURL.appendingPathComponent(name)
        var n = 2
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        while fileManager.fileExists(atPath: destination.path) {
            let candidate = ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)"
            destination = importsURL.appendingPathComponent(candidate)
            n += 1
        }
        try fileManager.createDirectory(at: importsURL, withIntermediateDirectories: true)
        try fileManager.copyItem(at: source, to: destination)
        return destination
    }

    /// Where the Torrent Maker saves the .torrent files it makes (visible in the Files app).
    var createdTorrentsURL: URL {
        documentsURL.appendingPathComponent(Self.createdTorrentsFolderName, isDirectory: true)
    }

    /// Saves a .torrent made by the Torrent Maker into Documents/Created Torrents, never overwriting.
    func saveCreatedTorrent(_ data: Data, name: String) throws -> URL {
        let folder = createdTorrentsURL
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var stem = PathSanitizer.sanitizeComponent(name) ?? "Torrent"
        while stem.utf8.count > 200 { stem.removeLast() }
        var destination = folder.appendingPathComponent(stem + ".torrent")
        var n = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(stem) (\(n)).torrent")
            n += 1
        }
        try data.write(to: destination, options: [.withoutOverwriting])
        return destination
    }

    /// Reads a small user-provided file (e.g. a .torrent) with a size cap.
    func readExternalFile(_ url: URL, maxBytes: Int) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard data.count <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        return data
    }
}
