import Foundation
import TorrentdownCore

/// A deliberately NON-FUNCTIONAL engine used when libtorrent is not compiled in.
/// It never reports progress, peers or speeds, and every mutating call fails or
/// does nothing, so the UI can only ever show "Engine not running".
final class UnavailableEngine: TorrentEngine, @unchecked Sendable {
    let reason: String

    init(reason: String) {
        self.reason = reason
    }

    var availability: EngineAvailability { .unavailable(reason: reason) }
    var isRunning: Bool { false }

    func start(configuration: EngineConfiguration, sessionState: Data?) throws {
        throw EngineError.unavailable(reason)
    }

    func stop() -> Data? { nil }
    func apply(configuration: EngineConfiguration) {}
    func setNetworkSuspended(_ suspended: Bool) {}

    func inspectTorrentFile(_ data: Data) throws -> TorrentPreview {
        // Parsing does not need the engine; this only validates and shows metadata.
        do {
            return try TorrentFileParser.parse(data)
        } catch let error as TorrentFileParser.ParseError {
            throw EngineError.invalidInput(error.localizedReason)
        }
    }

    func add(_ request: AddTorrentRequest) throws -> String {
        throw EngineError.unavailable(reason)
    }

    func remove(infoHash: String, deleteFiles: Bool) {}
    func pause(infoHash: String) {}
    func resume(infoHash: String) {}
    func setFilePriorities(_ priorities: [Int], infoHash: String) {}
    func setRateLimits(download: Int, upload: Int, infoHash: String) {}
    func snapshots() -> [TransferSnapshot] { [] }
    func files(infoHash: String) -> [EngineFile] { [] }
    func trackers(infoHash: String) -> [TrackerStatus] { [] }
    func replaceTrackers(_ urls: [String], infoHash: String) {}
    func forceReannounce(infoHash: String) {}
    func preview(infoHash: String) -> TorrentPreview? { nil }
    func torrentFileData(infoHash: String) -> Data? { nil }
    func requestResumeData() {}
    func popEvents() -> [EngineEvent] { [] }
}

enum EngineFactory {
    static func makeDefault() -> TorrentEngine {
        let engine = LibtorrentEngine()
        if case .unavailable(let reason) = engine.availability {
            return UnavailableEngine(reason: reason)
        }
        return engine
    }
}
