import AppKit
import Carbon
import XCTest
@testable import CodeFM

@MainActor
final class HotkeySettingsTests: XCTestCase {
    func test_disabledLegacyAndFreshPreferencesHaveNoShortcut() throws {
        for enabled in [nil, false] as [Bool?] {
            let (settings, defaults, _) = try preferences()
            if let enabled { defaults.set(enabled, forKey: "globalHotkeyEnabled") }
            settings.registerDefaults()
            XCTAssertNil(defaults.object(forKey: "hotkeyKeyCode"))
            XCTAssertNil(defaults.object(forKey: "hotkeyModifiers"))
            XCTAssertFalse(settings.globalHotkeyEnabled)
        }
    }

    func test_enabledLegacyDefaultBecomesExplicitAndSurvivesRelaunch() throws {
        let (settings, defaults, suite) = try preferences()
        defaults.set(true, forKey: "globalHotkeyEnabled")
        settings.registerDefaults()
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?["hotkeyKeyCode"] as? Int, 35)
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?["hotkeyModifiers"] as? Int, 768)
        XCTAssertTrue(settings.globalHotkeyEnabled)
        settings.globalHotkeyEnabled = false
        Settings(defaults: defaults).registerDefaults()
        XCTAssertEqual(defaults.integer(forKey: "hotkeyKeyCode"), 35)
        XCTAssertEqual(defaults.integer(forKey: "hotkeyModifiers"), 768)
    }

    func test_explicitShortcutIsPreservedWhetherEnabledOrDisabled() throws {
        for enabled in [true, false] {
            let (settings, defaults, _) = try preferences()
            defaults.set(enabled, forKey: "globalHotkeyEnabled")
            defaults.set(36, forKey: "hotkeyKeyCode")
            defaults.set(Int(controlKey), forKey: "hotkeyModifiers")
            settings.registerDefaults()
            XCTAssertEqual(defaults.integer(forKey: "hotkeyKeyCode"), 36)
            XCTAssertEqual(defaults.integer(forKey: "hotkeyModifiers"), 4096)
            XCTAssertEqual(settings.globalHotkeyEnabled, enabled)
        }
    }

    func test_storedShiftAndOptionShortcutsSurviveMigrationWhetherEnabledOrDisabled() throws {
        for enabled in [true, false] {
            for modifiers in [UInt32(shiftKey), UInt32(optionKey)] {
                let (settings, defaults, _) = try preferences()
                defaults.set(enabled, forKey: "globalHotkeyEnabled")
                defaults.set(49, forKey: "hotkeyKeyCode")
                defaults.set(Int(modifiers), forKey: "hotkeyModifiers")
                settings.registerDefaults()
                XCTAssertEqual(settings.hotkey, HotkeyShortcut(keyCode: 49, modifiers: modifiers))
                XCTAssertEqual(settings.globalHotkeyEnabled, enabled)
            }
        }
    }

    func test_shiftAndOptionAloneDoNotReplaceShortcut() throws {
        for modifiers: NSEvent.ModifierFlags in [[], .shift, .option, [.shift, .option]] {
            let (settings, defaults, _) = try preferences()
            defaults.set(36, forKey: "hotkeyKeyCode")
            defaults.set(Int(cmdKey), forKey: "hotkeyModifiers")
            let recorder = HotkeyRecorderView(settings: settings)
            let button = try shortcutButton(recorder)
            button.performClick(nil)
            recorder.keyDown(with: try event(key: 1, modifiers: modifiers))
            XCTAssertEqual(defaults.integer(forKey: "hotkeyKeyCode"), 36)
            XCTAssertEqual(defaults.integer(forKey: "hotkeyModifiers"), 256)
            XCTAssertEqual(button.title, "Type shortcut...")
        }
    }

    func test_escapeAndFocusLossPreserveShortcutAndEnabledState() throws {
        for enabled in [true, false] {
            for escape in [true, false] {
                let (settings, defaults, _) = try preferences()
                defaults.set(enabled, forKey: "globalHotkeyEnabled")
                defaults.set(36, forKey: "hotkeyKeyCode")
                defaults.set(Int(cmdKey), forKey: "hotkeyModifiers")
                let recorder = HotkeyRecorderView(settings: settings)
                let button = try shortcutButton(recorder)
                button.performClick(nil)
                if escape { recorder.keyDown(with: try event(key: 53, modifiers: [])) }
                else { XCTAssertTrue(recorder.resignFirstResponder()) }
                XCTAssertEqual(defaults.integer(forKey: "hotkeyKeyCode"), 36)
                XCTAssertEqual(defaults.integer(forKey: "hotkeyModifiers"), 256)
                XCTAssertEqual(settings.globalHotkeyEnabled, enabled)
                XCTAssertEqual(button.title, "⌘Return")
            }
        }
    }

    func test_cancellingFirstShortcutLeavesPreferencesEmptyAndDisabled() throws {
        let (settings, _, _) = try preferences()
        settings.registerDefaults()
        let recorder = HotkeyRecorderView(settings: settings)
        recorder.beginRecording(enablingHotkey: true)
        recorder.keyDown(with: try event(key: 53, modifiers: []))
        XCTAssertFalse(recorder.isRecording)
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertNil(settings.hotkey)
        XCTAssertEqual(try shortcutButton(recorder).title, "Record shortcut...")
    }

    func test_commandOrControlRecordsButDoesNotEnableBeforeRegistration() throws {
        let cases: [(NSEvent.ModifierFlags, UInt32, String)] = [
            (.command, 256, "⌘Return"), (.control, 4096, "⌃Return"),
            ([.command, .shift], 768, "⇧⌘Return"), ([.control, .option], 6144, "⌃⌥Return")
        ]
        for (flags, modifiers, title) in cases {
            let (settings, _, _) = try preferences()
            settings.registerDefaults()
            let recorder = HotkeyRecorderView(settings: settings)
            recorder.beginRecording(enablingHotkey: true)
            recorder.keyDown(with: try event(key: 36, modifiers: flags))
            XCTAssertEqual(settings.hotkey, HotkeyShortcut(keyCode: 36, modifiers: modifiers))
            XCTAssertFalse(settings.globalHotkeyEnabled)
            XCTAssertFalse(recorder.isRecording)
            XCTAssertEqual(try shortcutButton(recorder).title, title)
        }
    }

    func test_printableNamesComeFromKeyboardLayout() throws {
        let cases: [(String, UInt32, String)] = [
            ("com.apple.keylayout.US", 0, "A"), ("com.apple.keylayout.French", 0, "Q"),
            ("com.apple.keylayout.US", 33, "["), ("com.apple.keylayout.US", 42, "\\"),
            ("com.apple.keylayout.German", 27, "ß")
        ]
        for (identifier, key, name) in cases {
            let filter = [kTISPropertyInputSourceID: identifier] as CFDictionary
            let sources = TISCreateInputSourceList(filter, true).takeRetainedValue()
            guard CFArrayGetCount(sources) > 0 else {
                XCTFail("Missing system keyboard layout: \(identifier)")
                return
            }
            let pointer = try XCTUnwrap(CFArrayGetValueAtIndex(sources, 0))
            let source = Unmanaged<TISInputSource>.fromOpaque(pointer).takeUnretainedValue()
            XCTAssertEqual(HotkeyManager.keyCodeDescription(for: key, source: source), name)
        }
    }

    private func preferences() throws -> (Settings, UserDefaults, String) {
        _ = NSApplication.shared
        let suite = "CodeFM.HotkeySettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return (Settings(defaults: defaults), defaults, suite)
    }

    private func shortcutButton(_ recorder: HotkeyRecorderView) throws -> NSButton {
        try XCTUnwrap(recorder.subviews.compactMap { $0 as? NSButton }.first)
    }

    private func event(key: UInt16, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: 0, context: nil, characters: "s",
            charactersIgnoringModifiers: "s", isARepeat: false, keyCode: key))
    }
}
