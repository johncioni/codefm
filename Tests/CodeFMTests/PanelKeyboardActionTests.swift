import AppKit
import XCTest
@testable import CodeFM

final class PanelKeyboardActionTests: XCTestCase {
    func test_actionRepeatsAreConsumedButVolumeRepeatsStillAdjust() {
        for control: PanelKeyboardAction.Control in [.button, .toggle, .chooser] {
            for key: UInt16 in [36, 76] {
                XCTAssertEqual(PanelKeyboardAction.decide(control: control, key: key,
                    modifiers: [], isARepeat: true), .consume)
            }
        }
        XCTAssertEqual(PanelKeyboardAction.decide(control: .chooser, key: 125,
            modifiers: [], isARepeat: true), .consume)
        XCTAssertEqual(PanelKeyboardAction.decide(control: .slider, key: 124,
            modifiers: [], isARepeat: true), .adjustVolume(0.05))
        XCTAssertEqual(PanelKeyboardAction.decide(control: .slider, key: 123,
            modifiers: [], isARepeat: true), .adjustVolume(-0.05))
    }

    func test_returnTargetsOnlyFocusedActionAndSpaceStaysNative() {
        for control: PanelKeyboardAction.Control in [.button, .toggle] {
            XCTAssertEqual(PanelKeyboardAction.decide(control: control, key: 36, modifiers: []), .press)
            XCTAssertEqual(PanelKeyboardAction.decide(control: control, key: 76, modifiers: []), .press)
            XCTAssertEqual(PanelKeyboardAction.decide(control: control, key: 49, modifiers: []), .passThrough)
        }
        XCTAssertEqual(PanelKeyboardAction.decide(control: .slider, key: 36, modifiers: []), .passThrough)
        XCTAssertEqual(PanelKeyboardAction.decide(control: .none, key: 36, modifiers: []), .passThrough)
        XCTAssertEqual(PanelKeyboardAction.decide(control: .chooser, key: 36, modifiers: []), .openMenu)
        XCTAssertEqual(PanelKeyboardAction.decide(control: .chooser, key: 125, modifiers: []), .openMenu)
        XCTAssertEqual(PanelKeyboardAction.decide(control: .chooser, key: 49, modifiers: []), .passThrough)
    }

    func test_volumeArrowsEndpointsAndModifiedKeys() {
        for key: UInt16 in [123, 125] {
            XCTAssertEqual(PanelKeyboardAction.decide(control: .slider, key: key, modifiers: []), .adjustVolume(-0.05))
        }
        for key: UInt16 in [124, 126] {
            XCTAssertEqual(PanelKeyboardAction.decide(control: .slider, key: key, modifiers: []), .adjustVolume(0.05))
        }
        XCTAssertEqual(PanelKeyboardAction.decide(control: .slider, key: 115, modifiers: []), .setVolume(0))
        XCTAssertEqual(PanelKeyboardAction.decide(control: .slider, key: 119, modifiers: []), .setVolume(1))
        for flags: NSEvent.ModifierFlags in [.command, .control, .option, .shift, [.control, .option]] {
            for control: PanelKeyboardAction.Control in [.slider, .chooser, .button, .toggle] {
                for key: UInt16 in [36, 49, 123, 124, 125, 126, 115, 119, 48] {
                    XCTAssertEqual(PanelKeyboardAction.decide(control: control, key: key, modifiers: flags), .passThrough)
                }
            }
        }
    }
}
