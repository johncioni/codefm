import AppKit
import XCTest
@testable import CodeFM

final class ConnectivityMonitorTests: XCTestCase {
    @MainActor
    func test_workspaceSleepAndWakeAreForwardedUntilMonitorIsReleased() async {
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        var signals: [Notification.Name] = []
        let observer = center.addObserver(forName: nil, object: nil, queue: nil) { notification in
            if notification.name == .codeFMWillSleep || notification.name == .codeFMDidWake {
                signals.append(notification.name)
            }
        }
        defer { center.removeObserver(observer) }
        do {
            let monitor = ConnectivityMonitor(notificationCenter: center, workspaceNotificationCenter: workspaceCenter)
            withExtendedLifetime(monitor) {
                workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
                workspaceCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
                XCTAssertEqual(signals, [.codeFMWillSleep, .codeFMDidWake])
            }
        }
        signals = []
        workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspaceCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(signals, [])
    }
}
