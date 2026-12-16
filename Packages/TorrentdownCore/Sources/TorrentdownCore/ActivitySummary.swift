import Foundation

/// Aggregate state of all downloads, used for the Live Activity. Built only from
/// real engine snapshots, so it never reports progress or speed the engine
/// isn't producing.
public struct TransferActivitySummary: Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        /// At least one download is moving data or looking for peers.
        case downloading
        /// Downloads are waiting for magnet metadata.
        case fetchingMetadata
        /// The current connection isn't allowed (or there is none).
        case waitingForNetwork
        /// The engine isn't running, so nothing can transfer.
        case engineStopped
        /// No downloads are active.
        case idle
    }

    public var phase: Phase
    public var primaryName: String?
    public var activeDownloads: Int
    public var queued: Int
    public var seeding: Int
    /// Byte-weighted progress of the active downloads (0...1).
    public var progress: Double
    public var downloadRate: Int64
    public var uploadRate: Int64
    public var eta: TimeInterval?

    public init(phase: Phase, primaryName: String?, activeDownloads: Int, queued: Int, seeding: Int,
                progress: Double, downloadRate: Int64, uploadRate: Int64, eta: TimeInterval?) {
        self.phase = phase
        self.primaryName = primaryName
        self.activeDownloads = activeDownloads
        self.queued = queued
        self.seeding = seeding
        self.progress = progress
        self.downloadRate = downloadRate
        self.uploadRate = uploadRate
        self.eta = eta
    }

    /// A Live Activity is shown while downloads are active or waiting to run.
    public var shouldShowActivity: Bool { activeDownloads > 0 }

    public static func make(records: [TransferRecord], snapshots: [String: TransferSnapshot],
                            engineRunning: Bool, network: NetworkDecision) -> TransferActivitySummary {
        let downloads = records
            .filter { $0.intent == .active && !$0.isComplete }
            .sorted(by: ManualOrdering.areInIncreasingOrder)
        let queued = records.filter { $0.intent == .queued && !$0.isComplete }.count
        let seeding = records.filter { $0.intent == .active && $0.isComplete }.count

        guard engineRunning else {
            return TransferActivitySummary(phase: downloads.isEmpty ? .idle : .engineStopped,
                                           primaryName: downloads.first?.name, activeDownloads: downloads.count,
                                           queued: queued, seeding: seeding,
                                           progress: averageLastKnown(downloads), downloadRate: 0, uploadRate: 0, eta: nil)
        }

        var wanted: Int64 = 0
        var done: Int64 = 0
        var downRate: Int64 = 0
        var metadataPending = 0
        for record in downloads {
            guard let snap = snapshots[record.infoHash] else { continue }
            if !snap.hasMetadata { metadataPending += 1; continue }
            wanted += snap.totalWanted
            done += min(snap.totalWantedDone, snap.totalWanted)
            downRate += snap.downloadRate
        }
        let upRate = records.compactMap { snapshots[$0.infoHash] }.reduce(Int64(0)) { $0 + $1.uploadRate }
        let progress = wanted > 0 ? Double(done) / Double(wanted) : averageLastKnown(downloads)

        let phase: Phase
        if downloads.isEmpty {
            phase = .idle
        } else if case .blocked = network {
            phase = .waitingForNetwork
        } else if metadataPending == downloads.count {
            phase = .fetchingMetadata
        } else {
            phase = .downloading
        }

        let blocked = phase == .waitingForNetwork
        return TransferActivitySummary(
            phase: phase,
            primaryName: downloads.first?.name,
            activeDownloads: downloads.count,
            queued: queued,
            seeding: seeding,
            progress: min(1, max(0, progress)),
            downloadRate: blocked ? 0 : downRate,
            uploadRate: blocked ? 0 : upRate,
            eta: blocked ? nil : TransferMath.eta(remainingBytes: wanted - done, bytesPerSecond: downRate)
        )
    }

    private static func averageLastKnown(_ records: [TransferRecord]) -> Double {
        guard !records.isEmpty else { return 0 }
        return records.reduce(0) { $0 + $1.lastKnownProgress } / Double(records.count)
    }
}
