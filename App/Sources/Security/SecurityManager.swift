import Foundation
import LocalAuthentication

/// App lock using Face ID / Touch ID with the device passcode as fallback.
@MainActor
final class SecurityManager: ObservableObject {
    enum Capability: Equatable {
        case biometry(String)
        case passcodeOnly
        case unavailable(String)

        var canLock: Bool {
            if case .unavailable = self { return false }
            return true
        }

        var label: String {
            switch self {
            case .biometry(let name): return "\(name) or Passcode"
            case .passcodeOnly: return "Device Passcode"
            case .unavailable: return "Unavailable"
            }
        }
    }

    @Published private(set) var isLocked = false
    @Published private(set) var isAuthenticating = false
    @Published var lastError: String?

    private var backgroundedAt: Date?

    func capability() -> Capability {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .unavailable(Self.message(for: error))
        }
        var bioError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &bioError) {
            switch context.biometryType {
            case .faceID: return .biometry("Face ID")
            case .touchID: return .biometry("Touch ID")
            case .opticID: return .biometry("Optic ID")
            default: return .passcodeOnly
            }
        }
        return .passcodeOnly
    }

    /// Called at launch.
    func lockAtLaunch(enabled: Bool) {
        isLocked = enabled && capability().canLock
    }

    func didEnterBackground(enabled: Bool) {
        guard enabled else { return }
        backgroundedAt = Date()
    }

    func willEnterForeground(enabled: Bool, gracePeriod: Int) {
        guard enabled, capability().canLock else {
            isLocked = false
            return
        }
        if let since = backgroundedAt, Date().timeIntervalSince(since) >= TimeInterval(gracePeriod) {
            isLocked = true
        }
        backgroundedAt = nil
    }

    func disableLock() {
        isLocked = false
        backgroundedAt = nil
    }

    /// Prompts for authentication and unlocks on success.
    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        if await authenticate(reason: "Unlock torrentdown") {
            isLocked = false
        }
    }

    /// Verifies the user before turning the lock on, so they can't lock themselves out.
    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lastError = Self.message(for: error)
            return false
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            lastError = nil
            return ok
        } catch {
            lastError = Self.message(for: error as NSError)
            return false
        }
    }

    static func message(for error: NSError?) -> String {
        guard let error, error.domain == LAError.errorDomain, let code = LAError.Code(rawValue: error.code) else {
            return error?.localizedDescription ?? "Authentication is not available on this device."
        }
        switch code {
        case .passcodeNotSet:
            return "Set a device passcode in Settings to use the app lock."
        case .biometryNotAvailable:
            return "Biometric authentication is not available. Your device passcode will be used instead."
        case .biometryNotEnrolled:
            return "No Face ID or Touch ID is enrolled. Your device passcode will be used instead."
        case .biometryLockout:
            return "Biometrics are locked after too many attempts. Enter your device passcode."
        case .userCancel, .appCancel, .systemCancel:
            return "Authentication was cancelled."
        case .authenticationFailed:
            return "Authentication failed. Try again."
        case .userFallback:
            return "Use your device passcode to continue."
        default:
            return error.localizedDescription
        }
    }
}
