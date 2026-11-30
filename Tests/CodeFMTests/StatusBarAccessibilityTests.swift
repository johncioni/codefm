import AppKit
import XCTest
@testable import CodeFM

final class StatusBarAccessibilityTests: XCTestCase {
    func test_statusActionsOpenWithPlayFocusAndRepeatedOpeningPreservesFocusAndPresentation() throws {
        let (controller, button, host, source) = try makeController()
        defer { controller.liquidGlassPanel?.close(); host.orderOut(nil) }
        let element = try XCTUnwrap(NSAccessibility.unignoredDescendant(of: button) as? NSAccessibilityProtocol)
        XCTAssertEqual(element.accessibilityLabel(), "Code FM")
        XCTAssertEqual(element.accessibilityValue() as? String, "Stopped")
        let actions = try XCTUnwrap(element.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Show Code FM controls"])
        let handler = try XCTUnwrap(actions.first?.handler)
        let openers: [() -> Void] = [
            { controller.showControls() },
            { XCTAssertTrue(handler()) },
            { button.performClick(nil) },
            { _ = element.accessibilityPerformPress() }
        ]
        for open in openers {
            open()
            let panel = try XCTUnwrap(controller.liquidGlassPanel)
            XCTAssertTrue(panel.isVisible)
            XCTAssertEqual((panel.firstResponder as? NSControl)?.accessibleControl.accessibilityLabel(), "Play")
            let slider = try XCTUnwrap(descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSSlider }.first)
            XCTAssertTrue(panel.makeFirstResponder(slider))
            slider.doubleValue = 0.37
            panel.alphaValue = 0.65
            open()
            XCTAssertTrue(controller.liquidGlassPanel === panel)
            XCTAssertTrue(panel.isVisible)
            XCTAssertTrue(panel.firstResponder === slider, "Repeated opening must not move focus")
            XCTAssertEqual(panel.alphaValue, 0.65, "Repeated opening must not start a fade")
            XCTAssertEqual(slider.doubleValue, 0.37, accuracy: 0.001, "Repeated opening must not re-sync controls")
            XCTAssertEqual(source.playCount, 0)
            panel.close()
        }
    }

    func test_monitorBodyConsumesRealButtonEventsOnceAndPassesOutsideEventsThrough() throws {
        let (controller, button, host, source) = try makeController()
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 50),
                             styleMask: .titled, backing: .buffered, defer: false)
        defer { controller.liquidGlassPanel?.close(); host.orderOut(nil); other.orderOut(nil) }
        try XCTSkipIf(host.windowNumber <= 0 || other.windowNumber <= 0,
                      "WindowServer registration unavailable; run outside worker sandbox")
        let inside = button.convert(NSPoint(x: 12, y: 12), to: nil)
        let down = try event(.leftMouseDown, window: host, point: inside)
        let up = try event(.leftMouseUp, window: host, point: inside)
        XCTAssertTrue(down.window === host)
        XCTAssertNil(controller.handleStatusMouseEvent(down, button: button))
        XCTAssertEqual(button.cell?.isHighlighted, true)
        XCTAssertEqual(source.playCount, 0)
        XCTAssertNil(controller.handleStatusMouseEvent(up, button: button))
        XCTAssertEqual(button.cell?.isHighlighted, false)
        XCTAssertEqual(source.playCount, 1)
        XCTAssertNil(controller.liquidGlassPanel, "A plain click must not also take the native secondary path")
        XCTAssertTrue(controller.handleStatusMouseEvent(up, button: button) === up)
        XCTAssertEqual(source.playCount, 1)

        let outside = try event(.leftMouseDown, window: host, point: NSPoint(x: 1, y: 1))
        XCTAssertTrue(controller.handleStatusMouseEvent(outside, button: button) === outside)
        let otherEvent = try event(.leftMouseDown, window: other, point: inside)
        XCTAssertTrue(controller.handleStatusMouseEvent(otherEvent, button: button) === otherEvent)

        XCTAssertNil(controller.handleStatusMouseEvent(down, button: button))
        XCTAssertTrue(controller.handleStatusMouseEvent(outside, button: button) === outside)
        XCTAssertEqual(button.cell?.isHighlighted, false)
        let outsideUp = try event(.leftMouseUp, window: host, point: NSPoint(x: 1, y: 1))
        XCTAssertTrue(controller.handleStatusMouseEvent(outsideUp, button: button) === outsideUp)
        XCTAssertEqual(source.playCount, 1)

        XCTAssertNil(controller.handleStatusMouseEvent(
            try event(.rightMouseDown, window: host, point: inside), button: button))
        XCTAssertNil(controller.handleStatusMouseEvent(
            try event(.rightMouseUp, window: host, point: inside), button: button))
        XCTAssertTrue(try XCTUnwrap(controller.liquidGlassPanel).isVisible, "Exactly one toggle must open the panel")
        XCTAssertEqual(source.playCount, 1)
    }

    private func makeController() throws -> (StatusBarController, NSStatusBarButton, NSWindow, StatusAccessibilitySource) {
        _ = NSApplication.shared
        let catalog = try StreamCatalog.loadBundled()
        let source = StatusAccessibilitySource()
        let player = StreamPlayer(initialStream: catalog.streams[0], sourceFactory: { _ in source })
        // Replace only system status-item registration and application activation.
        let item = AccessibilityStatusItem()
        let button = try XCTUnwrap(item.button)
        let host = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 100, height: 50),
                            styleMask: .borderless, backing: .buffered, defer: false)
        button.frame = NSRect(x: 30, y: 10, width: 24, height: 24)
        host.contentView?.addSubview(button)
        let application = PanelApplication(isActive: { true }, activate: { XCTFail("Already active") },
            hide: { XCTFail("The panel did not activate the app") },
            schedule: { _, _ in XCTFail("Already active") })
        let controller = StatusBarController(streamPlayer: player, catalog: catalog,
            isLaunchStreamProvisional: false, statusItem: item, panelApplication: application)
        return (controller, button, host, source)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func event(_ type: NSEvent.EventType, window: NSWindow, point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
}

private final class AccessibilityStatusItem: NSStatusItem {
    private let nativeButton = NSStatusBarButton(frame: .zero)
    override var button: NSStatusBarButton? { nativeButton }
}

private final class StatusAccessibilitySource: StreamSource {
    var state: PlayerState = .stopped
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    var playCount = 0
    func play() { playCount += 1 }
    func stop() {}
    func dispose() {}
}
