import XCTest
@testable import TorrentdownCore

final class ActivitySummaryTests: XCTestCase {
    private func record(_ name: String, _ hashDigit: Int, intent: TransferIntent, complete: Bool = false, order: Int = 0,
                        progress: Double = 0) -> TransferRecord {
        TransferRecord(infoHash: String(repeating: "0", count: 39) + "\(hashDigit)", name: name, source: .torrentFile,
                       completedAt: complete ? Date() : nil, intent: intent, savePathRelative: "Downloads",
                       manualOrder: order, lastKnownProgress: progress)
    }

    func testAggregatesActiveDownloadsByBytes() {
        let a = record("A", 1, intent: .active, order: 0)
        let b = record("B", 2, intent: .active, order: 1)
        let seed = record("S", 3, intent: .active, complete: true)
        let q = record("Q", 4, intent: .queued)
        let snaps = [
            a.infoHash: TransferSnapshot(infoHash: a.infoHash, state: .downloading, hasMetadata: true,
                                         downloadRate: 100, uploadRate: 5, totalWanted: 1_000, totalWantedDone: 500, peers: 2),
            b.infoHash: TransferSnapshot(infoHash: b.infoHash, state: .downloading, hasMetadata: true,
                                         downloadRate: 300, totalWanted: 3_000, totalWantedDone: 0, peers: 1),
            seed.infoHash: TransferSnapshot(infoHash: seed.infoHash, state: .seeding, hasMetadata: true, isFinished: true,
                                            isSeeding: true, uploadRate: 50, totalWanted: 10, totalWantedDone: 10)
        ]
        let s = TransferActivitySummary.make(records: [b, a, seed, q], snapshots: snaps, engineRunning: true, network: .allowed)
        XCTAssertEqual(s.phase, .downloading)
        XCTAssertEqual(s.primaryName, "A")
        XCTAssertEqual(s.activeDownloads, 2)
        XCTAssertEqual(s.queued, 1)
        XCTAssertEqual(s.seeding, 1)
        XCTAssertEqual(s.progress, 0.125, accuracy: 0.0001)
        XCTAssertEqual(s.downloadRate, 400)
        XCTAssertEqual(s.uploadRate, 55)
        XCTAssertEqual(s.eta, 9) // 3500 bytes at 400 B/s, rounded up
        XCTAssertTrue(s.shouldShowActivity)
    }

    func testNeverReportsSpeedWhenEngineStoppedOrNetworkBlocked() {
        let a = record("A", 1, intent: .active, progress: 0.4)
        let snap = TransferSnapshot(infoHash: a.infoHash, state: .downloading, hasMetadata: true,
                                    downloadRate: 999, totalWanted: 100, totalWantedDone: 40, peers: 3)
        let stopped = TransferActivitySummary.make(records: [a], snapshots: [a.infoHash: snap], engineRunning: false, network: .allowed)
        XCTAssertEqual(stopped.phase, .engineStopped)
        XCTAssertEqual(stopped.downloadRate, 0)
        XCTAssertNil(stopped.eta)
        XCTAssertEqual(stopped.progress, 0.4, accuracy: 0.0001)

        let blocked = TransferActivitySummary.make(records: [a], snapshots: [a.infoHash: snap], engineRunning: true,
                                                   network: .blocked(.cellularDisabled))
        XCTAssertEqual(blocked.phase, .waitingForNetwork)
        XCTAssertEqual(blocked.downloadRate, 0)
        XCTAssertNil(blocked.eta)
    }

    func testMetadataAndIdlePhases() {
        let magnet = record("M", 1, intent: .active)
        let noMeta = TransferSnapshot(infoHash: magnet.infoHash, state: .downloadingMetadata)
        let s = TransferActivitySummary.make(records: [magnet], snapshots: [magnet.infoHash: noMeta], engineRunning: true, network: .allowed)
        XCTAssertEqual(s.phase, .fetchingMetadata)

        let paused = record("P", 2, intent: .paused)
        let idle = TransferActivitySummary.make(records: [paused], snapshots: [:], engineRunning: true, network: .allowed)
        XCTAssertEqual(idle.phase, .idle)
        XCTAssertFalse(idle.shouldShowActivity)
    }

    func testSettingDefaultsAndDecoding() throws {
        XCTAssertTrue(AppSettings().liveActivitiesEnabled)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"liveActivitiesEnabled": false}"#.utf8))
        XCTAssertFalse(decoded.liveActivitiesEnabled)
    }
}
