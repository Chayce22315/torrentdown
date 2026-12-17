import XCTest
import TorrentdownCore
@testable import torrentdown

/// Scriptable engine for testing AppState without libtorrent or a network.
final class FakeEngine: TorrentEngine, @unchecked Sendable {
    var running = false
    var added: [AddTorrentRequest] = []
    var paused: [String] = []
    var resumed: [String] = []
    var removed: [(String, Bool)] = []
    var priorities: [String: [Int]] = [:]
    var nextSnapshots: [TransferSnapshot] = []
    var nextEvents: [EngineEvent] = []
    var metadata: [String: TorrentPreview] = [:]

    var availability: EngineAvailability { .available(version: "fake") }
    var isRunning: Bool { running }

    func start(configuration: EngineConfiguration, sessionState: Data?) throws { running = true }
    func stop() -> Data? { running = false; return nil }
    func apply(configuration: EngineConfiguration) {}
    func setNetworkSuspended(_ suspended: Bool) {}
    func inspectTorrentFile(_ data: Data) throws -> TorrentPreview { try TorrentFileParser.parse(data) }

    func add(_ request: AddTorrentRequest) throws -> String {
        added.append(request)
        switch request.source {
        case .magnet(let uri): return try MagnetLink.parse(uri).infoHashKey
        case .torrentFile(let data): return try TorrentFileParser.parse(data).infoHashKey
        }
    }

    func remove(infoHash: String, deleteFiles: Bool) { removed.append((infoHash, deleteFiles)) }
    func pause(infoHash: String) { paused.append(infoHash) }
    func resume(infoHash: String) { resumed.append(infoHash) }
    func setFilePriorities(_ p: [Int], infoHash: String) { priorities[infoHash] = p }
    func setRateLimits(download: Int, upload: Int, infoHash: String) {}
    func snapshots() -> [TransferSnapshot] { nextSnapshots }
    func files(infoHash: String) -> [EngineFile] { [] }
    func trackers(infoHash: String) -> [TrackerStatus] { [] }
    func replaceTrackers(_ urls: [String], infoHash: String) {}
    func forceReannounce(infoHash: String) {}
    func preview(infoHash: String) -> TorrentPreview? { metadata[infoHash] }
    func torrentFileData(infoHash: String) -> Data? { nil }
    func requestResumeData() {}
    func popEvents() -> [EngineEvent] {
        defer { nextEvents = [] }
        return nextEvents
    }
}

@MainActor
final class AppStateTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func makeState(engine: TorrentEngine) -> AppState {
        let storage = StorageManager(documentsURL: tempDir.appendingPathComponent("Documents"),
                                     supportURL: tempDir.appendingPathComponent("Support"))
        let state = AppState(engine: engine, storage: storage, notifications: NotificationManager(),
                             security: SecurityManager(), backup: BackupManager(), network: NetworkMonitor(),
                             liveActivities: LiveActivityManager(isAllowed: false))
        state.bootstrap(startNetworkMonitor: false)
        return state
    }

    private func torrent(named name: String) -> (Data, TorrentPreview) {
        let info: BencodeValue = .dict(["name": .string(name), "length": .integer(100), "piece length": .integer(16_384),
                                        "pieces": .bytes(Data(repeating: 1, count: 20))])
        let data = BencodeEncoder.encode(.dict(["info": info]))
        return (data, try! TorrentFileParser.parse(data))
    }

    func testQueueRespectsActiveDownloadLimit() throws {
        let engine = FakeEngine()
        let state = makeState(engine: engine)
        state.settings.maxActiveDownloads = 1

        let (d1, p1) = torrent(named: "one.bin")
        let (d2, p2) = torrent(named: "two.bin")
        let id1 = try state.addTorrentFile(data: d1, preview: p1, selected: [0], mode: .queue)
        let id2 = try state.addTorrentFile(data: d2, preview: p2, selected: [0], mode: .queue)

        XCTAssertEqual(state.record(id: id1)?.intent, .active)
        XCTAssertEqual(state.record(id: id2)?.intent, .queued)
        XCTAssertEqual(engine.added.map(\.startPaused), [true, true])
        XCTAssertTrue(engine.resumed.contains(p1.infoHashKey))
        XCTAssertFalse(engine.resumed.contains(p2.infoHashKey))

        state.pause(id1)
        XCTAssertEqual(state.record(id: id1)?.intent, .paused)
        XCTAssertEqual(state.record(id: id2)?.intent, .active, "pausing frees the slot for the next queued download")
        XCTAssertTrue(engine.resumed.contains(p2.infoHashKey))
    }

    func testCompletionStartsSeedingAndNeverStopsAutomatically() throws {
        let engine = FakeEngine()
        let state = makeState(engine: engine)
        let (data, preview) = torrent(named: "done.bin")
        let id = try state.addTorrentFile(data: data, preview: preview, selected: [0], mode: .now)

        let seeding = TransferSnapshot(infoHash: preview.infoHashKey, name: "done.bin", state: .seeding, hasMetadata: true,
                                       isFinished: true, isSeeding: true, progress: 1, uploadRate: 10, totalWanted: 100,
                                       totalWantedDone: 100, peers: 1)
        state.apply(snapshots: [seeding], events: [.finished(infoHash: preview.infoHashKey)])

        let record = try XCTUnwrap(state.record(id: id))
        XCTAssertNotNil(record.completedAt)
        XCTAssertEqual(record.intent, .active)
        XCTAssertEqual(state.displayState(for: record), .seeding)
        XCTAssertFalse(engine.paused.contains(preview.infoHashKey))
        XCTAssertEqual(state.history.first?.outcome, .completed)

        state.stopSeeding(id)
        XCTAssertEqual(state.record(id: id)?.intent, .seedingStopped)
        XCTAssertTrue(engine.paused.contains(preview.infoHashKey))
    }

    func testRemoveDistinguishesRecordFromData() throws {
        let engine = FakeEngine()
        let state = makeState(engine: engine)
        let (d1, p1) = torrent(named: "keep.bin")
        let (d2, p2) = torrent(named: "delete.bin")
        let keep = try state.addTorrentFile(data: d1, preview: p1, selected: [0], mode: .paused)
        let delete = try state.addTorrentFile(data: d2, preview: p2, selected: [0], mode: .paused)

        state.remove(keep, deleteData: false)
        state.remove(delete, deleteData: true)

        XCTAssertTrue(state.records.isEmpty)
        XCTAssertEqual(engine.removed.map(\.1), [false, true])
        let outcomes = Dictionary(uniqueKeysWithValues: state.history.map { ($0.id, $0.outcome) })
        XCTAssertEqual(outcomes[keep], .removed)
        XCTAssertEqual(outcomes[delete], .removedWithData)
    }

    func testMagnetWaitsForSelectionThenStarts() throws {
        let engine = FakeEngine()
        let state = makeState(engine: engine)
        let hash = String(repeating: "ab", count: 20)
        let id = try state.addMagnet(try MagnetLink.parse("magnet:?xt=urn:btih:\(hash)&dn=Show"))

        XCTAssertEqual(state.record(id: id)?.intent, .awaitingSelection)
        XCTAssertEqual(engine.added.first?.metadataOnly, true)

        let preview = TorrentPreview(name: "Show", infoHashV1: hash, infoHashV2: nil,
                                     files: [.init(index: 0, path: "Show/a.mkv", size: 10), .init(index: 1, path: "Show/b.nfo", size: 1)],
                                     trackers: [])
        try state.confirmSelection(recordID: id, preview: preview, selected: [0], mode: .now)
        XCTAssertEqual(state.record(id: id)?.intent, .active)
        XCTAssertEqual(engine.priorities[hash], [4, 0])
        XCTAssertTrue(engine.resumed.contains(hash))
        XCTAssertThrowsError(try state.addMagnet(try MagnetLink.parse("magnet:?xt=urn:btih:\(hash)")))
    }

    func testUnavailableEngineNeverReportsActivity() throws {
        let state = makeState(engine: UnavailableEngine(reason: "not built"))
        XCTAssertFalse(state.engineRunning)
        XCTAssertEqual(state.engineMessage, "not built")
        let (data, preview) = torrent(named: "x.bin")
        XCTAssertThrowsError(try state.addTorrentFile(data: data, preview: preview, selected: [0], mode: .now))

        let record = TransferRecord(infoHash: preview.infoHashKey, name: "x", source: .torrentFile, intent: .active,
                                    savePathRelative: "Downloads")
        XCTAssertEqual(state.displayState(for: record), .engineUnavailable)
        XCTAssertFalse(state.displayState(for: record).isActive)
    }

    func testRecordsPersistAcrossLaunches() throws {
        let engine = FakeEngine()
        let state = makeState(engine: engine)
        let (data, preview) = torrent(named: "persist.bin")
        let id = try state.addTorrentFile(data: data, preview: preview, selected: [0], mode: .paused)

        let engine2 = FakeEngine()
        let restored = makeState(engine: engine2)
        XCTAssertEqual(restored.record(id: id)?.name, "persist.bin")
        XCTAssertEqual(restored.record(id: id)?.intent, .paused)
        XCTAssertEqual(engine2.added.count, 1)
        XCTAssertEqual(engine2.added.first?.startPaused, true)
    }

    func testRateHistoryRecordsRealTotalsAndIsCapped() {
        let state = makeState(engine: FakeEngine())
        XCTAssertTrue(state.rateHistory.isEmpty, "no samples before the engine reports anything")

        let a = TransferSnapshot(infoHash: String(repeating: "a", count: 40), downloadRate: 1_000, uploadRate: 10)
        let b = TransferSnapshot(infoHash: String(repeating: "b", count: 40), downloadRate: 500, uploadRate: -5)
        state.apply(snapshots: [a, b], events: [])
        XCTAssertEqual(state.rateHistory.last, RateSample(download: 1_500, upload: 5))

        for _ in 0..<(AppState.rateHistoryLength + 10) {
            state.apply(snapshots: [], events: [])
        }
        XCTAssertEqual(state.rateHistory.count, AppState.rateHistoryLength)
        XCTAssertEqual(state.rateHistory.last, RateSample(download: 0, upload: 0))
    }

    func testSeedingACreatedTorrentAddsACompleteRecordInPlace() throws {
        let engine = FakeEngine()
        let state = makeState(engine: engine)
        let fileURL = state.storage.importsURL.appendingPathComponent("song.flac")
        try Data(repeating: 42, count: 50_000).write(to: fileURL)

        let output = try TorrentCreator.create(try TorrentCreator.scan(fileURL),
                                               options: .init(trackers: ["udp://tracker.example.org:6969/announce"]))
        let id = try state.seedCreatedTorrent(data: output.data, preview: output.preview, contentURL: fileURL)

        let record = try XCTUnwrap(state.record(id: id))
        XCTAssertEqual(record.name, "song.flac")
        XCTAssertEqual(record.savePathRelative, StorageManager.importsFolderName, "seeds from where the file already is")
        XCTAssertTrue(record.isComplete)
        XCTAssertEqual(record.intent, .active)
        XCTAssertEqual(record.lastKnownProgress, 1)
        XCTAssertEqual(engine.added.last?.savePath, state.storage.importsURL.path)
        XCTAssertEqual(engine.added.last?.startPaused, false)
        XCTAssertEqual(state.history.first?.outcome, .completed)
        XCTAssertNotNil(state.torrentFileForExport(id), "the .torrent is kept for export and restarts")

        XCTAssertThrowsError(try state.seedCreatedTorrent(data: output.data, preview: output.preview, contentURL: fileURL),
                             "the same torrent can't be added twice")
    }

    func testSeedingRefusesContentOutsideDocuments() throws {
        let state = makeState(engine: FakeEngine())
        let outside = tempDir.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let fileURL = outside.appendingPathComponent("clip.mov")
        try Data(repeating: 1, count: 20_000).write(to: fileURL)

        let output = try TorrentCreator.create(try TorrentCreator.scan(fileURL), options: .init())
        XCTAssertThrowsError(try state.seedCreatedTorrent(data: output.data, preview: output.preview, contentURL: fileURL))
        XCTAssertTrue(state.records.isEmpty)
    }

    func testCreatedTorrentsAreSavedWithoutOverwriting() throws {
        let state = makeState(engine: FakeEngine())
        let first = try state.storage.saveCreatedTorrent(Data([1]), name: "Album")
        let second = try state.storage.saveCreatedTorrent(Data([2]), name: "Album")
        XCTAssertEqual(first.lastPathComponent, "Album.torrent")
        XCTAssertEqual(second.lastPathComponent, "Album (2).torrent")
        XCTAssertEqual(first.deletingLastPathComponent().lastPathComponent, StorageManager.createdTorrentsFolderName)
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
    }
}
