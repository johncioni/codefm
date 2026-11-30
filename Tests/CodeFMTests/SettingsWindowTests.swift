import AppKit
import Carbon
import XCTest
@testable import CodeFM

@MainActor
final class SettingsWindowTests: XCTestCase {
    func test_controlsFollowChangesAndFailedHotkeyRegistration() throws {
        let (controller, settings, _) = try makeWindow()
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

        // The registration boundary reports failure by turning the preference off.
        let observer = FailedHotkeyRegistration(settings: settings)
        NotificationCenter.default.addObserver(observer, selector: #selector(FailedHotkeyRegistration.fail),
                                               name: .codeFMHotkeyConfigChanged, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }
        shortcut.performClick(nil)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: 0, windowNumber: 0, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 49
        ))
        recorder.keyDown(with: event)
        XCTAssertEqual(hotkey.state, .off)
        XCTAssertFalse(recorder.isEnabled)
        XCTAssertFalse(shortcut.isEnabled)
        XCTAssertEqual(shortcut.title, "⇧⌘Space")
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
        XCTAssertTrue(recorder.isEnabled)
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertNil(settings.hotkey)
        XCTAssertEqual(hotkey.state, .off)
        controller.close()
        XCTAssertFalse(recorder.isRecording)
        XCTAssertFalse(recorder.isEnabled)
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertNil(settings.hotkey)
    }

    func test_openingSectionsScrollsTheirHeadingsIntoView() throws {
        _ = NSApplication.shared
        let catalog = try StreamCatalog.loadBundled()
        let player = StreamPlayer(initialStream: catalog.streams[0], sourceFactory: { _ in SettingsTestSource() })
        let controller = SettingsWindow(catalog: catalog, settings: Settings(), player: player)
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

    private func makeWindow() throws -> (SettingsWindow, Settings, UserDefaults) {
        _ = NSApplication.shared
        let suite = "CodeFM.SettingsWindowTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        settings.registerDefaults()
        let catalog = try StreamCatalog.loadBundled()
        let player = StreamPlayer(initialStream: catalog.streams[0], sourceFactory: { _ in SettingsTestSource() })
        return (SettingsWindow(catalog: catalog, settings: settings, player: player), settings, defaults)
    }
}

private final class FailedHotkeyRegistration: NSObject {
    let settings: Settings
    init(settings: Settings) { self.settings = settings }
    @objc func fail() { settings.globalHotkeyEnabled = false }
    deinit { NotificationCenter.default.removeObserver(self) }
}

private final class SettingsTestSource: StreamSource {
    var state: PlayerState = .stopped
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    func play() {}
    func stop() {}
    func dispose() {}
}
