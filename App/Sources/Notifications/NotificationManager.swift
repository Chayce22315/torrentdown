import Foundation
import UserNotifications
import TorrentdownCore

/// Local notifications for transfer events. Delivery is always subject to the
/// user's iOS notification settings; nothing here can guarantee a notification
/// is shown (for example while the app is suspended, no events are generated).
@MainActor
final class NotificationManager: NSObject, ObservableObject {
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private let center = UNUserNotificationCenter.current()
    private var recentErrors: [String: Date] = [:]

    override init() {
        super.init()
    }

    func configure() {
        center.delegate = self
        Task { await refreshStatus() }
    }

    func refreshStatus() async {
        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    var canDeliver: Bool {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    /// Asks for permission. Call only in response to the user enabling notifications.
    @discardableResult
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refreshStatus()
            return granted
        } catch {
            await refreshStatus()
            return false
        }
    }

    func post(_ kind: TransferNotificationKind, transferName: String, transferID: UUID, detail: String? = nil,
              preferences: NotificationPreferences) {
        guard kind.isEnabled(in: preferences), canDeliver else { return }

        if kind == .error {
            // Avoid repeating the same error for a transfer more than every 10 minutes.
            let key = transferID.uuidString + (detail ?? "")
            if let last = recentErrors[key], Date().timeIntervalSince(last) < 600 { return }
            recentErrors[key] = Date()
        }

        let content = UNMutableNotificationContent()
        content.title = Self.title(for: kind)
        content.body = detail.map { "\(transferName): \($0)" } ?? transferName
        content.threadIdentifier = transferID.uuidString
        content.userInfo = ["transferID": transferID.uuidString]
        if kind == .completed || kind == .error {
            content.sound = .default
        }
        let request = UNNotificationRequest(identifier: "\(kind.rawValue)-\(transferID.uuidString)-\(UUID().uuidString)",
                                            content: content, trigger: nil)
        center.add(request) { _ in }
    }

    static func title(for kind: TransferNotificationKind) -> String {
        switch kind {
        case .added: return "Torrent added"
        case .started: return "Download started"
        case .paused: return "Transfer paused"
        case .resumed: return "Transfer resumed"
        case .completed: return "Download complete"
        case .seedingStarted: return "Seeding started"
        case .seedingStopped: return "Seeding stopped"
        case .error: return "Transfer error"
        }
    }

    var statusDescription: String {
        switch authorizationStatus {
        case .notDetermined: return "Not requested yet"
        case .denied: return "Denied in iOS Settings"
        case .authorized: return "Allowed"
        case .provisional: return "Delivered quietly"
        case .ephemeral: return "Allowed temporarily"
        @unknown default: return "Unknown"
        }
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
