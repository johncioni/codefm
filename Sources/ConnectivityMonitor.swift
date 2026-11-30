import AppKit
import Network

/// Shared recovery signals for station health and playback. Notifications are
/// posted on the main queue; the initial satisfied path is not a recovery.
final class ConnectivityMonitor {
    private let pathMonitor = NWPathMonitor()
    private var pathRecovery = NetworkPathRecovery()
    private var wakeObserver: NSObjectProtocol?

    init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if self.pathRecovery.update(isSatisfied: path.status == .satisfied) {
                NotificationCenter.default.post(name: .codeFMNetworkCameBack, object: nil)
            }
        }
        pathMonitor.start(queue: .main)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            NotificationCenter.default.post(name: .codeFMDidWake, object: nil)
        }
    }

    deinit {
        pathMonitor.cancel()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }
}

struct NetworkPathRecovery {
    private var wasSatisfied: Bool?

    mutating func update(isSatisfied: Bool) -> Bool {
        defer { wasSatisfied = isSatisfied }
        return wasSatisfied == false && isSatisfied
    }
}

extension Notification.Name {
    static let codeFMNetworkCameBack = Notification.Name("CodeFMNetworkCameBack")
    static let codeFMDidWake = Notification.Name("CodeFMDidWake")
}
