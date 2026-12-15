import Foundation
import TorrentdownCore

/// `TorrentEngine` backed by libtorrent through the Objective-C++ bridge.
final class LibtorrentEngine: TorrentEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var session: TDSession?

    var availability: EngineAvailability {
        if TDSession.isAvailable {
            return .available(version: "libtorrent \(TDSession.libraryVersion)")
        }
        return .unavailable(reason: "This build of torrentdown was compiled without libtorrent, so it cannot download. "
            + "Build libtorrent with scripts/build-libtorrent.sh and rebuild the app.")
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return session != nil
    }

    private var current: TDSession? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    func start(configuration: EngineConfiguration, sessionState: Data?) throws {
        guard TDSession.isAvailable else {
            if case .unavailable(let reason) = availability { throw EngineError.unavailable(reason) }
            throw EngineError.unavailable("libtorrent is unavailable")
        }
        lock.lock()
        defer { lock.unlock() }
        guard session == nil else { return }
        do {
            session = try TDSession(settings: Self.makeSettings(configuration), stateData: sessionState)
        } catch {
            throw EngineError.engineFailure(error.localizedDescription)
        }
    }

    func stop() -> Data? {
        lock.lock()
        let s = session
        session = nil
        lock.unlock()
        guard let s else { return nil }
        let state = s.sessionStateData()
        s.shutdown()
        return state
    }

    func apply(configuration: EngineConfiguration) {
        current?.apply(settings: Self.makeSettings(configuration))
    }

    func setNetworkSuspended(_ suspended: Bool) {
        current?.setSessionPaused(suspended)
    }

    func inspectTorrentFile(_ data: Data) throws -> TorrentPreview {
        do {
            return Self.preview(from: try TDSession.inspectTorrent(data: data))
        } catch {
            throw EngineError.invalidInput(error.localizedDescription)
        }
    }

    @discardableResult
    func add(_ request: AddTorrentRequest) throws -> String {
        guard let session = current else { throw EngineError.notRunning }
        let params = TDAddParams()
        switch request.source {
        case .magnet(let uri): params.magnetURI = uri
        case .torrentFile(let data): params.torrentData = data
        }
        params.savePath = request.savePath
        params.resumeData = request.resumeData
        params.filePriorities = request.filePriorities?.map { NSNumber(value: $0) }
        params.trackers = request.trackers
        params.startPaused = request.startPaused
        params.metadataOnly = request.metadataOnly
        params.downloadLimit = Int32(clamping: request.downloadLimit)
        params.uploadLimit = Int32(clamping: request.uploadLimit)
        do {
            return try session.addTorrent(params)
        } catch let error as NSError {
            if error.domain == TDSessionErrorDomain && error.code == 3 {
                throw EngineError.duplicate(infoHash: "")
            }
            throw EngineError.engineFailure(error.localizedDescription)
        }
    }

    func remove(infoHash: String, deleteFiles: Bool) {
        current?.removeTorrent(infoHash, deleteFiles: deleteFiles)
    }

    func pause(infoHash: String) {
        current?.pauseTorrent(infoHash)
    }

    func resume(infoHash: String) {
        current?.resumeTorrent(infoHash)
    }

    func setFilePriorities(_ priorities: [Int], infoHash: String) {
        current?.setFilePriorities(priorities.map { NSNumber(value: $0) }, forTorrent: infoHash)
    }

    func setRateLimits(download: Int, upload: Int, infoHash: String) {
        current?.setLimits(download: Int32(clamping: download), upload: Int32(clamping: upload), forTorrent: infoHash)
    }

    func snapshots() -> [TransferSnapshot] {
        guard let session = current else { return [] }
        return session.allStatuses().map { s in
            TransferSnapshot(
                infoHash: s.infoHash,
                name: s.name,
                state: Self.state(s.state),
                isPaused: s.paused,
                hasMetadata: s.hasMetadata,
                isFinished: s.finished,
                isSeeding: s.seeding,
                progress: s.progress,
                downloadRate: s.downloadRate,
                uploadRate: s.uploadRate,
                totalDownloaded: s.totalDownloaded,
                totalUploaded: s.totalUploaded,
                totalWanted: s.totalWanted,
                totalWantedDone: s.totalWantedDone,
                totalSize: s.totalSize,
                peers: Int(s.numPeers),
                seeds: Int(s.numSeeds),
                connectCandidates: Int(s.listPeers),
                swarmSeeds: Int(s.swarmComplete),
                swarmPeers: Int(s.swarmIncomplete),
                errorMessage: s.errorMessage,
                currentTracker: s.currentTracker
            )
        }
    }

    func files(infoHash: String) -> [EngineFile] {
        guard let session = current else { return [] }
        return session.files(forTorrent: infoHash).map {
            EngineFile(index: $0.index, path: $0.path, size: $0.size, downloaded: $0.downloaded,
                       priority: $0.priority, isPadding: $0.padding)
        }
    }

    func trackers(infoHash: String) -> [TrackerStatus] {
        guard let session = current else { return [] }
        return session.trackers(forTorrent: infoHash).map { t in
            let state: TrackerStatus.State
            if t.updating { state = .updating }
            else if t.working { state = .working }
            else if t.failed { state = .error }
            else { state = .notContacted }
            return TrackerStatus(url: t.url, tier: t.tier, state: state, message: t.message,
                                 seeds: t.scrapeComplete >= 0 ? t.scrapeComplete : nil,
                                 peers: t.scrapeIncomplete >= 0 ? t.scrapeIncomplete : nil)
        }
    }

    func replaceTrackers(_ urls: [String], infoHash: String) {
        current?.replaceTrackers(urls, forTorrent: infoHash)
    }

    func forceReannounce(infoHash: String) {
        current?.forceReannounce(infoHash)
    }

    func preview(infoHash: String) -> TorrentPreview? {
        guard let info = current?.info(forTorrent: infoHash) else { return nil }
        return Self.preview(from: info)
    }

    func torrentFileData(infoHash: String) -> Data? {
        current?.torrentFile(forTorrent: infoHash)
    }

    func requestResumeData() {
        current?.requestResumeData()
    }

    func popEvents() -> [EngineEvent] {
        guard let session = current else { return [] }
        return session.popEvents().compactMap { e -> EngineEvent? in
            let hash = e.infoHash
            switch e.kind {
            case .added: return .added(infoHash: hash)
            case .metadataReceived: return .metadataReceived(infoHash: hash)
            case .finished: return .finished(infoHash: hash)
            case .paused: return .paused(infoHash: hash)
            case .resumed: return .resumed(infoHash: hash)
            case .removed: return .removed(infoHash: hash)
            case .torrentError: return .torrentError(infoHash: hash, message: e.message ?? "Unknown error")
            case .fileError: return .fileError(infoHash: hash, message: e.message ?? "File error")
            case .trackerError: return .trackerError(infoHash: hash, url: e.url ?? "", message: e.message ?? "Tracker error")
            case .resumeData:
                guard let data = e.data else { return nil }
                return .resumeData(infoHash: hash, data: data)
            case .listenFailed: return .listenFailed(message: e.message ?? "Could not open a listening port")
            @unknown default: return nil
            }
        }
    }

    // MARK: - Mapping

    private static func makeSettings(_ c: EngineConfiguration) -> TDSessionSettings {
        let s = TDSessionSettings()
        s.downloadRateLimit = Int32(clamping: c.downloadRateLimit)
        s.uploadRateLimit = Int32(clamping: c.uploadRateLimit)
        s.enableDHT = c.enableDHT
        s.enableLSD = c.enableLSD
        s.enableUPnP = c.enableUPnP
        s.enableNATPMP = c.enableNATPMP
        s.listenPort = Int32(clamping: c.listenPort)
        s.announceToAllTrackers = c.announceToAllTrackers
        s.userAgent = c.userAgent
        return s
    }

    private static func state(_ s: TDTorrentState) -> EngineTorrentState {
        switch s {
        case .checkingFiles: return .checkingFiles
        case .downloadingMetadata: return .downloadingMetadata
        case .downloading: return .downloading
        case .finished: return .finished
        case .seeding: return .seeding
        case .checkingResumeData: return .checkingResumeData
        case .unknown: return .unknown
        @unknown default: return .unknown
        }
    }

    static func preview(from info: TDTorrentInfo) -> TorrentPreview {
        let files = info.files.map { f -> TorrentPreview.File in
            let components = f.path.split(separator: "/").map(String.init)
            let safe = PathSanitizer.sanitizeComponents(components)?.joined(separator: "/") ?? "file \(f.index)"
            return TorrentPreview.File(index: f.index, path: safe, size: f.size, isPadding: f.padding)
        }
        let trackers = TrackerValidator.sanitize(info.trackers)
        return TorrentPreview(
            name: PathSanitizer.sanitizeComponent(info.name) ?? "Untitled",
            infoHashV1: info.infoHashV1,
            infoHashV2: info.infoHashV2,
            files: files,
            trackers: trackers.accepted,
            rejectedTrackers: trackers.rejected,
            webSeeds: info.webSeeds,
            isPrivate: info.isPrivate,
            comment: info.comment,
            createdBy: info.creator,
            creationDate: info.creationDate,
            pieceLength: info.pieceLength,
            pieceCount: info.pieceCount
        )
    }
}
