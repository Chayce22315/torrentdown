import Foundation
import TorrentdownCore

/// User-initiated operations on transfers.
extension AppState {
    enum ActionError: LocalizedError {
        case engineNotRunning
        case duplicate(String)
        case noFilesSelected
        case invalid(String)

        var errorDescription: String? {
            switch self {
            case .engineNotRunning:
                return "The torrent engine is not running, so transfers can't be added right now."
            case .duplicate(let name):
                return "\"\(name)\" is already in your transfers."
            case .noFilesSelected:
                return "Select at least one file to download."
            case .invalid(let message):
                return message
            }
        }
    }

    // MARK: - Importing

    func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "magnet" {
            handleMagnetText(url.absoluteString)
        } else if url.scheme?.lowercased() == "torrentdown" {
            // Opened from the Live Activity or another internal link.
            requestedTab = url.host == "queue" ? .queue : .downloads
        } else if url.isFileURL {
            importTorrentFile(at: url)
        } else {
            alert = AppAlert(title: "Unsupported link", message: "torrentdown can open magnet links and .torrent files.")
        }
    }

    func handleMagnetText(_ text: String) {
        do {
            pendingImport = .magnet(try MagnetLink.parse(text))
        } catch let error as MagnetLink.ParseError {
            alert = AppAlert(title: "Invalid magnet link", message: error.localizedReason)
        } catch {
            alert = AppAlert(title: "Invalid magnet link", message: error.localizedDescription)
        }
    }

    func importTorrentFile(at url: URL) {
        // Files opened from other apps are copied by iOS into Documents/Inbox; remove our copy once read.
        let inbox = storage.documentsURL.appendingPathComponent("Inbox").standardizedFileURL.path + "/"
        defer {
            if url.standardizedFileURL.path.hasPrefix(inbox) { try? FileManager.default.removeItem(at: url) }
        }
        do {
            let data = try storage.readExternalFile(url, maxBytes: TorrentFileParser.maxFileSize)
            pendingImport = .torrentFile(data: data, preview: try inspectTorrent(data))
        } catch let error as TorrentFileParser.ParseError {
            alert = AppAlert(title: "Invalid torrent file", message: error.localizedReason)
        } catch let error as EngineError {
            alert = AppAlert(title: "Invalid torrent file", message: error.localizedReason)
        } catch {
            alert = AppAlert(title: "Couldn't open file", message: error.localizedDescription)
        }
    }

    /// Validates with the strict Swift parser first, then uses the engine's parser (when
    /// available) for authoritative file indexes. Tracker validation always comes from ours.
    func inspectTorrent(_ data: Data) throws -> TorrentPreview {
        let validated = try TorrentFileParser.parse(data)
        guard engineRunning, var preview = try? engine.inspectTorrentFile(data) else { return validated }
        preview.trackers = validated.trackers
        preview.rejectedTrackers = validated.rejectedTrackers
        return preview
    }

    // MARK: - Adding

    /// Adds a magnet in metadata-only mode; the user picks files once metadata arrives.
    @discardableResult
    func addMagnet(_ link: MagnetLink) throws -> UUID {
        guard engineRunning else { throw ActionError.engineNotRunning }
        if let existing = records.first(where: { $0.infoHash == link.infoHashKey }) {
            throw ActionError.duplicate(existing.name)
        }
        let name = link.displayName.flatMap(PathSanitizer.sanitizeComponent) ?? "Magnet \(link.infoHashKey.prefix(8))"
        let trackers = settings.trackers(forNewTorrent: link.trackers, isPrivate: false)
        var record = TransferRecord(
            infoHash: link.infoHashKey,
            name: name,
            source: .magnet(link.canonicalURI),
            intent: .awaitingSelection,
            savePathRelative: storage.savePathRelative(forContentName: name, existing: records),
            manualOrder: ManualOrdering.nextOrder(after: records),
            totalSize: link.exactLength,
            customTrackers: trackers == link.trackers ? nil : trackers
        )
        let toAdd = record
        record.infoHash = try mapEngineError { try addToEngine(toAdd, resumeData: nil) }
        records.append(record)
        updateHistory(for: record, outcome: .inProgress)
        persist(immediately: true)
        notify(.added, record)
        return record.id
    }

    @discardableResult
    func addTorrentFile(data: Data, preview: TorrentPreview, selected: Set<Int>, mode: StartMode) throws -> UUID {
        guard engineRunning else { throw ActionError.engineNotRunning }
        guard !selected.isEmpty else { throw ActionError.noFilesSelected }
        if let existing = records.first(where: { $0.infoHash == preview.infoHashKey }) {
            throw ActionError.duplicate(existing.name)
        }
        let id = UUID()
        try storage.saveTorrentData(data, for: id)
        let selectedSize = preview.visibleFiles.filter { selected.contains($0.index) }.reduce(Int64(0)) { $0 + $1.size }
        var record = TransferRecord(
            id: id,
            infoHash: preview.infoHashKey,
            name: preview.name,
            source: .torrentFile,
            intent: intent(for: mode),
            savePathRelative: storage.savePathRelative(forContentName: preview.name, existing: records),
            filePriorities: preview.priorities(selecting: selected),
            manualOrder: order(for: mode),
            totalSize: selectedSize,
            isPrivate: preview.isPrivate,
            customTrackers: settings.trackers(forNewTorrent: preview.trackers, isPrivate: preview.isPrivate)
        )
        let toAdd = record
        do {
            record.infoHash = try mapEngineError { try addToEngine(toAdd, resumeData: nil) }
        } catch {
            storage.deleteTorrentData(for: id)
            throw error
        }
        records.append(record)
        updateHistory(for: record, outcome: .inProgress)
        notify(.added, record)
        if record.intent == .active { notify(.started, record) }
        runQueue()
        persist(immediately: true)
        return id
    }

    /// Completes the add flow for a magnet once its metadata is known.
    func confirmSelection(recordID: UUID, preview: TorrentPreview, selected: Set<Int>, mode: StartMode) throws {
        guard let i = records.firstIndex(where: { $0.id == recordID }) else { return }
        guard !selected.isEmpty else { throw ActionError.noFilesSelected }
        let priorities = preview.priorities(selecting: selected)
        records[i].name = preview.name
        records[i].isPrivate = preview.isPrivate
        records[i].filePriorities = priorities
        records[i].totalSize = preview.visibleFiles.filter { selected.contains($0.index) }.reduce(Int64(0)) { $0 + $1.size }
        records[i].manualOrder = order(for: mode)
        if preview.isPrivate, records[i].customTrackers != nil {
            // Never add extra trackers to a private torrent.
            records[i].customTrackers = nil
            engine.replaceTrackers(preview.trackers, infoHash: records[i].infoHash)
        }

        try relocateIfNeeded(index: i, contentName: preview.name)

        let hash = records[i].infoHash
        engine.setFilePriorities(priorities, infoHash: hash)
        records[i].intent = intent(for: mode)
        switch records[i].intent {
        case .active:
            engine.resume(infoHash: hash)
            notify(.started, records[i])
        default:
            engine.pause(infoHash: hash)
        }
        runQueue()
        persist(immediately: true)
    }

    /// If the real content name collides with existing files, move the (still empty)
    /// torrent into its own folder by re-adding it from its metadata.
    private func relocateIfNeeded(index i: Int, contentName: String) throws {
        let others = records.filter { $0.id != records[i].id }
        let desired = storage.savePathRelative(forContentName: contentName, existing: others)
        guard desired != records[i].savePathRelative, desired != StorageManager.downloadsFolderName else { return }
        guard let data = engine.torrentFileData(infoHash: records[i].infoHash) else { return }
        try storage.saveTorrentData(data, for: records[i].id)
        engine.remove(infoHash: records[i].infoHash, deleteFiles: false)
        records[i].source = .torrentFile
        records[i].savePathRelative = desired
        storage.deleteResumeData(for: records[i].infoHash)
        var pausedCopy = records[i]
        pausedCopy.intent = .paused
        records[i].infoHash = try mapEngineError { try addToEngine(pausedCopy, resumeData: nil) }
    }

    /// Cancels an add that never got past file selection.
    func cancelPendingAdd(recordID: UUID) {
        guard let i = records.firstIndex(where: { $0.id == recordID }), records[i].intent == .awaitingSelection else { return }
        let record = records.remove(at: i)
        engine.remove(infoHash: record.infoHash, deleteFiles: false)
        storage.deleteResumeData(for: record.infoHash)
        storage.deleteTorrentData(for: record.id)
        history.removeAll { $0.id == record.id }
        persist(immediately: true)
    }

    /// Adds a torrent made with the Torrent Maker and seeds it from the files it was
    /// made from. The content must live inside the app's Documents folder, so the
    /// engine can keep reading it; libtorrent verifies the files before seeding.
    @discardableResult
    func seedCreatedTorrent(data: Data, preview: TorrentPreview, contentURL: URL) throws -> UUID {
        guard engineRunning else { throw ActionError.engineNotRunning }
        if let existing = records.first(where: { $0.infoHash == preview.infoHashKey }) {
            throw ActionError.duplicate(existing.name)
        }
        let parent = contentURL.deletingLastPathComponent()
        let relative = storage.displayPath(parent)
        guard contentURL.lastPathComponent == preview.name,
              let resolved = storage.absoluteURL(forRelative: relative),
              resolved.standardizedFileURL.path == parent.standardizedFileURL.path else {
            throw ActionError.invalid("Only files inside torrentdown's folder can be seeded from here.")
        }
        let id = UUID()
        try storage.saveTorrentData(data, for: id)
        var record = TransferRecord(
            id: id,
            infoHash: preview.infoHashKey,
            name: preview.name,
            source: .torrentFile,
            completedAt: Date(),
            intent: .active,
            savePathRelative: relative,
            manualOrder: ManualOrdering.nextOrder(after: records),
            totalSize: preview.totalSize,
            isPrivate: preview.isPrivate,
            lastKnownProgress: 1
        )
        let toAdd = record
        do {
            record.infoHash = try mapEngineError { try addToEngine(toAdd, resumeData: nil) }
        } catch {
            storage.deleteTorrentData(for: id)
            throw error
        }
        records.append(record)
        updateHistory(for: record, outcome: .completed)
        notify(.added, record)
        notify(.seedingStarted, record)
        persist(immediately: true)
        return id
    }

    private func intent(for mode: StartMode) -> TransferIntent {
        switch mode {
        case .now: return .active
        case .queue: return .queued
        case .paused: return .paused
        }
    }

    private func order(for mode: StartMode) -> Int {
        mode == .now ? (records.map(\.manualOrder).min() ?? 0) - 1 : ManualOrdering.nextOrder(after: records)
    }

    private func mapEngineError<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as EngineError {
            switch error {
            case .duplicate: throw ActionError.duplicate("This torrent")
            case .notRunning: throw ActionError.engineNotRunning
            default: throw ActionError.invalid(error.localizedReason)
            }
        }
    }

    // MARK: - Transfer control

    func pause(_ id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        if records[i].isComplete {
            stopSeeding(id)
            return
        }
        guard records[i].intent == .active || records[i].intent == .queued else { return }
        records[i].intent = .paused
        engine.pause(infoHash: records[i].infoHash)
        notify(.paused, records[i])
        runQueue()
        persist(immediately: true)
    }

    /// Resumes a paused transfer. Incomplete transfers go through the queue so the
    /// active-download limit is respected; use `forceStart` to bypass it.
    func resume(_ id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        if records[i].isComplete {
            guard records[i].intent != .active else { return }
            records[i].intent = .active
            records[i].lastError = nil
            engine.resume(infoHash: records[i].infoHash)
            notify(.seedingStarted, records[i])
        } else {
            guard records[i].intent == .paused else { return }
            records[i].intent = .queued
            records[i].lastError = nil
            runQueue(resumedID: id)
        }
        persist(immediately: true)
    }

    func forceStart(_ id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }), records[i].intent != .active,
              records[i].intent != .awaitingSelection else { return }
        let wasPaused = records[i].intent == .paused
        records[i].intent = .active
        engine.resume(infoHash: records[i].infoHash)
        notify(wasPaused ? .resumed : .started, records[i])
        persist(immediately: true)
    }

    /// Seeding never stops automatically; this is the only way to stop it.
    func stopSeeding(_ id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }), records[i].isComplete,
              records[i].intent != .seedingStopped else { return }
        records[i].intent = .seedingStopped
        engine.pause(infoHash: records[i].infoHash)
        notify(.seedingStopped, records[i])
        persist(immediately: true)
    }

    /// Removes the transfer record. Downloaded files are deleted only when `deleteData` is true.
    func remove(_ id: UUID, deleteData: Bool) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let record = records[i]
        let contentName = engine.files(infoHash: record.infoHash).first?.path.split(separator: "/").first.map(String.init)
            ?? record.name
        if engineRunning {
            engine.remove(infoHash: record.infoHash, deleteFiles: deleteData)
        }
        records.remove(at: i)
        storage.deleteResumeData(for: record.infoHash)
        storage.deleteTorrentData(for: record.id)
        updateHistory(for: record, outcome: deleteData ? .removedWithData : .removed)
        persist(immediately: true)
        runQueue()

        if deleteData {
            let storage = self.storage
            let savePath = record.savePathRelative
            // The engine deletes asynchronously; clean up anything left afterwards (or
            // everything, if the engine isn't running).
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                do {
                    try storage.deleteContent(savePathRelative: savePath, contentName: contentName)
                } catch {
                    self?.alert = AppAlert(title: "Couldn't delete all files", message: error.localizedDescription)
                }
            }
        }
    }

    func setLimits(_ id: UUID, download: Int, upload: Int) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        records[i].downloadLimit = max(0, download)
        records[i].uploadLimit = max(0, upload)
        engine.setRateLimits(download: records[i].downloadLimit, upload: records[i].uploadLimit, infoHash: records[i].infoHash)
        persist(immediately: true)
    }

    func setFilePriorities(_ id: UUID, priorities: [Int]) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let old = records[i].filePriorities ?? []
        records[i].filePriorities = priorities
        engine.setFilePriorities(priorities, infoHash: records[i].infoHash)
        let addedFiles = priorities.indices.contains { priorities[$0] > 0 && (old.indices.contains($0) ? old[$0] == 0 : false) }
        if addedFiles && records[i].isComplete {
            // Newly selected files must be downloaded; the transfer is no longer complete.
            records[i].completedAt = nil
            if records[i].intent == .seedingStopped {
                records[i].intent = .queued
            }
            runQueue()
        }
        persist(immediately: true)
    }

    /// Replaces trackers after validation. Returns the URLs that were rejected.
    @discardableResult
    func setTrackers(_ id: UUID, urls: [String]) -> [String] {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return urls }
        let result = TrackerValidator.sanitize(urls)
        records[i].customTrackers = result.accepted
        engine.replaceTrackers(result.accepted, infoHash: records[i].infoHash)
        persist(immediately: true)
        return result.rejected
    }

    func reannounce(_ id: UUID) {
        guard let r = record(id: id) else { return }
        engine.forceReannounce(infoHash: r.infoHash)
    }

    /// Applies a manual reorder of a displayed subset (e.g. the queue) to the global order.
    func move(visible: [TransferRecord], fromOffsets source: IndexSet, toOffset destination: Int) {
        var all = records.sorted(by: ManualOrdering.areInIncreasingOrder)
        let visibleIDs = Set(visible.map(\.id))
        let slots = all.indices.filter { visibleIDs.contains(all[$0].id) }
        let reordered = ManualOrdering.move(visible, fromOffsets: source, toOffset: destination)
        for (slot, record) in zip(slots, reordered) { all[slot] = record }
        var orders: [UUID: Int] = [:]
        for (index, record) in all.enumerated() { orders[record.id] = index }
        for k in records.indices { records[k].manualOrder = orders[records[k].id] ?? records[k].manualOrder }
        if settings.sortMode != .manual { settings.sortMode = .manual }
        runQueue()
        persist(immediately: true)
    }

    func clearHistory() {
        history.removeAll()
        persist(immediately: true)
    }

    func removeHistoryEntries(_ ids: Set<UUID>) {
        history.removeAll { ids.contains($0.id) }
        persist(immediately: true)
    }

    // MARK: - Inspection

    func files(for id: UUID) async -> [EngineFile] {
        guard let r = record(id: id) else { return [] }
        let engine = self.engine
        let hash = r.infoHash
        return await Task.detached { engine.files(infoHash: hash) }.value
    }

    func trackers(for id: UUID) async -> [TrackerStatus] {
        guard let r = record(id: id) else { return [] }
        let engine = self.engine
        let hash = r.infoHash
        return await Task.detached { engine.trackers(infoHash: hash) }.value
    }

    func metadataPreview(for id: UUID) -> TorrentPreview? {
        guard let r = record(id: id), snapshots[r.infoHash]?.hasMetadata == true else { return nil }
        return engine.preview(infoHash: r.infoHash)
    }

    func torrentFileForExport(_ id: UUID) -> Data? {
        guard let r = record(id: id) else { return nil }
        if r.source == .torrentFile, let data = storage.torrentData(for: id) { return data }
        return engine.torrentFileData(infoHash: r.infoHash)
    }

    func contentURL(for id: UUID) -> URL? {
        guard let r = record(id: id), let dir = storage.absoluteURL(forRelative: r.savePathRelative) else { return nil }
        let url = dir.appendingPathComponent(r.name)
        return FileManager.default.fileExists(atPath: url.path) ? url : dir
    }

    // MARK: - Backup restore

    func restore(from document: BackupDocument) -> (added: Int, skipped: Int) {
        settings = document.settings
        var existingIDs = Set(history.map(\.id))
        for entry in document.history where !existingIDs.contains(entry.id) {
            history.append(entry)
            existingIDs.insert(entry.id)
        }
        history.sort { $0.addedAt > $1.addedAt }

        var added = 0, skipped = 0
        for var record in document.transfers {
            guard !records.contains(where: { $0.infoHash == record.infoHash }) else { skipped += 1; continue }
            if record.source == .torrentFile {
                guard let file = document.torrentFiles.first(where: { $0.recordID == record.id }),
                      (try? TorrentFileParser.parse(file.data)) != nil,
                      (try? storage.saveTorrentData(file.data, for: record.id)) != nil else { skipped += 1; continue }
            }
            // Restored transfers start paused so nothing begins without the user's say-so.
            if record.intent == .active || record.intent == .queued {
                record.intent = record.isComplete ? .seedingStopped : .paused
            }
            if engineRunning {
                do {
                    record.infoHash = try addToEngine(record, resumeData: nil)
                } catch {
                    record.lastError = (error as? EngineError)?.localizedReason ?? error.localizedDescription
                }
            }
            records.append(record)
            added += 1
        }
        persist(immediately: true)
        return (added, skipped)
    }
}
