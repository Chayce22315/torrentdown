import Foundation
import SwiftUI
import UniformTypeIdentifiers
import TorrentdownCore

/// Creates and restores backups of settings, transfer records and history.
/// Downloaded files are not included; they stay in Documents/Downloads.
@MainActor
final class BackupManager: ObservableObject {
    enum ICloudStatus: Equatable {
        case checking
        case available
        case unavailable(String)
    }

    @Published private(set) var iCloudStatus: ICloudStatus = .checking
    @Published private(set) var lastICloudBackup: Date?
    @Published private(set) var isWorking = false

    static let maxTorrentBytesPerBackup = 50 * 1024 * 1024

    func makeDocument(settings: AppSettings, transfers: [TransferRecord], history: [HistoryEntry],
                      storage: StorageManager) -> BackupDocument {
        var files: [BackupDocument.TorrentFile] = []
        var total = 0
        for record in transfers where record.source == .torrentFile {
            guard let data = storage.torrentData(for: record.id), total + data.count <= Self.maxTorrentBytesPerBackup else { continue }
            total += data.count
            files.append(BackupDocument.TorrentFile(recordID: record.id, data: data))
        }
        return BackupDocument(settings: settings, transfers: transfers, history: history, torrentFiles: files)
    }

    static func defaultFileName(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return "torrentdown-backup-\(f.string(from: date))"
    }

    // MARK: - iCloud Drive

    /// iCloud Drive backup needs the user to be signed in with iCloud Drive on and an
    /// iCloud container entitlement in the build. Never assumed to be available.
    func refreshICloudStatus() async {
        iCloudStatus = .checking
        let status: ICloudStatus = await Task.detached(priority: .utility) {
            guard FileManager.default.ubiquityIdentityToken != nil else {
                return .unavailable("Sign in to iCloud and turn on iCloud Drive to back up there.")
            }
            guard FileManager.default.url(forUbiquityContainerIdentifier: nil) != nil else {
                return .unavailable("This build has no iCloud container. Use \"Export Backup\" and choose iCloud Drive in the file picker instead.")
            }
            return .available
        }.value
        iCloudStatus = status
        if status == .available {
            lastICloudBackup = await Self.latestICloudBackupDate()
        }
    }

    func backupToICloud(_ document: BackupDocument) async throws {
        isWorking = true
        defer { isWorking = false }
        let data = try document.encoded()
        let name = Self.defaultFileName() + ".json"
        try await Task.detached(priority: .utility) {
            guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let dir = container.appendingPathComponent("Documents/Backups", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let target = dir.appendingPathComponent(name)
            var coordinationError: NSError?
            var writeError: Error?
            NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordinationError) { url in
                do { try data.write(to: url, options: [.atomic]) } catch { writeError = error }
            }
            if let coordinationError { throw coordinationError }
            if let writeError { throw writeError }
        }.value
        lastICloudBackup = Date()
    }

    private static func latestICloudBackupDate() async -> Date? {
        await Task.detached(priority: .utility) { () -> Date? in
            guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { return nil }
            let dir = container.appendingPathComponent("Documents/Backups", isDirectory: true)
            let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            return items.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
        }.value
    }
}

/// FileDocument wrapper so backups can be exported with the system document picker
/// (which also lets the user choose iCloud Drive without any entitlement).
struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
