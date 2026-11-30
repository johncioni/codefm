import AppKit
import XCTest
@testable import CodeFM

final class RecorderKeyEquivalentTests: XCTestCase {
    func test_windowDispatchCapturesCommandQAndWBeforeInstalledMenu() throws {
        _ = NSApplication.shared
        let oldMenu = NSApp.mainMenu
        defer { NSApp.mainMenu = oldMenu }
        let menu = ApplicationMenu.make()
        let commands = MenuCommandProbe()
        for item in menu.items.flatMap({ $0.submenu?.items ?? [] }) { item.target = commands }
        NSApp.mainMenu = menu
        for (key, character): (UInt16, String) in [(12, "q"), (13, "w")] {
            let suite = "CodeFM.RecorderWindow.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = Settings(defaults: defaults)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 60),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.orderOut(nil) }
            let recorder = HotkeyRecorderView(settings: settings)
            window.contentView = recorder
            window.orderFront(nil)
            recorder.beginRecording()
            XCTAssertTrue(window.firstResponder === recorder)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: key))
            let consumed = window.performKeyEquivalent(with: event)
            if !consumed { _ = menu.performKeyEquivalent(with: event) }
            XCTAssertTrue(consumed)
            XCTAssertEqual(settings.hotkey, HotkeyShortcut(keyCode: UInt32(key), modifiers: 256))
            let repeatEvent = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: true, keyCode: key))
            let repeatConsumed = window.performKeyEquivalent(with: repeatEvent)
            if !repeatConsumed { _ = menu.performKeyEquivalent(with: repeatEvent) }
            XCTAssertTrue(repeatConsumed)
            XCTAssertTrue(window.isVisible)
            XCTAssertEqual(commands.quitCount, 0)
            XCTAssertEqual(commands.closeCount, 0)
        }
    }

    func test_equivalentValidationAndEscapePreserveExistingShortcut() throws {
        _ = NSApplication.shared
        let suite = "CodeFM.RecorderValidation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        let saved = HotkeyShortcut(keyCode: 36, modifiers: 4096)
        settings.hotkey = saved
        let recorder = HotkeyRecorderView(settings: settings)
        var ended: [Bool] = []
        recorder.onRecordingEnded = { ended.append($0) }
        recorder.beginRecording(enablingHotkey: true)
        for flags: NSEvent.ModifierFlags in [[], .option, .shift] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: "q", charactersIgnoringModifiers: "q",
                isARepeat: false, keyCode: 12))
            XCTAssertTrue(recorder.performKeyEquivalent(with: event))
            XCTAssertEqual(settings.hotkey, saved)
            XCTAssertTrue(recorder.isRecording)
            XCTAssertEqual(ended, [])
        }
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        XCTAssertTrue(recorder.performKeyEquivalent(with: escape))
        XCTAssertEqual(ended, [false])
        XCTAssertEqual(settings.hotkey, saved)
        XCTAssertFalse(recorder.isRecording)
    }

    func test_recordingCommandQAndWConsumesKeyBeforeMenuAndStoresExactlyOnce() throws {
        _ = NSApplication.shared
        for (key, character): (UInt16, String) in [(12, "q"), (13, "w")] {
            let suite = "CodeFM.RecorderEquivalent.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = Settings(defaults: defaults)
            let recorder = HotkeyRecorderView(settings: settings)
            var ended: [Bool] = []
            recorder.onRecordingEnded = { ended.append($0) }
            recorder.beginRecording(enablingHotkey: true)
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: 0, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: key
            ))
            XCTAssertTrue(recorder.performKeyEquivalent(with: event))
            XCTAssertEqual(settings.hotkey, HotkeyShortcut(keyCode: UInt32(key), modifiers: 256))
            XCTAssertEqual(ended, [true])
            XCTAssertFalse(recorder.isRecording)
            let repeatEvent = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1,
                windowNumber: 0, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: true, keyCode: key
            ))
            XCTAssertTrue(recorder.performKeyEquivalent(with: repeatEvent))
            XCTAssertEqual(ended, [true])
            let keyUp = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyUp, location: .zero, modifierFlags: .command, timestamp: 2,
                windowNumber: 0, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: key
            ))
            recorder.keyUp(with: keyUp)
            XCTAssertFalse(recorder.performKeyEquivalent(with: repeatEvent))
            XCTAssertFalse(recorder.performKeyEquivalent(with: event))
            XCTAssertEqual(ended, [true])
            recorder.beginRecording(enablingHotkey: true)
            XCTAssertTrue(recorder.performKeyEquivalent(with: event))
            XCTAssertTrue(recorder.performKeyEquivalent(with: repeatEvent))
            XCTAssertFalse(recorder.performKeyEquivalent(with: event), "A new non-repeat press passes through even if key-up was lost")
            XCTAssertEqual(ended, [true, true], "Repeats must never record or end a session again")
        }
    }
}

private final class MenuCommandProbe: NSObject {
    var quitCount = 0
    var closeCount = 0
    @objc func terminate(_ sender: Any?) { quitCount += 1 }
    @objc func performClose(_ sender: Any?) { closeCount += 1 }
}
