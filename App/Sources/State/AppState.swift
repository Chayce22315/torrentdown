import Combine
import Foundation
import SwiftUI
import UIKit
import TorrentdownCore

enum PendingImport: Identifiable {
    case magnet(MagnetLink)
    case torrentFile(data: Data, preview: TorrentPreview)
    case chooseFiles(recordID: UUID)

    var id: String {
        switch self {
        case .magnet(let link): return "magnet-" + link.infoHashKey
        case .torrentFile(_, let preview): return "torrent-" + preview.infoHashKey
        case .chooseFiles(let id): return "choose-" + id.uuidString
        }
    }
}

/// Total transfer speed at one engine poll, for the speed graph.
struct RateSample: Equatable {
    let download: Int64
    let upload: Int64
}

struct AppAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

enum StartMode: String, CaseIterable, Identifiable {
    case now, queue, paused
    var id: String { rawValue }
    var title: String {
        switch self {
        case .now: return "Start Now"
        case .queue: return "Add to Queue"
        case .paused: return "Add Paused"
        }
    }
}

/// The single observable source of truth for the UI. User intent lives in
/// `records`; real engine state lives in `snapshots`. Views combine them through
/// `displayState(for:)`, which never reports activity the engine isn't doing.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState.live()

    @Published var settings: AppSettings {
        didSet { if settings != oldValue { settingsDidChange(from: oldValue) } }
    }
    @Published var records: [TransferRecord] = []
    @Published private(set) var snapshots: [String: TransferSnapshot] = [:]
    /// Recent total speeds (one sample per engine poll, oldest first), only from real engine data.
    @Published private(set) var rateHistory: [RateSample] = []
    @Published var history: [HistoryEntry] = []
    @Published private(set) var engineAvailability: EngineAvailability
    @Published private(set) var engineRunning = false
    @Published var engineMessage: String?
    @Published private(set) var networkDecision: NetworkDecision = .blocked(.offline)
    @Published var pendingImport: PendingImport?
    @Published var alert: AppAlert?
    @Published var requestedTab: AppTab?
    /// A file or folder the Files tab asked the Torrent Maker to open.
    @Published var makerSource: URL?
    @Published private(set) var isBootstrapped = false

    let engine: TorrentEngine
    let storage: StorageManager
    let notifications: NotificationManager
    let security: SecurityManager
    let backup: BackupManager
    let network: NetworkMonitor
    let liveActivities: LiveActivityManager

    private var pollTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var needsPersist = false
    private var lastPersist = Date.distantPast
    private var lastResumeRequest = Date()
    private var settingsSaveTask: Task<Void, Never>?

    init(engine: TorrentEngine, storage: StorageManager, notifications: NotificationManager,
         security: SecurityManager, backup: BackupManager, network: NetworkMonitor,
         liveActivities: LiveActivityManager) {
        self.engine = engine
        self.storage = storage
        self.notifications = notifications
        self.security = security
        self.backup = backup
        self.network = network
        self.liveActivities = liveActivities
        self.settings = storage.loadSettings()
        self.engineAvailability = engine.availability
    }

    static func live() -> AppState {
        AppState(engine: EngineFactory.makeDefault(), storage: StorageManager(), notifications: NotificationManager(),
                 security: SecurityManager(), backup: BackupManager(), network: NetworkMonitor(),
                 liveActivities: LiveActivityManager())
    }

    // MARK: - Lifecycle

    /// Loads persisted state, starts the engine and restores transfers. Safe to call repeatedly.
    func bootstrap(startNetworkMonitor: Bool = true) {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        do {
            try storage.prepareDirectories()
        } catch {
            alert = AppAlert(title: "Storage unavailable", message: error.localizedDescription)
        }
        records = storage.loadTransfers()
        history = storage.loadHistory()
        notifications.configure()
        security.lockAtLaunch(enabled: settings.appLockEnabled)

        if startNetworkMonitor {
            network.$path.combineLatest(network.$hasReceivedPath)
                .sink { [weak self] path, received in
                    Task { @MainActor [weak self] in self?.updateNetworkDecision(path: path, received: received) }
                }
                .store(in: &cancellables)
            network.start()
        } else {
            networkDecision = .allowed
        }

        startEngine()
        startPolling()
    }

    func startEngine() {
        engineAvailability = engine.availability
        guard engineAvailability.isAvailable else {
            engineRunning = false
            if case .unavailable(let reason) = engineAvailability { engineMessage = reason }
            return
        }
        do {
            try engine.start(configuration: settings.engineConfiguration, sessionState: storage.loadSessionState())
            engineRunning = engine.isRunning
            engine.setNetworkSuspended(!networkDecision.isAllowed)
            restoreTransfers()
        } catch {
            engineRunning = false
            engineMessage = (error as? EngineError)?.localizedReason ?? error.localizedDescription
        }
    }

    /// Stops the engine and saves its state (app termination).
    func shutdown() {
        persist(immediately: true)
        if let state = engine.stop() {
            storage.saveSessionState(state)
        }
        engineRunning = false
        pollTask?.cancel()
    }

    private func restoreTransfers() {
        for i in records.indices {
            do {
                let key = try addToEngine(records[i], resumeData: storage.resumeData(for: records[i].infoHash))
                records[i].infoHash = key
                records[i].lastError = nil
            } catch let error as EngineError {
                if case .duplicate = error { continue }
                records[i].lastError = error.localizedReason
            } catch {
                records[i].lastError = error.localizedDescription
            }
        }
        persist(immediately: true)
    }

    /// Adds a record's torrent to the engine; returns the engine's info-hash key.
    @discardableResult
    func addToEngine(_ record: TransferRecord, resumeData: Data?) throws -> String {
        let source: AddTorrentRequest.Source
        switch record.source {
        case .magnet(let uri):
            source = .magnet(uri)
        case .torrentFile:
            guard let data = storage.torrentData(for: record.id) else {
                throw EngineError.invalidInput("The .torrent file for this transfer is missing.")
            }
            source = .torrentFile(data)
        }
        let saveURL = try storage.ensureDirectory(relative: record.savePathRelative)
        let request = AddTorrentRequest(
            source: source,
            savePath: saveURL.path,
            resumeData: resumeData,
            filePriorities: record.filePriorities,
            startPaused: !record.wantsEngineRunning,
            metadataOnly: record.intent == .awaitingSelection && record.filePriorities == nil,
            downloadLimit: record.downloadLimit,
            uploadLimit: record.uploadLimit,
            trackers: record.customTrackers
        )
        return try engine.add(request)
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    /// Reads engine state once and reconciles records with it.
    func tick() async {
        guard engineRunning else { return }
        let engine = self.engine
        let result = await Task.detached(priority: .userInitiated) { () -> ([TransferSnapshot], [EngineEvent]) in
            (engine.snapshots(), engine.popEvents())
        }.value
        apply(snapshots: result.0, events: result.1)
    }

    func apply(snapshots list: [TransferSnapshot], events: [EngineEvent]) {
        var map: [String: TransferSnapshot] = [:]
        for s in list { map[s.infoHash] = s }
        snapshots = map
        recordRateSample(download: list.reduce(0) { $0 + $1.downloadRate }, upload: list.reduce(0) { $0 + $1.uploadRate })

        for event in events { handle(event) }

        for i in records.indices {
            guard let snap = map[records[i].infoHash] else { continue }
            if snap.hasMetadata {
                if let name = PathSanitizer.sanitizeComponent(snap.name), !name.isEmpty, records[i].name != name {
                    records[i].name = name
                    needsPersist = true
                }
                if (records[i].totalSize ?? 0) == 0, snap.totalWanted > 0, records[i].intent != .awaitingSelection {
                    records[i].totalSize = snap.totalWanted
                    needsPersist = true
                }
            }
            if abs(records[i].lastKnownProgress - snap.progress) >= 0.001 {
                records[i].lastKnownProgress = snap.progress
                needsPersist = true
            }
            checkCompletion(index: i, snapshot: snap)
            if let message = snap.errorMessage, !message.isEmpty, records[i].lastError != message {
                records[i].lastError = message
                notify(.error, records[i], detail: message)
                needsPersist = true
            }
        }

        runQueue()
        refreshLiveActivity()

        if Date().timeIntervalSince(lastResumeRequest) > 60 {
            lastResumeRequest = Date()
            engine.requestResumeData()
        }
        persist(immediately: false)
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .resumeData(let hash, let data):
            if records.contains(where: { $0.infoHash == hash }) {
                storage.saveResumeData(data, for: hash)
            }
        case .finished(let hash):
            if let i = records.firstIndex(where: { $0.infoHash == hash }), let snap = snapshots[hash] {
                checkCompletion(index: i, snapshot: snap)
            }
        case .torrentError(let hash, let message), .fileError(let hash, let message):
            if let i = records.firstIndex(where: { $0.infoHash == hash }) {
                records[i].lastError = message
                notify(.error, records[i], detail: message)
                needsPersist = true
            }
        case .listenFailed(let message):
            engineMessage = "Could not listen for incoming connections (\(message)). Outgoing connections still work."
        case .metadataReceived(let hash):
            if let i = records.firstIndex(where: { $0.infoHash == hash }), let preview = engine.preview(infoHash: hash) {
                records[i].name = preview.name
                records[i].isPrivate = preview.isPrivate
                needsPersist = true
            }
        case .added, .paused, .resumed, .removed, .trackerError:
            // User-initiated state changes are notified from the actions themselves;
            // tracker errors are shown in the tracker list rather than as alerts.
            break
        }
    }

    private func checkCompletion(index i: Int, snapshot snap: TransferSnapshot) {
        guard records[i].completedAt == nil, records[i].intent == .active, snap.hasMetadata,
              snap.totalWanted > 0, snap.isFinished || snap.isSeeding || snap.state == .seeding || snap.state == .finished
        else { return }
        records[i].completedAt = Date()
        records[i].lastKnownProgress = 1
        records[i].lastError = nil
        updateHistory(for: records[i], outcome: .completed)
        notify(.completed, records[i])
        notify(.seedingStarted, records[i])
        engine.requestResumeData()
        needsPersist = true
    }

    /// Promotes queued transfers into free download slots.
    @discardableResult
    func runQueue(resumedID: UUID? = nil) -> [UUID] {
        guard engineRunning else { return [] }
        let promoted = QueuePolicy.apply(to: &records, maxActiveDownloads: settings.maxActiveDownloads)
        for id in promoted {
            guard let r = records.first(where: { $0.id == id }) else { continue }
            engine.resume(infoHash: r.infoHash)
            notify(id == resumedID ? .resumed : .started, r)
        }
        if !promoted.isEmpty { persist(immediately: true) }
        return promoted
    }

    // MARK: - Live Activity

    /// Pushes the current download summary to the Live Activity (throttled by the manager).
    func refreshLiveActivity() {
        let summary = TransferActivitySummary.make(records: records, snapshots: snapshots,
                                                   engineRunning: engineRunning, network: networkDecision)
        liveActivities.update(summary: summary, enabled: settings.liveActivitiesEnabled,
                              hideNames: settings.appLockEnabled, accentHex: settings.theme.palette.accent?.hexString,
                              gradientHex: settings.theme.palette.gradient.map(\.hexString))
    }

    // MARK: - Network

    private func updateNetworkDecision(path: NetworkPathInfo, received: Bool) {
        let decision = received
            ? NetworkPolicy.evaluate(path, allowWiFi: settings.allowWiFi, allowCellular: settings.allowCellular)
            : .blocked(.offline)
        if decision != networkDecision { networkDecision = decision }
        engine.setNetworkSuspended(!decision.isAllowed)
    }

    // MARK: - Settings

    private func settingsDidChange(from old: AppSettings) {
        if settings.engineConfiguration != old.engineConfiguration {
            engine.apply(configuration: settings.engineConfiguration)
        }
        if settings.allowWiFi != old.allowWiFi || settings.allowCellular != old.allowCellular {
            updateNetworkDecision(path: network.path, received: network.hasReceivedPath)
        }
        if settings.maxActiveDownloads != old.maxActiveDownloads {
            runQueue()
        }
        if !settings.appLockEnabled && old.appLockEnabled {
            security.disableLock()
        }
        if settings.liveActivitiesEnabled != old.liveActivitiesEnabled || settings.appLockEnabled != old.appLockEnabled {
            if !settings.liveActivitiesEnabled { liveActivities.endAll() }
            refreshLiveActivity()
        }
        settingsSaveTask?.cancel()
        let snapshot = settings
        let storage = self.storage
        settingsSaveTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            storage.saveSettings(snapshot)
        }
    }

    // MARK: - Persistence

    func persist(immediately: Bool) {
        if immediately || (needsPersist && Date().timeIntervalSince(lastPersist) > 10) {
            storage.saveTransfers(records)
            storage.saveHistory(history)
            needsPersist = false
            lastPersist = Date()
        }
    }

    func updateHistory(for record: TransferRecord, outcome: HistoryEntry.Outcome) {
        if let i = history.firstIndex(where: { $0.id == record.id }) {
            history[i].name = record.name
            history[i].totalSize = record.totalSize
            history[i].completedAt = record.completedAt ?? history[i].completedAt
            if outcome == .removed || outcome == .removedWithData { history[i].removedAt = Date() }
            history[i].outcome = outcome
        } else {
            history.insert(HistoryEntry(id: record.id, infoHash: record.infoHash, name: record.name, addedAt: record.addedAt,
                                        completedAt: record.completedAt, totalSize: record.totalSize, outcome: outcome), at: 0)
        }
    }

    func notify(_ kind: TransferNotificationKind, _ record: TransferRecord, detail: String? = nil) {
        notifications.post(kind, transferName: record.name, transferID: record.id, detail: detail,
                           preferences: settings.notifications)
    }

    // MARK: - Derived state

    func displayState(for record: TransferRecord) -> TransferDisplayState {
        TransferDisplayState.derive(record: record, snapshot: snapshots[record.infoHash], engineRunning: engineRunning,
                                    network: networkDecision)
    }

    func snapshot(for record: TransferRecord) -> TransferSnapshot? {
        snapshots[record.infoHash]
    }

    func record(id: UUID) -> TransferRecord? {
        records.first { $0.id == id }
    }

    var sortedRecords: [TransferRecord] {
        TransferSorter.sort(records, mode: settings.sortMode, ascending: settings.sortAscending, snapshots: snapshots)
    }

    /// Incomplete transfers that are running or waiting, in queue order.
    var queueRecords: [TransferRecord] {
        records.filter { !$0.isComplete && ($0.intent == .active || $0.intent == .queued) }
            .sorted(by: ManualOrdering.areInIncreasingOrder)
    }

    var totalDownloadRate: Int64 { snapshots.values.reduce(0) { $0 + $1.downloadRate } }
    var totalUploadRate: Int64 { snapshots.values.reduce(0) { $0 + $1.uploadRate } }

    static let rateHistoryLength = 90

    private func recordRateSample(download: Int64, upload: Int64) {
        rateHistory.append(RateSample(download: max(0, download), upload: max(0, upload)))
        if rateHistory.count > Self.rateHistoryLength {
            rateHistory.removeFirst(rateHistory.count - Self.rateHistoryLength)
        }
    }

    /// Incomplete transfers that should be running.
    var downloadingCount: Int { records.filter { $0.intent == .active && !$0.isComplete }.count }
    /// Complete transfers that are seeding.
    var seedingCount: Int { records.filter { $0.intent == .active && $0.isComplete }.count }
    var queuedCount: Int { records.filter { $0.intent == .queued }.count }

    var hasActiveTransfers: Bool {
        records.contains { $0.intent == .active || $0.intent == .awaitingSelection }
    }
}
