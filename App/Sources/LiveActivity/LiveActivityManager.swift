import ActivityKit
import Foundation
import TorrentdownCore

/// Shows download progress as a Live Activity on the Lock Screen and in the
/// Dynamic Island.
///
/// torrentdown has no push server, so the activity can only be updated while the
/// app is running. When the app goes to the background the activity is switched
/// to a "paused" state (iOS suspends the app, which pauses transfers), and a
/// short stale date makes iOS mark it out of date if no further update arrives.
@MainActor
final class LiveActivityManager: ObservableObject {
    typealias State = TransfersActivityAttributes.ContentState

    @Published private(set) var systemEnabled: Bool
    @Published private(set) var lastError: String?

    private let isAllowed: Bool
    private var activity: Activity<TransfersActivityAttributes>?
    private var lastState: State?
    private var lastPush = Date.distantPast
    private var isForeground = true
    private var pendingTask: Task<Void, Never>?

    /// Minimum time between routine updates while downloading.
    private let minimumInterval: TimeInterval = 4
    /// How long content stays fresh without another update.
    private let staleAfter: TimeInterval = 90

    /// - Parameter isAllowed: false disables Live Activities entirely (used by tests).
    init(isAllowed: Bool = true) {
        self.isAllowed = isAllowed
        self.systemEnabled = isAllowed && ActivityAuthorizationInfo().areActivitiesEnabled
        guard isAllowed else { return }
        // Adopt an activity left over from a previous launch; end any extras.
        let existing = Activity<TransfersActivityAttributes>.activities
        activity = existing.first
        for extra in existing.dropFirst() {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    var isActive: Bool { activity != nil }

    func refreshAuthorization() {
        systemEnabled = isAllowed && ActivityAuthorizationInfo().areActivitiesEnabled
    }

    /// Called after every engine poll with the current summary.
    func update(summary: TransferActivitySummary, enabled: Bool, hideNames: Bool, accentHex: String?,
                gradientHex: [String]? = nil) {
        guard isAllowed else { return }
        guard enabled, systemEnabled else {
            endActivity(final: nil, immediately: true)
            return
        }
        guard isForeground else { return }

        guard summary.shouldShowActivity else {
            if activity != nil, let last = lastState, last.activeDownloads > 0, summary.phase == .idle {
                var done = last
                done.phase = .complete
                done.activeDownloads = 0
                done.queued = summary.queued
                done.seeding = summary.seeding
                done.progress = 1
                done.downloadRate = 0
                done.uploadRate = 0
                done.etaSeconds = nil
                done.title = hideNames ? nil : last.title
                done.updatedAt = Date()
                endActivity(final: done, immediately: false)
            } else {
                endActivity(final: nil, immediately: true)
            }
            return
        }

        let state = Self.state(from: summary, hideNames: hideNames)
        if activity == nil {
            start(state, accentHex: accentHex, gradientHex: gradientHex)
            return
        }
        let phaseChanged = state.phase != lastState?.phase
        let changed = !(lastState.map { state.isSameDisplay(as: $0) } ?? false)
        let due = Date().timeIntervalSince(lastPush) >= minimumInterval
        if phaseChanged || (changed && due) || Date().timeIntervalSince(lastPush) >= staleAfter / 2 {
            push(state)
        }
    }

    /// iOS is about to suspend the app: show that transfers are paused.
    func appDidEnterBackground() {
        isForeground = false
        guard isAllowed, activity != nil, var state = lastState, state.phase != .complete else { return }
        state.phase = .suspended
        state.downloadRate = 0
        state.uploadRate = 0
        state.etaSeconds = nil
        state.updatedAt = Date()
        // No stale date: this state stays accurate until the app returns.
        push(state, expires: false)
    }

    func appWillEnterForeground() {
        isForeground = true
        refreshAuthorization()
    }

    func endAll() {
        endActivity(final: nil, immediately: true)
    }

    // MARK: - Private

    static func state(from s: TransferActivitySummary, hideNames: Bool) -> State {
        let phase: State.Phase
        switch s.phase {
        case .downloading, .idle: phase = .downloading
        case .fetchingMetadata: phase = .fetchingMetadata
        case .waitingForNetwork: phase = .waitingForNetwork
        case .engineStopped: phase = .engineStopped
        }
        return State(phase: phase,
                     title: hideNames ? nil : s.primaryName,
                     activeDownloads: s.activeDownloads,
                     queued: s.queued,
                     seeding: s.seeding,
                     progress: s.progress,
                     downloadRate: s.downloadRate,
                     uploadRate: s.uploadRate,
                     etaSeconds: s.eta.map { Int($0) },
                     updatedAt: Date())
    }

    private func start(_ state: State, accentHex: String?, gradientHex: [String]?) {
        do {
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(staleAfter))
            activity = try Activity.request(attributes: TransfersActivityAttributes(accentHex: accentHex, gradientHex: gradientHex),
                                            content: content, pushType: nil)
            lastState = state
            lastPush = Date()
            lastError = nil
        } catch {
            // Fails if the user turned Live Activities off for the app or the system limit is reached.
            lastError = error.localizedDescription
            refreshAuthorization()
        }
    }

    private func push(_ state: State, expires: Bool = true) {
        guard let activity else { return }
        lastState = state
        lastPush = Date()
        let content = ActivityContent(state: state, staleDate: expires ? Date().addingTimeInterval(staleAfter) : nil)
        pendingTask?.cancel()
        pendingTask = Task { await activity.update(content) }
    }

    private func endActivity(final: State?, immediately: Bool) {
        guard let activity else { return }
        self.activity = nil
        lastState = nil
        let content = final.map { ActivityContent(state: $0, staleDate: nil) }
        let policy: ActivityUIDismissalPolicy = immediately ? .immediate : .after(Date().addingTimeInterval(15 * 60))
        Task { await activity.end(content, dismissalPolicy: policy) }
    }
}
