import Foundation

public enum EngineAvailability: Equatable, Sendable {
    case available(version: String)
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

public struct EngineConfiguration: Equatable, Sendable {
    public var downloadRateLimit: Int
    public var uploadRateLimit: Int
    public var enableDHT: Bool
    public var enableLSD: Bool
    public var enableUPnP: Bool
    public var enableNATPMP: Bool
    public var listenPort: Int
    public var announceToAllTrackers: Bool
    public var userAgent: String

    public init(downloadRateLimit: Int = 0, uploadRateLimit: Int = 0, enableDHT: Bool = true, enableLSD: Bool = false,
                enableUPnP: Bool = false, enableNATPMP: Bool = false, listenPort: Int = 6881,
                announceToAllTrackers: Bool = true, userAgent: String = "torrentdown/1.0") {
        self.downloadRateLimit = downloadRateLimit
        self.uploadRateLimit = uploadRateLimit
        self.enableDHT = enableDHT
        self.enableLSD = enableLSD
        self.enableUPnP = enableUPnP
        self.enableNATPMP = enableNATPMP
        self.listenPort = listenPort
        self.announceToAllTrackers = announceToAllTrackers
        self.userAgent = userAgent
    }
}

public struct AddTorrentRequest: Sendable {
    public enum Source: Sendable {
        case magnet(String)
        case torrentFile(Data)
    }

    public var source: Source
    /// Absolute directory the engine writes into.
    public var savePath: String
    /// Engine resume data from a previous session, if any.
    public var resumeData: Data?
    public var filePriorities: [Int]?
    public var startPaused: Bool
    /// Fetch metadata only; download nothing until priorities are set.
    public var metadataOnly: Bool
    public var downloadLimit: Int
    public var uploadLimit: Int
    /// Replaces the torrent's tracker list when non-nil (already validated).
    public var trackers: [String]?

    public init(source: Source, savePath: String, resumeData: Data? = nil, filePriorities: [Int]? = nil,
                startPaused: Bool = false, metadataOnly: Bool = false, downloadLimit: Int = 0, uploadLimit: Int = 0,
                trackers: [String]? = nil) {
        self.source = source
        self.savePath = savePath
        self.resumeData = resumeData
        self.filePriorities = filePriorities
        self.startPaused = startPaused
        self.metadataOnly = metadataOnly
        self.downloadLimit = downloadLimit
        self.uploadLimit = uploadLimit
        self.trackers = trackers
    }
}

public enum EngineError: Error, Equatable, Sendable {
    case unavailable(String)
    case notRunning
    case invalidInput(String)
    case duplicate(infoHash: String)
    case engineFailure(String)
}

public extension EngineError {
    var localizedReason: String {
        switch self {
        case .unavailable(let r): return r
        case .notRunning: return "The torrent engine is not running."
        case .invalidInput(let r): return r
        case .duplicate: return "This torrent is already in your list."
        case .engineFailure(let r): return r
        }
    }
}

/// The boundary between the app and a BitTorrent implementation. Implementations
/// must be safe to call from any thread.
public protocol TorrentEngine: AnyObject, Sendable {
    var availability: EngineAvailability { get }
    var isRunning: Bool { get }

    func start(configuration: EngineConfiguration, sessionState: Data?) throws
    /// Stops the session and returns state to persist (DHT routing table etc.).
    func stop() -> Data?
    func apply(configuration: EngineConfiguration)
    /// Pauses or resumes all network activity without changing per-torrent state.
    func setNetworkSuspended(_ suspended: Bool)

    /// Parses a .torrent file with the engine's own parser, giving authoritative file indexes.
    func inspectTorrentFile(_ data: Data) throws -> TorrentPreview

    /// Adds a torrent and returns its info-hash key.
    @discardableResult
    func add(_ request: AddTorrentRequest) throws -> String
    func remove(infoHash: String, deleteFiles: Bool)
    func pause(infoHash: String)
    func resume(infoHash: String)
    func setFilePriorities(_ priorities: [Int], infoHash: String)
    func setRateLimits(download: Int, upload: Int, infoHash: String)

    func snapshots() -> [TransferSnapshot]
    func files(infoHash: String) -> [EngineFile]
    func trackers(infoHash: String) -> [TrackerStatus]
    func replaceTrackers(_ urls: [String], infoHash: String)
    func forceReannounce(infoHash: String)
    /// Metadata of a running torrent once known (magnets: after metadata arrives).
    func preview(infoHash: String) -> TorrentPreview?
    /// Exports the .torrent bytes once metadata is known.
    func torrentFileData(infoHash: String) -> Data?

    /// Requests resume data for every torrent; results arrive as `.resumeData` events.
    func requestResumeData()
    func popEvents() -> [EngineEvent]
}
