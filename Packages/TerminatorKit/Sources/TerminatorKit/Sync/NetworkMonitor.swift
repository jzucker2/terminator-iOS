import Foundation
import Network
import Observation

/// Whether the phone has a network path, for the offline banner, and a hook to sync when it
/// comes back. (Having a path doesn't mean the server answers; failed requests also count as
/// offline in ``SyncReport``.)
@MainActor
@Observable
public final class NetworkMonitor {
    public private(set) var isConnected = true

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "terminator.network-monitor", qos: .utility)
    private var onReconnect: (@MainActor () -> Void)?

    public init() {}

    /// Starts watching. `onReconnect` runs on the main actor each time the network comes back.
    public func start(onReconnect: @escaping @MainActor () -> Void) {
        self.onReconnect = onReconnect
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor in
                self?.update(connected: connected)
            }
        }
        monitor.start(queue: queue)
    }

    public func stop() {
        monitor.cancel()
    }

    private func update(connected: Bool) {
        let cameBack = connected && !isConnected
        isConnected = connected
        if cameBack {
            onReconnect?()
        }
    }
}
