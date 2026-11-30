import AppKit
import Network

/// Shared recovery signals for station health and playback. Notifications are
/// posted on the main queue; the initial satisfied path is not a recovery.
final class ConnectivityMonitor {
    private let pathMonitor = NWPathMonitor()
    private var pathRecovery = NetworkPathRecovery()
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private let workspaceNotificationCenter: NotificationCenter

    init(notificationCenter: NotificationCenter = .default,
         workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.workspaceNotificationCenter = workspaceNotificationCenter
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if self.pathRecovery.update(isSatisfied: path.status == .satisfied) {
                notificationCenter.post(name: .codeFMNetworkCameBack, object: nil)
            }
        }
        pathMonitor.start(queue: .main)
        wakeObserver = workspaceNotificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            notificationCenter.post(name: .codeFMDidWake, object: nil)
        }
        sleepObserver = workspaceNotificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { _ in
            notificationCenter.post(name: .codeFMWillSleep, object: nil)
        }
    }

    deinit {
        pathMonitor.cancel()
        if let wakeObserver { workspaceNotificationCenter.removeObserver(wakeObserver) }
        if let sleepObserver { workspaceNotificationCenter.removeObserver(sleepObserver) }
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
    static let codeFMWillSleep = Notification.Name("CodeFMWillSleep")
}
