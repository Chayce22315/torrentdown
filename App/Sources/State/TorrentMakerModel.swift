import Foundation
import TorrentdownCore

/// State for the Torrent Maker: the chosen content, the options form, and the
/// hashing run, which happens off the main thread and can be cancelled.
@MainActor
final class TorrentMakerModel: ObservableObject {
    enum Phase: Equatable {
        case choosing
        case preparing(String)
        case ready
        case hashing(TorrentCreator.HashingProgress)
        case finished
        case failed(String)
    }

    struct CreatedTorrent {
        let output: TorrentCreator.Output
        let contentURL: URL
        let savedURL: URL?
        var seededID: UUID?

        var name: String { output.preview.name }
    }

    @Published private(set) var phase: Phase = .choosing
    @Published private(set) var content: TorrentCreator.Content?
    @Published private(set) var result: CreatedTorrent?
    @Published private(set) var hashingStartedAt: Date?
    @Published var optionsError: String?
    @Published var seedError: String?

    @Published var trackersText = ""
    @Published var webSeedsText = ""
    @Published var comment = ""
    @Published var sourceTag = ""
    @Published var isPrivate = false
    /// 0 means automatic.
    @Published var pieceLength = 0
    @Published var includeCreationDate = true

    private var work: Task<Void, Never>?
    private var hashTask: Task<Result<TorrentCreator.Output, Error>, Never>?

    var isBusy: Bool {
        switch phase {
        case .preparing, .hashing: return true
        default: return false
        }
    }

    var automaticPieceLength: Int {
        TorrentCreator.automaticPieceLength(for: content?.totalSize ?? 0)
    }

    var estimatedPieceCount: Int {
        guard let total = content?.totalSize, total > 0 else { return 0 }
        let length = Int64(pieceLength == 0 ? automaticPieceLength : pieceLength)
        return Int((total + length - 1) / length)
    }

    // MARK: - Choosing content

    /// Uses a file or folder that is already inside the app's Documents folder.
    func choose(_ url: URL) {
        cancelWork()
        result = nil
        optionsError = nil
        phase = .preparing("Reading \"\(url.lastPathComponent)\"…")
        work = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Result(catching: { try TorrentCreator.scan(url) })
            }.value
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let scanned):
                self.content = scanned
                self.phase = .ready
            case .failure(let error):
                self.content = nil
                self.phase = .failed(Self.message(for: error))
            }
        }
    }

    /// Copies a file or folder picked in the Files app into Documents/Imported, then uses the copy,
    /// so the content stays available for seeding.
    func importAndChoose(_ url: URL, storage: StorageManager) {
        cancelWork()
        result = nil
        phase = .preparing("Copying \"\(url.lastPathComponent)\" into torrentdown…")
        work = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Result(catching: { try storage.importFile(from: url) })
            }.value
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let local): self.choose(local)
            case .failure(let error): self.phase = .failed("Couldn't copy the selection: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Creating

    func create(createdBy: String, storage: StorageManager) {
        guard let content, !isBusy else { return }
        let options = TorrentCreator.Options(
            trackers: Self.lines(trackersText),
            webSeeds: Self.lines(webSeedsText),
            comment: comment,
            source: sourceTag,
            isPrivate: isPrivate,
            pieceLength: pieceLength == 0 ? nil : pieceLength,
            createdBy: createdBy,
            creationDate: includeCreationDate ? Date() : nil
        )
        // Check the cheap things first so mistakes show up before any hashing.
        do {
            _ = try TorrentCreator.validatedTrackers(options.trackers)
            _ = try TorrentCreator.validatedWebSeeds(options.webSeeds)
        } catch {
            optionsError = Self.message(for: error)
            return
        }
        optionsError = nil
        seedError = nil
        hashingStartedAt = Date()
        phase = .hashing(TorrentCreator.HashingProgress(bytesHashed: 0, totalBytes: content.totalSize,
                                                        piecesHashed: 0, pieceCount: estimatedPieceCount))

        let throttle = ProgressThrottle()
        let hashTask = Task.detached(priority: .userInitiated) { [weak self] () -> Result<TorrentCreator.Output, Error> in
            Result(catching: {
                try TorrentCreator.create(content, options: options) { progress in
                    if throttle.shouldPublish(progress) {
                        Task { @MainActor [weak self] in self?.publish(progress) }
                    }
                    return !Task.isCancelled
                }
            })
        }
        self.hashTask = hashTask
        work = Task { [weak self] in
            let outcome = await hashTask.value
            guard let self else { return }
            self.hashTask = nil
            switch outcome {
            case .success(let output):
                let saved = try? storage.saveCreatedTorrent(output.data, name: output.preview.name)
                self.result = CreatedTorrent(output: output, contentURL: content.root, savedURL: saved)
                self.phase = .finished
            case .failure(let error):
                if (error as? TorrentCreator.CreationError) == .cancelled {
                    self.phase = .ready
                } else {
                    self.phase = .failed(Self.message(for: error))
                }
            }
        }
    }

    func cancelHashing() {
        hashTask?.cancel()
    }

    private func publish(_ progress: TorrentCreator.HashingProgress) {
        guard case .hashing(let current) = phase, progress.bytesHashed >= current.bytesHashed else { return }
        phase = .hashing(progress)
    }

    // MARK: - After creating

    func seed(in state: AppState) {
        guard var created = result, created.seededID == nil else { return }
        do {
            created.seededID = try state.seedCreatedTorrent(data: created.output.data, preview: created.output.preview,
                                                           contentURL: created.contentURL)
            result = created
            seedError = nil
        } catch {
            seedError = error.localizedDescription
        }
    }

    /// Back to the options for the same content (after an error or to change something).
    func editAgain() {
        phase = content == nil ? .choosing : .ready
    }

    /// Starts over with new content; the tracker and web seed lists are kept for the next torrent.
    func reset() {
        cancelWork()
        content = nil
        result = nil
        optionsError = nil
        seedError = nil
        phase = .choosing
    }

    private func cancelWork() {
        hashTask?.cancel()
        hashTask = nil
        work?.cancel()
        work = nil
    }

    // MARK: - Helpers

    static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func message(for error: Error) -> String {
        if let creation = error as? TorrentCreator.CreationError { return creation.localizedReason }
        return error.localizedDescription
    }
}

/// Limits progress updates to the main thread to about 12 per second.
private final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast

    func shouldPublish(_ progress: TorrentCreator.HashingProgress) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        guard progress.bytesHashed >= progress.totalBytes || now.timeIntervalSince(last) >= 0.08 else { return false }
        last = now
        return true
    }
}
