import ActivityKit
import Foundation

/// Live Activity data shared by the app (which starts and updates the activity)
/// and the widget extension (which draws it). Compiled into both targets.
struct TransfersActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            case downloading
            case fetchingMetadata
            case waitingForNetwork
            case engineStopped
            /// The app is in the background; iOS suspends it, so transfers pause.
            case suspended
            /// All downloads finished.
            case complete
        }

        var phase: Phase
        /// Name of the first active download, or nil when names are hidden (App Lock).
        var title: String?
        var activeDownloads: Int
        var queued: Int
        var seeding: Int
        var progress: Double
        var downloadRate: Int64
        var uploadRate: Int64
        /// Seconds remaining, only when it can be calculated.
        var etaSeconds: Int?
        var updatedAt: Date
    }

    /// Accent color (hex, e.g. "#0A84FF") from the app's theme when the activity started.
    var accentHex: String?
    /// The theme's gradient stops (hex), drawn as the progress bar. Optional so older
    /// activities still decode.
    var gradientHex: [String]? = nil
}

extension TransfersActivityAttributes.ContentState {
    /// Equality ignoring `updatedAt`, used to skip redundant updates.
    func isSameDisplay(as other: Self) -> Bool {
        var a = self, b = other
        a.updatedAt = .distantPast
        b.updatedAt = .distantPast
        // Round so tiny progress/speed jitter doesn't cause an update every second.
        a.progress = (a.progress * 200).rounded() / 200
        b.progress = (b.progress * 200).rounded() / 200
        a.downloadRate /= 16 * 1024
        b.downloadRate /= 16 * 1024
        a.uploadRate /= 16 * 1024
        b.uploadRate /= 16 * 1024
        a.etaSeconds = a.etaSeconds.map { $0 / 30 }
        b.etaSeconds = b.etaSeconds.map { $0 / 30 }
        return a == b
    }

    var headline: String {
        switch phase {
        case .downloading, .fetchingMetadata:
            if let title { return title }
            return activeDownloads == 1 ? "1 download" : "\(activeDownloads) downloads"
        case .waitingForNetwork: return "Waiting for network"
        case .engineStopped: return "Engine not running"
        case .suspended: return "Transfers paused"
        case .complete: return "Downloads complete"
        }
    }

    var detail: String {
        switch phase {
        case .downloading:
            var parts = ["\(activeDownloads) downloading"]
            if queued > 0 { parts.append("\(queued) queued") }
            if seeding > 0 { parts.append("\(seeding) seeding") }
            return parts.joined(separator: " · ")
        case .fetchingMetadata: return "Fetching metadata from peers"
        case .waitingForNetwork: return "The current connection isn't allowed"
        case .engineStopped: return "Open torrentdown for details"
        case .suspended: return "Open torrentdown to resume"
        case .complete: return seeding > 0 ? "Seeding \(seeding) torrent\(seeding == 1 ? "" : "s") while open" : "Ready in Files"
        }
    }

    var showsSpeeds: Bool { phase == .downloading }
}

enum ActivityFormat {
    static func rate(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file) + "/s"
    }

    static func percent(_ value: Double) -> String {
        "\(Int((min(1, max(0, value)) * 100).rounded(.down)))%"
    }

    static func eta(_ seconds: Int) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        return (f.string(from: TimeInterval(seconds)) ?? "") + " left"
    }
}
