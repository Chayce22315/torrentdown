import SwiftUI
import UIKit
import TorrentdownCore

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated {
            BackgroundCoordinator.shared.register()
            AppState.shared.bootstrap()
        }
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        MainActor.assumeIsolated {
            AppState.shared.shutdown()
        }
    }
}

@main
struct TorrentdownApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(state.security)
                .environmentObject(state.notifications)
                .environmentObject(state.backup)
                .environmentObject(state.network)
                .environmentObject(state.liveActivities)
                .onOpenURL { url in
                    state.handleIncomingURL(url)
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                state.security.didEnterBackground(enabled: state.settings.appLockEnabled)
                BackgroundCoordinator.shared.appDidEnterBackground(state: state)
            case .active:
                state.security.willEnterForeground(enabled: state.settings.appLockEnabled,
                                                   gracePeriod: state.settings.lockGracePeriod)
                BackgroundCoordinator.shared.cancelProcessing()
                state.liveActivities.appWillEnterForeground()
                Task {
                    await state.notifications.refreshStatus()
                    await state.tick()
                }
            default:
                break
            }
        }
    }
}
