import AppKit
import XCTest
@testable import CodeFM

final class PanelLifecycleTests: XCTestCase {
    func test_activationTimeoutOpensWithPlayFocusAndLateActivationDoesNothing() throws {
        let app = TestPanelApplication()
        let (panel, host, button) = try makePanel(application: app)
        defer { panel.close(); host.orderOut(nil) }
        panel.show(below: button, origin: .accessibility)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(app.activationCount, 1)
        XCTAssertEqual(app.scheduled.map(\.0), [0.25])
        app.scheduled[0].1.perform()
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual((panel.firstResponder as? NSControl)?.accessibleControl.accessibilityLabel(), "Play")
        panel.close()
        XCTAssertEqual(app.hideCount, 0, "A timed-out activation did not activate the app")
        app.isActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertFalse(panel.isVisible, "A late unrelated activation must not reopen the expired request")
    }

    func test_activationNotificationOpensOnceAndCancelsFallback() throws {
        let app = TestPanelApplication()
        let (panel, host, button) = try makePanel(application: app)
        defer { panel.close(); host.orderOut(nil) }
        panel.show(below: button, origin: .accessibility)
        app.isActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertTrue(panel.isVisible)
        let slider = try XCTUnwrap(descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSSlider }.first)
        XCTAssertTrue(panel.makeFirstResponder(slider))
        panel.alphaValue = 0.65
        app.scheduled[0].1.perform()
        XCTAssertTrue(panel.firstResponder === slider)
        XCTAssertEqual(panel.alphaValue, 0.65)
        panel.close()
        XCTAssertEqual(app.hideCount, 1)
        panel.orderOut(nil)
        XCTAssertEqual(app.hideCount, 1, "Closing cannot hide twice through orderOut")
    }

    func test_closeCancelsPendingOpening() throws {
        let app = TestPanelApplication()
        let (panel, host, button) = try makePanel(application: app)
        defer { panel.close(); host.orderOut(nil) }
        panel.show(below: button, origin: .accessibility)
        panel.close()
        app.scheduled[0].1.perform()
        app.isActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(app.hideCount, 0)
    }

    func test_repeatedPendingOpeningKeepsTheOriginalDeadline() throws {
        let app = TestPanelApplication()
        let (panel, host, button) = try makePanel(application: app)
        defer { panel.close(); host.orderOut(nil) }
        panel.show(below: button, origin: .accessibility)
        panel.show(below: button, origin: .accessibility)
        XCTAssertEqual(app.activationCount, 1)
        XCTAssertEqual(app.scheduled.count, 1)
        app.scheduled[0].1.perform()
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual((panel.firstResponder as? NSControl)?.accessibleControl.accessibilityLabel(), "Play")
    }

    func test_visibleAuxiliaryWindowPreventsHidingTheApp() throws {
        let app = TestPanelApplication()
        app.activatesSynchronously = true
        let (panel, host, button) = try makePanel(application: app)
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        defer { panel.close(); host.orderOut(nil); other.orderOut(nil) }
        panel.show(below: button, origin: .accessibility)
        other.orderFront(nil)
        panel.close()
        XCTAssertTrue(other.isVisible)
        XCTAssertEqual(app.hideCount, 0)
    }

    func test_panelWindowActionsCloseWithoutHidingAndInvokeTheirDestination() throws {
        for label in ["Configure Hotkey", "About Code FM", "What's New"] {
            let app = TestPanelApplication()
            app.activatesSynchronously = true
            let (panel, host, button) = try makePanel(application: app)
            defer { panel.close(); host.orderOut(nil) }
            var calls: [String] = []
            panel.onConfigureHotkey = { _ in calls.append("Configure Hotkey") }
            panel.onShowAbout = { calls.append("About Code FM") }
            panel.onShowWhatsNew = { calls.append("What's New") }
            panel.show(below: button, origin: .accessibility)
            let action = try XCTUnwrap(descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSButton }
                .first { $0.accessibleControl.accessibilityLabel() == label })
            action.performClick(nil)
            XCTAssertEqual(calls, [label])
            XCTAssertFalse(panel.isVisible)
            XCTAssertEqual(app.hideCount, 0)
        }
    }

    func test_windowTransitionDoesNotHideAfterPanelActivation() throws {
        let app = TestPanelApplication()
        app.activatesSynchronously = true
        let (panel, host, button) = try makePanel(application: app)
        defer { panel.close(); host.orderOut(nil) }
        panel.show(below: button, origin: .accessibility)
        XCTAssertTrue(panel.isVisible)
        panel.closeForWindowTransition()
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(app.hideCount, 0)
    }

    func test_hideDecisionRequiresPanelActivationAndNoWindowDestination() {
        for activated in [false, true] {
            for visibleWindow in [false, true] {
                for openingWindow in [false, true] {
                    XCTAssertEqual(PanelDismissalPolicy.shouldHideApplication(
                        activatedForPanel: activated, hasVisibleWindows: visibleWindow,
                        openingAnotherWindow: openingWindow), activated && !visibleWindow && !openingWindow)
                }
            }
        }
    }

    private func makePanel(application: TestPanelApplication) throws -> (LiquidGlassMenuPanel, NSWindow, NSStatusBarButton) {
        _ = NSApplication.shared
        let source = LifecycleStreamSource()
        let station = try StreamCatalog.loadBundled().streams[0]
        let player = StreamPlayer(initialStream: station, sourceFactory: { _ in source })
        let panel = LiquidGlassMenuPanel(streamPlayer: player, application: application.environment, activationTimeout: 0.25)
        let host = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 100, height: 40),
                            styleMask: .borderless, backing: .buffered, defer: false)
        let button = NSStatusBarButton(frame: NSRect(x: 10, y: 5, width: 24, height: 24))
        host.contentView?.addSubview(button)
        return (panel, host, button)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}

private final class TestPanelApplication {
    var isActive = false
    var activatesSynchronously = false
    var activationCount = 0
    var hideCount = 0
    var scheduled: [(TimeInterval, DispatchWorkItem)] = []
    var environment: PanelApplication {
        PanelApplication(isActive: { self.isActive }, activate: {
            self.activationCount += 1
            if self.activatesSynchronously { self.isActive = true }
        }, hide: { self.hideCount += 1 }, schedule: { self.scheduled.append(($0, $1)) })
    }
}

private final class LifecycleStreamSource: StreamSource {
    var state: PlayerState = .stopped
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    func play() {}
    func stop() {}
    func dispose() {}
}
