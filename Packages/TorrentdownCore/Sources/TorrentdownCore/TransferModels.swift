import Foundation

/// Where a transfer came from. Torrent file bytes are stored by the app, not here.
public enum TransferSource: Codable, Equatable, Sendable {
    case magnet(String)
    case torrentFile
}

/// What the user wants a transfer to be doing. The engine's actual state is
/// reported separately (`TransferSnapshot`) so the UI never claims activity the
/// engine is not performing.
public enum TransferIntent: String, Codable, Sendable, CaseIterable {
    /// Metadata is being fetched or the user still has to choose files.
    case awaitingSelection
    /// Waiting for a free download slot.
    case queued
    /// Should be running: downloading, or seeding once complete.
    case active
    /// Paused by the user before completion.
    case paused
    /// Complete and seeding was stopped manually.
    case seedingStopped
}

public struct TransferRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var infoHash: String
    public var name: String
    public var source: TransferSource
    public var addedAt: Date
    public var completedAt: Date?
    public var intent: TransferIntent
    /// Save directory relative to the app's Documents directory.
    public var savePathRelative: String
    /// Engine file priorities by index (nil = download everything).
    public var filePriorities: [Int]?
    /// Bytes per second; 0 = unlimited.
    public var downloadLimit: Int
    public var uploadLimit: Int
    public var manualOrder: Int
    public var totalSize: Int64?
    public var isPrivate: Bool
    public var lastKnownProgress: Double
    public var lastError: String?
    /// User-edited tracker list; nil = use the torrent's own trackers.
    public var customTrackers: [String]?

    public init(id: UUID = UUID(), infoHash: String, name: String, source: TransferSource,
                addedAt: Date = Date(), completedAt: Date? = nil, intent: TransferIntent,
                savePathRelative: String, filePriorities: [Int]? = nil, downloadLimit: Int = 0,
                uploadLimit: Int = 0, manualOrder: Int = 0, totalSize: Int64? = nil, isPrivate: Bool = false,
                lastKnownProgress: Double = 0, lastError: String? = nil, customTrackers: [String]? = nil) {
        self.id = id
        self.infoHash = infoHash
        self.name = name
        self.source = source
        self.addedAt = addedAt
        self.completedAt = completedAt
        self.intent = intent
        self.savePathRelative = savePathRelative
        self.filePriorities = filePriorities
        self.downloadLimit = downloadLimit
        self.uploadLimit = uploadLimit
        self.manualOrder = manualOrder
        self.totalSize = totalSize
        self.isPrivate = isPrivate
        self.lastKnownProgress = lastKnownProgress
        self.lastError = lastError
        self.customTrackers = customTrackers
    }

    public var isComplete: Bool { completedAt != nil }

    /// Whether the engine should have this torrent running (not paused).
    public var wantsEngineRunning: Bool {
        switch intent {
        case .awaitingSelection, .active: return true
        case .queued, .paused, .seedingStopped: return false
        }
    }
}

/// Engine-reported state of a torrent.
public enum EngineTorrentState: String, Codable, Sendable {
    case checkingFiles
    case downloadingMetadata
    case downloading
    case finished
    case seeding
    case checkingResumeData
    case unknown
}

/// Live statistics read from the engine. Never synthesized.
public struct TransferSnapshot: Equatable, Sendable {
    public var infoHash: String
    public var name: String
    public var state: EngineTorrentState
    public var isPaused: Bool
    public var hasMetadata: Bool
    public var isFinished: Bool
    public var isSeeding: Bool
    public var progress: Double
    public var downloadRate: Int64
    public var uploadRate: Int64
    public var totalDownloaded: Int64
    public var totalUploaded: Int64
    public var totalWanted: Int64
    public var totalWantedDone: Int64
    public var totalSize: Int64
    public var peers: Int
    public var seeds: Int
    public var connectCandidates: Int
    public var swarmSeeds: Int
    public var swarmPeers: Int
    public var errorMessage: String?
    public var currentTracker: String?

    public init(infoHash: String, name: String = "", state: EngineTorrentState = .unknown, isPaused: Bool = false,
                hasMetadata: Bool = false, isFinished: Bool = false, isSeeding: Bool = false, progress: Double = 0,
                downloadRate: Int64 = 0, uploadRate: Int64 = 0, totalDownloaded: Int64 = 0, totalUploaded: Int64 = 0,
                totalWanted: Int64 = 0, totalWantedDone: Int64 = 0, totalSize: Int64 = 0, peers: Int = 0, seeds: Int = 0,
                connectCandidates: Int = 0, swarmSeeds: Int = -1, swarmPeers: Int = -1, errorMessage: String? = nil,
                currentTracker: String? = nil) {
        self.infoHash = infoHash
        self.name = name
        self.state = state
        self.isPaused = isPaused
        self.hasMetadata = hasMetadata
        self.isFinished = isFinished
        self.isSeeding = isSeeding
        self.progress = progress
        self.downloadRate = downloadRate
        self.uploadRate = uploadRate
        self.totalDownloaded = totalDownloaded
        self.totalUploaded = totalUploaded
        self.totalWanted = totalWanted
        self.totalWantedDone = totalWantedDone
        self.totalSize = totalSize
        self.peers = peers
        self.seeds = seeds
        self.connectCandidates = connectCandidates
        self.swarmSeeds = swarmSeeds
        self.swarmPeers = swarmPeers
        self.errorMessage = errorMessage
        self.currentTracker = currentTracker
    }

    /// Remaining bytes of the selected files.
    public var remainingBytes: Int64 { max(0, totalWanted - totalWantedDone) }

    /// Estimated seconds remaining, or nil when it cannot be calculated honestly.
    public var estimatedTimeRemaining: TimeInterval? {
        TransferMath.eta(remainingBytes: remainingBytes, bytesPerSecond: downloadRate)
    }

    /// Upload/download ratio, or nil before anything was downloaded.
    public var shareRatio: Double? {
        totalDownloaded > 0 ? Double(totalUploaded) / Double(totalDownloaded) : nil
    }
}

public struct EngineFile: Identifiable, Equatable, Sendable {
    public let index: Int
    public let path: String
    public let size: Int64
    public let downloaded: Int64
    public let priority: Int
    public let isPadding: Bool

    public var id: Int { index }
    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    public var progress: Double { size > 0 ? min(1, Double(downloaded) / Double(size)) : 1 }
    public var isSelected: Bool { priority > 0 }

    public init(index: Int, path: String, size: Int64, downloaded: Int64, priority: Int, isPadding: Bool = false) {
        self.index = index
        self.path = path
        self.size = size
        self.downloaded = downloaded
        self.priority = priority
        self.isPadding = isPadding
    }
}

public struct TrackerStatus: Identifiable, Equatable, Sendable {
    public enum State: String, Sendable {
        case notContacted, updating, working, error
    }

    public let url: String
    public let tier: Int
    public let state: State
    public let message: String?
    public let seeds: Int?
    public let peers: Int?

    public var id: String { url }

    public init(url: String, tier: Int, state: State, message: String? = nil, seeds: Int? = nil, peers: Int? = nil) {
        self.url = url
        self.tier = tier
        self.state = state
        self.message = message
        self.seeds = seeds
        self.peers = peers
    }
}

public enum EngineEvent: Equatable, Sendable {
    case added(infoHash: String)
    case metadataReceived(infoHash: String)
    case finished(infoHash: String)
    case paused(infoHash: String)
    case resumed(infoHash: String)
    case removed(infoHash: String)
    case torrentError(infoHash: String, message: String)
    case fileError(infoHash: String, message: String)
    case trackerError(infoHash: String, url: String, message: String)
    case resumeData(infoHash: String, data: Data)
    case listenFailed(message: String)
}

public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case inProgress, completed, removed, removedWithData
    }

    public var id: UUID
    public var infoHash: String
    public var name: String
    public var addedAt: Date
    public var completedAt: Date?
    public var removedAt: Date?
    public var totalSize: Int64?
    public var outcome: Outcome

    public init(id: UUID, infoHash: String, name: String, addedAt: Date, completedAt: Date? = nil,
                removedAt: Date? = nil, totalSize: Int64? = nil, outcome: Outcome = .inProgress) {
        self.id = id
        self.infoHash = infoHash
        self.name = name
        self.addedAt = addedAt
        self.completedAt = completedAt
        self.removedAt = removedAt
        self.totalSize = totalSize
        self.outcome = outcome
    }
}

public enum TransferMath {
    /// ETA in seconds; nil when the rate is zero, nothing remains, or the estimate exceeds a year.
    public static func eta(remainingBytes: Int64, bytesPerSecond: Int64) -> TimeInterval? {
        guard remainingBytes > 0, bytesPerSecond > 0 else { return nil }
        let seconds = Double(remainingBytes) / Double(bytesPerSecond)
        guard seconds.isFinite, seconds <= 365 * 24 * 3600 else { return nil }
        return seconds.rounded(.up)
    }
}
