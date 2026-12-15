import Foundation
import Network
import TorrentdownCore

/// Publishes the current network path so transfers respect the Wi-Fi/cellular settings.
@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var path = NetworkPathInfo(isSatisfied: false)
    @Published private(set) var hasReceivedPath = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.torrentdown.network-monitor")
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] nwPath in
            let info = NetworkPathInfo(
                isSatisfied: nwPath.status == .satisfied,
                usesWiFi: nwPath.usesInterfaceType(.wifi),
                usesCellular: nwPath.usesInterfaceType(.cellular),
                usesWired: nwPath.usesInterfaceType(.wiredEthernet)
            )
            Task { @MainActor [weak self] in
                self?.path = info
                self?.hasReceivedPath = true
            }
        }
        monitor.start(queue: queue)
    }

    var interfaceDescription: String {
        guard path.isSatisfied else { return "Offline" }
        if path.usesWiFi { return "Wi-Fi" }
        if path.usesWired { return "Wired" }
        if path.usesCellular { return "Cellular" }
        return "Other"
    }
}
