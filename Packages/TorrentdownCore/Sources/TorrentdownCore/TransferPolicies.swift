import Foundation

// MARK: - Queue

public enum QueuePolicy {
    /// Promotes queued transfers into free download slots, in manual queue order.
    /// Seeding (complete) transfers and metadata fetches do not consume slots.
    /// Returns the IDs that should change from `.queued` to `.active`.
    public static func promotions(records: [TransferRecord], maxActiveDownloads: Int) -> [UUID] {
        let limit = max(1, maxActiveDownloads)
        let ordered = records.sorted(by: ManualOrdering.areInIncreasingOrder)
        var activeDownloads = ordered.filter { $0.intent == .active && !$0.isComplete }.count
        var promoted: [UUID] = []
        for record in ordered where record.intent == .queued {
            guard activeDownloads < limit else { break }
            promoted.append(record.id)
            activeDownloads += 1
        }
        return promoted
    }

    /// Applies promotions in place and returns the promoted IDs.
    @discardableResult
    public static func apply(to records: inout [TransferRecord], maxActiveDownloads: Int) -> [UUID] {
        let ids = promotions(records: records, maxActiveDownloads: maxActiveDownloads)
        let set = Set(ids)
        for i in records.indices where set.contains(records[i].id) {
            records[i].intent = .active
        }
        return ids
    }
}

// MARK: - Ordering

public enum ManualOrdering {
    public static func areInIncreasingOrder(_ a: TransferRecord, _ b: TransferRecord) -> Bool {
        if a.manualOrder != b.manualOrder { return a.manualOrder < b.manualOrder }
        return a.addedAt < b.addedAt
    }

    /// Moves items (as displayed in `ordered`) and renumbers `manualOrder` 0..n.
    public static func move(_ ordered: [TransferRecord], fromOffsets source: IndexSet, toOffset destination: Int) -> [TransferRecord] {
        var items = ordered
        let moving = source.sorted().map { items[$0] }
        for index in source.sorted(by: >) { items.remove(at: index) }
        let removedBefore = source.filter { $0 < destination }.count
        let insertAt = max(0, min(items.count, destination - removedBefore))
        items.insert(contentsOf: moving, at: insertAt)
        for i in items.indices { items[i].manualOrder = i }
        return items
    }

    public static func nextOrder(after records: [TransferRecord]) -> Int {
        (records.map(\.manualOrder).max() ?? -1) + 1
    }
}

public enum TransferSortMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case manual, dateAdded, name, progress, speed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: return "Manual"
        case .dateAdded: return "Date Added"
        case .name: return "Name"
        case .progress: return "Progress"
        case .speed: return "Speed"
        }
    }
}

public enum TransferSorter {
    public static func sort(_ records: [TransferRecord], mode: TransferSortMode, ascending: Bool,
                            snapshots: [String: TransferSnapshot]) -> [TransferRecord] {
        func progress(_ r: TransferRecord) -> Double { snapshots[r.infoHash]?.progress ?? r.lastKnownProgress }
        func speed(_ r: TransferRecord) -> Int64 {
            guard let s = snapshots[r.infoHash] else { return 0 }
            return s.downloadRate + s.uploadRate
        }

        let sorted: [TransferRecord]
        switch mode {
        case .manual:
            return records.sorted(by: ManualOrdering.areInIncreasingOrder)
        case .dateAdded:
            sorted = records.sorted { $0.addedAt != $1.addedAt ? $0.addedAt < $1.addedAt : $0.id.uuidString < $1.id.uuidString }
        case .name:
            sorted = records.sorted {
                let c = $0.name.localizedStandardCompare($1.name)
                return c != .orderedSame ? c == .orderedAscending : $0.addedAt < $1.addedAt
            }
        case .progress:
            sorted = records.sorted { progress($0) != progress($1) ? progress($0) < progress($1) : $0.addedAt < $1.addedAt }
        case .speed:
            sorted = records.sorted { speed($0) != speed($1) ? speed($0) < speed($1) : $0.addedAt < $1.addedAt }
        }
        return ascending ? sorted : sorted.reversed()
    }
}

// MARK: - Network

public struct NetworkPathInfo: Equatable, Sendable {
    public var isSatisfied: Bool
    public var usesWiFi: Bool
    public var usesCellular: Bool
    public var usesWired: Bool

    public init(isSatisfied: Bool, usesWiFi: Bool = false, usesCellular: Bool = false, usesWired: Bool = false) {
        self.isSatisfied = isSatisfied
        self.usesWiFi = usesWiFi
        self.usesCellular = usesCellular
        self.usesWired = usesWired
    }
}

public enum NetworkDecision: Equatable, Sendable {
    case allowed
    case blocked(Reason)

    public enum Reason: Equatable, Sendable {
        case offline
        case cellularDisabled
        case wifiDisabled
    }

    public var isAllowed: Bool { self == .allowed }
}

public enum NetworkPolicy {
    public static func evaluate(_ path: NetworkPathInfo, allowWiFi: Bool, allowCellular: Bool) -> NetworkDecision {
        guard path.isSatisfied else { return .blocked(.offline) }
        // Wi-Fi and wired take precedence when present (iOS prefers them over cellular).
        if path.usesWiFi || path.usesWired {
            return allowWiFi ? .allowed : .blocked(.wifiDisabled)
        }
        if path.usesCellular {
            return allowCellular ? .allowed : .blocked(.cellularDisabled)
        }
        // Other interfaces (e.g. VPN-only or loopback paths) follow the Wi-Fi setting.
        return allowWiFi ? .allowed : .blocked(.wifiDisabled)
    }
}

public extension NetworkDecision.Reason {
    var message: String {
        switch self {
        case .offline: return "No network connection"
        case .cellularDisabled: return "Cellular transfers are turned off"
        case .wifiDisabled: return "Wi-Fi transfers are turned off"
        }
    }
}

// MARK: - Display state

/// What the UI shows for a transfer, derived from user intent plus real engine state.
public enum TransferDisplayState: Equatable, Sendable {
    case engineUnavailable
    case waitingForNetwork(NetworkDecision.Reason)
    case starting
    case fetchingMetadata
    case awaitingSelection
    case queued
    case checking
    case downloading
    case searchingForPeers
    case seeding
    case paused
    case seedingStopped
    case error(String)

    public var title: String {
        switch self {
        case .engineUnavailable: return "Engine not running"
        case .waitingForNetwork(let r): return r.message
        case .starting: return "Starting"
        case .fetchingMetadata: return "Fetching metadata"
        case .awaitingSelection: return "Choose files"
        case .queued: return "Queued"
        case .checking: return "Checking"
        case .downloading: return "Downloading"
        case .searchingForPeers: return "Searching for peers"
        case .seeding: return "Seeding"
        case .paused: return "Paused"
        case .seedingStopped: return "Completed"
        case .error: return "Error"
        }
    }

    /// True only when the engine is actually moving data or working on the torrent.
    public var isActive: Bool {
        switch self {
        case .downloading, .seeding, .fetchingMetadata, .checking, .searchingForPeers: return true
        default: return false
        }
    }

    public static func derive(record: TransferRecord, snapshot: TransferSnapshot?, engineRunning: Bool,
                              network: NetworkDecision) -> TransferDisplayState {
        switch record.intent {
        case .paused: return .paused
        case .seedingStopped: return .seedingStopped
        case .queued: return .queued
        case .active, .awaitingSelection: break
        }
        guard engineRunning else { return .engineUnavailable }
        if case .blocked(let reason) = network { return .waitingForNetwork(reason) }
        guard let snapshot else { return .starting }
        if let error = snapshot.errorMessage, !error.isEmpty { return .error(error) }
        if !snapshot.hasMetadata || snapshot.state == .downloadingMetadata { return .fetchingMetadata }
        if record.intent == .awaitingSelection { return .awaitingSelection }
        if snapshot.isPaused { return .starting }
        switch snapshot.state {
        case .checkingFiles, .checkingResumeData: return .checking
        case .seeding, .finished: return .seeding
        case .downloading:
            if snapshot.isFinished || snapshot.isSeeding { return .seeding }
            return snapshot.downloadRate == 0 && snapshot.peers == 0 ? .searchingForPeers : .downloading
        case .downloadingMetadata: return .fetchingMetadata
        case .unknown: return .starting
        }
    }
}
