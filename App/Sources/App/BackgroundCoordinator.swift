import BackgroundTasks
import Foundation
import UIKit
import TorrentdownCore

/// iOS does not allow apps to keep BitTorrent transfers running in the background.
/// What we can legitimately do:
///  1. When the app moves to the background, ask for a short grace period
///     (`beginBackgroundTask`, typically under 30 seconds) to save resume data.
///  2. Schedule a `BGProcessingTask`. iOS decides if and when it runs (often only
///     while charging and idle), and it can be cut short at any moment.
/// Transfers otherwise pause when the app is suspended and resume when it returns.
@MainActor
final class BackgroundCoordinator {
    static let shared = BackgroundCoordinator()
    static let processingIdentifier = "app.torrentdown.ios.transfers"

    private final class TaskBox: @unchecked Sendable {
        var id: UIBackgroundTaskIdentifier = .invalid
    }

    private final class Flag: @unchecked Sendable {
        var isSet = false
    }

    private var registered = false

    /// Must be called before the app finishes launching.
    func register() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.processingIdentifier, using: nil) { task in
            guard let task = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                BackgroundCoordinator.shared.run(task)
            }
        }
    }

    /// Saves state during the brief time iOS grants after backgrounding.
    func appDidEnterBackground(state: AppState) {
        state.persist(immediately: true)
        state.liveActivities.appDidEnterBackground()
        guard state.engineRunning else { return }

        let box = TaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "Save transfer state") {
            let id = box.id
            box.id = .invalid
            if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
        }
        state.engine.requestResumeData()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await state.tick()
            state.persist(immediately: true)
            if state.hasActiveTransfers { self.scheduleProcessing() }
            let id = box.id
            box.id = .invalid
            if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
        }
    }

    func scheduleProcessing() {
        let request = BGProcessingTaskRequest(identifier: Self.processingIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Unavailable in the simulator and when Background App Refresh is off. Not fatal.
        }
    }

    func cancelProcessing() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingIdentifier)
    }

    private func run(_ task: BGProcessingTask) {
        let state = AppState.shared
        state.bootstrap()
        let done = Flag()

        let work = Task { @MainActor in
            // Let the engine work while iOS allows it, finishing early when nothing is left.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                let downloading = state.records.contains { $0.intent == .active && !$0.isComplete }
                if !downloading { break }
            }
            state.engine.requestResumeData()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await state.tick()
            state.persist(immediately: true)
            if !done.isSet {
                done.isSet = true
                if state.hasActiveTransfers { self.scheduleProcessing() }
                task.setTaskCompleted(success: true)
            }
        }

        task.expirationHandler = {
            Task { @MainActor in
                work.cancel()
                state.engine.requestResumeData()
                state.persist(immediately: true)
                if !done.isSet {
                    done.isSet = true
                    self.scheduleProcessing()
                    task.setTaskCompleted(success: false)
                }
            }
        }
    }
}
