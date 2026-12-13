import Foundation
import Network
import Observation

@Observable
final class SATNetworkMonitor {
    static let shared = SATNetworkMonitor()

    private(set) var isOffline = false
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.smartaiteam.network-monitor")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isOffline = path.status != .satisfied
            }
        }
        monitor.start(queue: queue)
    }
}
