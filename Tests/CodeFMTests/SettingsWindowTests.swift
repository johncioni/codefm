import AppKit
import Carbon
import XCTest
@testable import CodeFM

@MainActor
final class SettingsWindowTests: XCTestCase {
    func test_controlsFollowChangesAndFailedHotkeyRegistration() throws {
        let registrar = TestHotkeyRegistrar()
        registrar.succeeds = false
        let (controller, settings, _) = try makeWindow(registrar: registrar)
        defer { controller.close() }
        let play = try button("Start playing when Code FM launches", in: controller)
        let hotkey = try button("Enable global play/pause hotkey", in: controller)
        let recorder = try XCTUnwrap(descendants(of: XCTUnwrap(controller.window?.contentView))
            .compactMap { $0 as? HotkeyRecorderView }.first)
        let shortcut = try XCTUnwrap(recorder.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertEqual(play.state, .off)
        XCTAssertEqual(hotkey.state, .off)

        settings.playAtStart = true
        settings.globalHotkeyEnabled = true
        settings.hotkey = HotkeyShortcut(keyCode: 36, modifiers: UInt32(controlKey | optionKey))
        XCTAssertEqual(play.state, .on)
        XCTAssertEqual(hotkey.state, .on)
        XCTAssertEqual(shortcut.title, "⌃⌥Return")
        XCTAssertTrue(shortcut.isEnabled)

        shortcut.performClick(nil)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: 0, windowNumber: 0, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 49
        ))
        recorder.keyDown(with: event)
        XCTAssertEqual(hotkey.state, .off)
        XCTAssertTrue(shortcut.isEnabled)
        XCTAssertEqual(shortcut.title, "⇧⌘Space")
        shortcut.performClick(nil)
        recorder.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control],
            timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        )))
        XCTAssertEqual(settings.hotkey, HotkeyShortcut(keyCode: 36, modifiers: 4096))
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertEqual(registrar.attempts, [HotkeyShortcut(keyCode: 49, modifiers: 768)])
    }

    func test_toggleRecordingEnablesOnlyAfterSuccessfulRegistration() throws {
        for succeeds in [true, false] {
            let registrar = TestHotkeyRegistrar()
            registrar.succeeds = succeeds
            let (controller, settings, _) = try makeWindow(registrar: registrar)
            defer { controller.close() }
            let toggle = try button("Enable global play/pause hotkey", in: controller)
            let recorder = try recorder(in: controller)
            toggle.performClick(nil)
            XCTAssertTrue(recorder.isRecording)
            XCTAssertFalse(settings.globalHotkeyEnabled)
            XCTAssertEqual(registrar.attempts, [])
            recorder.keyDown(with: try keyEvent(36, modifiers: .control))
            let shortcut = HotkeyShortcut(keyCode: 36, modifiers: 4096)
            XCTAssertEqual(settings.hotkey, shortcut)
            XCTAssertEqual(registrar.attempts, [shortcut])
            XCTAssertEqual(settings.globalHotkeyEnabled, succeeds)
            XCTAssertEqual(toggle.state, succeeds ? .on : .off)
            XCTAssertEqual(registrar.active, succeeds ? shortcut : nil)
        }
    }

    func test_configureWithoutShortcutRecordsWithoutEnabling() throws {
        let registrar = TestHotkeyRegistrar()
        let (controller, settings, _) = try makeWindow(registrar: registrar)
        defer { controller.close() }
        controller.recordHotkeyIfNeeded()
        let recorder = try recorder(in: controller)
        XCTAssertTrue(recorder.isRecording)
        recorder.keyDown(with: try keyEvent(36, modifiers: .command))
        XCTAssertEqual(settings.hotkey, HotkeyShortcut(keyCode: 36, modifiers: 256))
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertEqual(registrar.attempts, [])
    }

    func test_recordingSuspendsActiveHotkeyAndRestoresItOnEveryExit() throws {
        for exit in ["record", "escape", "focus", "deactivate", "close", "registrationFailure"] {
            let registrar = TestHotkeyRegistrar()
            let (controller, settings, _) = try makeWindow(registrar: registrar)
            defer { controller.close() }
            let saved = HotkeyShortcut(keyCode: 36, modifiers: 4096)
            settings.hotkey = saved
            try button("Enable global play/pause hotkey", in: controller).performClick(nil)
            XCTAssertEqual(registrar.active, saved)
            let recorder = try recorder(in: controller)
            try XCTUnwrap(recorder.subviews.compactMap { $0 as? NSButton }.first).performClick(nil)
            XCTAssertTrue(recorder.isRecording)
            XCTAssertNil(registrar.active, "\(exit): the active combination must reach the recorder")
            XCTAssertTrue(settings.globalHotkeyEnabled)
            switch exit {
            case "record": recorder.keyDown(with: try keyEvent(36, modifiers: .control))
            case "escape": recorder.keyDown(with: try keyEvent(53, modifiers: []))
            case "focus": XCTAssertTrue(recorder.resignFirstResponder())
            case "deactivate":
                controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification,
                                                          object: controller.window))
            case "close": controller.close()
            default:
                registrar.succeeds = false
                recorder.keyDown(with: try keyEvent(36, modifiers: .control))
            }
            XCTAssertFalse(recorder.isRecording)
            XCTAssertEqual(registrar.attempts, [saved, saved])
            XCTAssertEqual(settings.hotkey, saved)
            XCTAssertEqual(settings.globalHotkeyEnabled, exit != "registrationFailure")
            XCTAssertEqual(registrar.active, exit == "registrationFailure" ? nil : saved)
        }
    }

    func test_showWindowRereadsPreferences() throws {
        let (controller, _, defaults) = try makeWindow()
        defer { controller.close() }
        let play = try button("Start playing when Code FM launches", in: controller)
        XCTAssertEqual(play.state, .off)
        defaults.set(true, forKey: "playAtStart")
        defaults.set("random", forKey: "defaultStreamId")
        controller.showWindow(nil)
        XCTAssertEqual(play.state, .on)
        XCTAssertEqual(try button("Play a random stream on launch", in: controller).state, .on)
        controller.close()
        defaults.set(false, forKey: "playAtStart")
        controller.showWindow(nil)
        XCTAssertEqual(play.state, .off)
    }

    func test_loginItemChangeRefreshesActualStatus() throws {
        let (controller, _, _) = try makeWindow()
        defer { controller.close() }
        let login = try button("Launch Code FM at login", in: controller)
        let enabled = LoginItemManager.shared.isEnabled
        login.state = enabled ? .off : .on
        // Requesting the current status exercises notification without registering a login item.
        XCTAssertTrue(LoginItemManager.shared.setEnabled(enabled))
        XCTAssertEqual(login.state, enabled ? .on : .off)
    }

    func test_enablingWithoutShortcutRecordsFirstAndClosingCancels() throws {
        let (controller, settings, _) = try makeWindow()
        let hotkey = try button("Enable global play/pause hotkey", in: controller)
        let recorder = try XCTUnwrap(descendants(of: XCTUnwrap(controller.window?.contentView))
            .compactMap { $0 as? HotkeyRecorderView }.first)
        controller.showWindow(nil)
        hotkey.performClick(nil)
        XCTAssertTrue(recorder.isRecording)
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertNil(settings.hotkey)
        XCTAssertEqual(hotkey.state, .off)
        controller.close()
        XCTAssertFalse(recorder.isRecording)
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertNil(settings.hotkey)
    }

    func test_openingSectionsScrollsTheirHeadingsIntoView() throws {
        let (controller, _, _) = try makeWindow()
        let scroll = try XCTUnwrap(controller.window?.contentView as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        defer { controller.close() }
        scroll.layoutSubtreeIfNeeded()

        for (section, title) in [(SettingsSection.general, "General"), (.startup, "Startup"), (.library, "Stream Library")] {
            controller.scroll(to: section)
            let heading = try XCTUnwrap(descendants(of: document).compactMap { $0 as? NSTextField }
                .first { $0.stringValue == title })
            let rect = document.convert(heading.bounds, from: heading)
            XCTAssertGreaterThan(rect.height, 0)
            XCTAssertTrue(document.visibleRect.contains(rect), "\(title) heading must be visible")
        }
        XCTAssertTrue(document.isFlipped)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 0.5)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func button(_ title: String, in controller: SettingsWindow) throws -> NSButton {
        let content = try XCTUnwrap(controller.window?.contentView)
        return try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSButton }.first { $0.title == title })
    }

    private func recorder(in controller: SettingsWindow) throws -> HotkeyRecorderView {
        let content = try XCTUnwrap(controller.window?.contentView)
        return try XCTUnwrap(descendants(of: content).compactMap { $0 as? HotkeyRecorderView }.first)
    }

    private func keyEvent(_ key: UInt16, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: key))
    }

    private func makeWindow(registrar: TestHotkeyRegistrar = TestHotkeyRegistrar()) throws
        -> (SettingsWindow, Settings, UserDefaults) {
        _ = NSApplication.shared
        let suite = "CodeFM.SettingsWindowTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        settings.registerDefaults()
        let catalog = try StreamCatalog.loadBundled()
        let player = StreamPlayer(initialStream: catalog.streams[0], sourceFactory: { _ in SettingsTestSource() })
        let registration = HotkeyRegistration(settings: settings, register: registrar.register,
                                              unregister: registrar.unregister)
        return (SettingsWindow(catalog: catalog, settings: settings, player: player,
                               hotkeyRegistration: registration), settings, defaults)
    }
}

private final class TestHotkeyRegistrar {
    var succeeds = true
    var active: HotkeyShortcut?
    var attempts: [HotkeyShortcut] = []

    func register(_ shortcut: HotkeyShortcut) -> Bool {
        attempts.append(shortcut)
        active = succeeds ? shortcut : nil
        return succeeds
    }

    func unregister() { active = nil }
}

private final class SettingsTestSource: StreamSource {
    var state: PlayerState = .stopped
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    func play() {}
    func stop() {}
    func dispose() {}
}
