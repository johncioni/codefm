import AppKit
import XCTest
@testable import CodeFM

final class MenuPanelPolicyTests: XCTestCase {
    func test_onlyOfflineShowsOfflineIndicator() {
        let cases: [(PlayerState, Bool)] = [
            (.offline, true), (.loading, false), (.playing, false), (.stopped, false)
        ]
        for (state, expected) in cases {
            XCTAssertEqual(MenuPanelPolicy.isOffline(state), expected, "\(state)")
        }
    }

    func test_escapeIsConsumedOnlyForPanelWindow() {
        XCTAssertEqual(MenuPanelPolicy.action(for: .keyDown, keyCode: 53,
                                             isPanelWindow: true, isStatusItem: false), .dismissAndConsume)
        XCTAssertEqual(MenuPanelPolicy.action(for: .keyDown, keyCode: 53,
                                             isPanelWindow: false, isStatusItem: false), .passThrough)
        XCTAssertEqual(MenuPanelPolicy.action(for: .keyDown, keyCode: 36,
                                             isPanelWindow: true, isStatusItem: false), .passThrough)
        XCTAssertEqual(MenuPanelPolicy.action(for: .keyUp, keyCode: 53,
                                             isPanelWindow: true, isStatusItem: false), .passThrough)
    }

    func test_mouseDownElsewhereDismissesWithoutConsumingClick() {
        for type: NSEvent.EventType in [.leftMouseDown, .rightMouseDown, .otherMouseDown] {
            XCTAssertEqual(MenuPanelPolicy.action(for: type,
                                                 isPanelWindow: false, isStatusItem: false), .dismiss)
            XCTAssertEqual(MenuPanelPolicy.action(for: type,
                                                 isPanelWindow: true, isStatusItem: false), .passThrough)
            XCTAssertEqual(MenuPanelPolicy.action(for: type,
                                                 isPanelWindow: false, isStatusItem: true), .passThrough)
        }
    }

    func test_nonMouseDownEventsDoNotDismissPanel() {
        for type: NSEvent.EventType in [.leftMouseUp, .rightMouseUp, .otherMouseUp, .mouseMoved, .scrollWheel] {
            XCTAssertEqual(MenuPanelPolicy.action(for: type,
                                                 isPanelWindow: false, isStatusItem: false), .passThrough)
        }
    }
}
