import AppKit
import XCTest
@testable import CodeFM

final class MenuPanelTests: XCTestCase {
    func test_firstPanelSyncShowsOfflinePillAndLaterSyncRestoresHint() {
        let (panel, source) = makePanel()
        defer { panel.close() }

        XCTAssertEqual(streamRowTexts(in: panel), ["Station", "Offline"])
        source.state = .playing
        panel.syncState()
        XCTAssertEqual(streamRowTexts(in: panel), ["Station", "▾"])
        panel.updatePlayerState(.offline)
        XCTAssertEqual(streamRowTexts(in: panel), ["Station", "Offline"])
    }

    func test_resigningKeyDismissesPanel() {
        let (panel, _) = makePanel()
        defer { panel.close() }
        panel.orderFront(nil)
        XCTAssertTrue(panel.isVisible)
        panel.resignKey()
        XCTAssertFalse(panel.isVisible)
    }

    func test_appDeactivationDismissesPanel() {
        let (panel, _) = makePanel()
        defer { panel.close() }
        panel.orderFront(nil)
        XCTAssertTrue(panel.isVisible)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(panel.isVisible)
    }

    func test_panelEscapeIsConsumedAndClosesPanel() throws {
        let (panel, _) = makePanel()
        defer { panel.close() }
        panel.orderFront(nil)
        let event = try escapeEvent(for: panel)
        XCTAssertTrue(event.window === panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertNil(panel.handleLocalEvent(event))
        XCTAssertFalse(panel.isVisible)
    }

    func test_otherWindowEscapeIsReturnedUnchangedAndLeavesPanelOpen() throws {
        let (panel, _) = makePanel()
        let otherWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                   styleMask: .titled, backing: .buffered, defer: false)
        defer {
            panel.close()
            otherWindow.orderOut(nil)
        }
        otherWindow.orderFront(nil)
        panel.orderFront(nil)
        let event = try escapeEvent(for: otherWindow)
        XCTAssertTrue(event.window === otherWindow)
        XCTAssertTrue(panel.handleLocalEvent(event) === event)
        XCTAssertTrue(panel.isVisible)
    }

    func test_otherWindowMouseDownIsReturnedUnchangedAndClosesPanel() throws {
        let (panel, _) = makePanel()
        let otherWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                   styleMask: .titled, backing: .buffered, defer: false)
        defer {
            panel.close()
            otherWindow.orderOut(nil)
        }
        otherWindow.orderFront(nil)
        for type: NSEvent.EventType in [.leftMouseDown, .rightMouseDown, .otherMouseDown] {
            panel.orderFront(nil)
            let event = try mouseEvent(type, windowNumber: registeredWindowNumber(otherWindow))
            XCTAssertTrue(event.window === otherWindow)
            XCTAssertTrue(panel.isVisible)
            XCTAssertTrue(panel.handleLocalEvent(event) === event)
            XCTAssertFalse(panel.isVisible)
        }
    }

    func test_panelMouseDownIsReturnedUnchangedAndLeavesPanelOpen() throws {
        let (panel, _) = makePanel()
        defer { panel.close() }
        panel.orderFront(nil)
        let event = try mouseEvent(.leftMouseDown, windowNumber: registeredWindowNumber(panel))
        XCTAssertTrue(event.window === panel)
        XCTAssertTrue(panel.handleLocalEvent(event) === event)
        XCTAssertTrue(panel.isVisible)
    }

    func test_globalMouseDownExemptsStatusItemButClosesElsewhere() throws {
        let (panel, _) = makePanel()
        defer { panel.close() }
        let statusItemFrame = NSRect(x: 100, y: 200, width: 30, height: 20)
        let event = try mouseEvent(.rightMouseDown, windowNumber: 0)
        panel.orderFront(nil)
        panel.handleGlobalEvent(event, mouseLocation: NSPoint(x: 115, y: 210), statusItemFrame: statusItemFrame)
        XCTAssertTrue(panel.isVisible)
        panel.handleGlobalEvent(event, mouseLocation: NSPoint(x: 99, y: 210), statusItemFrame: statusItemFrame)
        XCTAssertFalse(panel.isVisible)
    }

    private func escapeEvent(for window: NSWindow) throws -> NSEvent {
        let windowNumber = try registeredWindowNumber(window)
        return try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
    }

    private func mouseEvent(_ type: NSEvent.EventType, windowNumber: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
            windowNumber: windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
    }

    private func registeredWindowNumber(_ window: NSWindow) throws -> Int {
        try XCTSkipIf(window.windowNumber <= 0, "WindowServer registration unavailable; run outside the worker sandbox")
        return window.windowNumber
    }

    private func makePanel() -> (LiquidGlassMenuPanel, PanelStreamSource) {
        _ = NSApplication.shared
        let source = PanelStreamSource()
        let station = CodeFM.Stream(
            id: "station", displayName: "Station", subgenre: .lofi,
            type: .directAudio(url: URL(string: "https://example.com/audio")!),
            attribution: Attribution(artist: "Artist", website: URL(string: "https://example.com")!),
            description: "Music", providerLabel: "Provider"
        )
        let player = StreamPlayer(initialStream: station, sourceFactory: { _ in source })
        return (LiquidGlassMenuPanel(streamPlayer: player), source)
    }

    private func streamRowTexts(in panel: NSPanel) -> [String] {
        guard let root = panel.contentView,
              let row = descendants(of: root).first(where: { $0.toolTip == "Switch stream"
                  || $0.toolTip == "Stream temporarily unavailable — pick another" }) else { return [] }
        return descendants(of: row).compactMap { view in
            guard !view.isHiddenOrHasHiddenAncestor, let label = view as? NSTextField else { return nil }
            return label.stringValue
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

private final class PanelStreamSource: StreamSource {
    var state: PlayerState = .offline
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    func play() {}
    func stop() {}
    func dispose() {}
}
