import AppKit
import XCTest
@testable import CodeFM

final class StatusItemMouseAdapterTests: XCTestCase {
    func test_syntheticMouseEventsUseTheirFamilyInsteadOfZeroButtonNumber() throws {
        for (down, up, expected): (NSEvent.EventType, NSEvent.EventType, [StatusItemMouseAdapter.Action]) in [
            (.leftMouseDown, .leftMouseUp, [.togglePlayback]),
            (.rightMouseDown, .rightMouseUp, [.togglePanel]),
            (.otherMouseDown, .otherMouseUp, [])
        ] {
            var actions: [StatusItemMouseAdapter.Action] = []
            let adapter = StatusItemMouseAdapter { actions.append($0) }
            let downEvent = try event(down, [])
            let upEvent = try event(up, [])
            XCTAssertEqual(downEvent.buttonNumber, 0)
            XCTAssertEqual(upEvent.buttonNumber, 0)
            XCTAssertTrue(adapter.handle(downEvent, isInside: true))
            XCTAssertEqual(actions, [])
            XCTAssertTrue(adapter.handle(upEvent, isInside: true))
            XCTAssertEqual(actions, expected)
            XCTAssertFalse(adapter.isPressed)
        }
    }

    func test_mouseUpMustMatchTheDownFamilyEvenWhenButtonNumbersAreEqual() throws {
        let families: [(NSEvent.EventType, NSEvent.EventType)] = [
            (.leftMouseDown, .leftMouseUp), (.rightMouseDown, .rightMouseUp), (.otherMouseDown, .otherMouseUp)
        ]
        for (down, up) in families {
            var actions: [StatusItemMouseAdapter.Action] = []
            let adapter = StatusItemMouseAdapter { actions.append($0) }
            XCTAssertTrue(adapter.handle(try event(down, .control), isInside: true))
            for (_, mismatchedUp) in families where mismatchedUp != up {
                XCTAssertFalse(adapter.handle(try event(mismatchedUp, []), isInside: true))
                XCTAssertTrue(adapter.isPressed)
                XCTAssertEqual(actions, [])
            }
            XCTAssertTrue(adapter.handle(try event(up, []), isInside: true))
            XCTAssertEqual(actions, [.togglePanel])
            XCTAssertFalse(adapter.isPressed)
        }
    }

    func test_controlWithEveryModifierAndMouseButtonOpensPanel() {
        for button: StatusItemMouseAdapter.Button in [.primary, .secondary, .other(0), .other(1), .other(2), .other(4)] {
            for flags: NSEvent.ModifierFlags in [.control, [.control, .option], [.control, .shift],
                                                 [.control, .command], [.control, .option, .shift, .command]] {
                XCTAssertEqual(StatusItemMouseAdapter.action(button: button, modifiers: flags), .togglePanel)
            }
        }
        for flags: NSEvent.ModifierFlags in [[], .option, .shift, .command] {
            XCTAssertEqual(StatusItemMouseAdapter.action(button: .primary, modifiers: flags), .togglePlayback)
            XCTAssertEqual(StatusItemMouseAdapter.action(button: .secondary, modifiers: flags), .togglePanel)
            for button in [0, 1, 2, 4] {
                XCTAssertEqual(StatusItemMouseAdapter.action(button: .other(button), modifiers: flags), .ignore)
            }
        }
    }

    func test_mouseSequenceConsumesNativeDeliveryAndInvokesExactlyOneAction() throws {
        for (down, up): (NSEvent.EventType, NSEvent.EventType) in [
            (.leftMouseDown, .leftMouseUp), (.rightMouseDown, .rightMouseUp), (.otherMouseDown, .otherMouseUp)
        ] {
            var actions: [StatusItemMouseAdapter.Action] = []
            let adapter = StatusItemMouseAdapter { actions.append($0) }
            XCTAssertTrue(adapter.handle(try event(down, .control), isInside: true))
            XCTAssertTrue(actions.isEmpty)
            XCTAssertTrue(adapter.handle(try event(up, []), isInside: true))
            XCTAssertEqual(actions, [.togglePanel])
            XCTAssertFalse(adapter.handle(try event(up, []), isInside: true))
            XCTAssertEqual(actions, [.togglePanel])
        }
    }

    func test_dragOutCancelsAndOutsideClickPassesThrough() throws {
        var actions: [StatusItemMouseAdapter.Action] = []
        let adapter = StatusItemMouseAdapter { actions.append($0) }
        XCTAssertFalse(adapter.handle(try event(.leftMouseDown, []), isInside: false))
        XCTAssertFalse(adapter.handle(try event(.leftMouseUp, []), isInside: false))
        XCTAssertTrue(adapter.handle(try event(.leftMouseDown, []), isInside: true))
        XCTAssertTrue(adapter.handle(try event(.leftMouseUp, []), isInside: false))
        XCTAssertFalse(adapter.isPressed)
        XCTAssertEqual(actions, [])
    }

    func test_outsideDownClearsAStalePressAndDoesNotConsumeItsUp() throws {
        var actions: [StatusItemMouseAdapter.Action] = []
        let adapter = StatusItemMouseAdapter { actions.append($0) }
        XCTAssertTrue(adapter.handle(try event(.leftMouseDown, []), isInside: true))
        XCTAssertFalse(adapter.handle(try event(.leftMouseDown, []), isInside: false))
        XCTAssertFalse(adapter.isPressed)
        XCTAssertFalse(adapter.handle(try event(.leftMouseUp, []), isInside: false))
        XCTAssertEqual(actions, [])
    }

    private func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
}
