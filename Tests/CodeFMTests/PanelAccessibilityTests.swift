import AppKit
import XCTest
@testable import CodeFM

final class PanelAccessibilityTests: XCTestCase {
    func test_playButtonCenterHitsTheNativeButton() {
        _ = NSApplication.shared
        let button = CircularPlayButton(frame: NSRect(x: 0, y: 0, width: 36, height: 36))
        button.layoutSubtreeIfNeeded()
        XCTAssertTrue(button.hitTest(NSPoint(x: 18, y: 18)) === button)
    }

    func test_stationIconAndTitleHitTheNativeChooser() {
        _ = NSApplication.shared
        let row = StationRow(frame: NSRect(x: 0, y: 0, width: 280, height: 34))
        row.layoutSubtreeIfNeeded()
        XCTAssertTrue(row.hitTest(NSPoint(x: 18, y: 17)) === row.chooser)
        XCTAssertTrue(row.hitTest(NSPoint(x: 100, y: 17)) === row.chooser)
    }

    func test_nativeControlsHaveSingleLabelsAndCyclicConfiguredKeyOrder() throws {
        let (panel, _) = makePanel()
        defer { panel.close() }
        XCTAssertEqual(panel.title, "Code FM controls")
        let labels = ["Retry playback", "Station", "Volume", "Play at Start", "Start at Login",
                      "Enable Global Hotkey", "Configure Hotkey", "About Code FM", "What's New", "Quit Code FM"]
        let controls = try labels.map { try control($0, in: panel) }
        XCTAssertTrue(controls[0] is NSButton)
        XCTAssertTrue(controls[1] is NSPopUpButton)
        XCTAssertTrue(controls[2] is NSSlider)
        // AppKit exposes pullsDown: true as AXMenuButton, preserving native semantics.
        XCTAssertEqual(controls[1].accessibleControl.accessibilityRole(), .menuButton)
        XCTAssertEqual(controls[2].accessibleControl.accessibilityRole(), .slider)
        for index in 3...5 {
            XCTAssertTrue(controls[index] is NSSwitch)
            XCTAssertEqual(controls[index].accessibleControl.accessibilityRole(), .button)
            XCTAssertEqual(controls[index].accessibleControl.accessibilitySubrole()?.rawValue, "AXSwitch")
        }
        for index in 6...9 { XCTAssertTrue(controls[index] is NSButton) }
        for index in [0, 6, 7, 8, 9] {
            XCTAssertEqual(controls[index].accessibleControl.accessibilityRole(), .button)
            XCTAssertNil(controls[index].accessibleControl.accessibilityValue())
        }
        let expectedSwitchValues = [Settings.shared.playAtStart, LoginItemManager.shared.isEnabled,
                                    Settings.shared.globalHotkeyEnabled]
        for (index, value) in expectedSwitchValues.enumerated() {
            XCTAssertEqual(controls[index + 3].accessibleControl.accessibilityValue() as? NSNumber, NSNumber(value: value))
        }
        for index in controls.indices {
            XCTAssertTrue(controls[index].nextKeyView === controls[(index + 1) % controls.count])
        }
        panel.makeKeyAndOrderFront(nil)
        for index in controls.indices {
            XCTAssertTrue(controls[index].nextKeyView === controls[(index + 1) % controls.count])
        }
        let views = descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSControl }
        for label in labels {
            XCTAssertEqual(views.filter { $0.accessibleControl.isAccessibilityElement() && $0.accessibleControl.accessibilityLabel() == label }.count, 1)
        }
    }

    func test_playbackLabelsStatusAndStationValueFollowState() throws {
        let (panel, source) = makePanel()
        defer { panel.close() }
        let cases: [(PlayerState, String, String)] = [
            (.playing, "Pause", "Playing"), (.loading, "Stop", "Loading"),
            (.stopped, "Play", "Stopped"), (.offline, "Retry playback", "Offline")
        ]
        for (state, label, status) in cases {
            source.state = state
            panel.syncState()
            XCTAssertEqual(try control(label, in: panel).accessibleControl.accessibilityRole(), .button)
            let statusView = try XCTUnwrap(descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSTextField }
                .first { $0.accessibleControl.accessibilityLabel() == "Playback status" })
            XCTAssertEqual(statusView.accessibleControl.accessibilityRole(), .staticText)
            XCTAssertEqual(statusView.accessibleControl.accessibilityValue() as? String, status)
            let visibleStatus = state == .playing ? "Now Playing" : (state == .loading ? "Loading…" : status)
            XCTAssertEqual(statusView.stringValue, visibleStatus)
            let chooser = try XCTUnwrap(try control("Station", in: panel) as? NSPopUpButton)
            XCTAssertEqual(chooser.title, state == .offline ? "Station — Offline" : "Station")
            XCTAssertEqual(chooser.accessibleControl.accessibilityValue() as? String,
                           state == .offline ? "Station — Offline" : "Station")
        }
    }

    func test_volumeHasNumericValueAndPercentDescriptionAndPersistsNativeActionOnce() throws {
        _ = NSApplication.shared
        let row = GlassVolumeRow()
        let slider = try XCTUnwrap(row.subviews.compactMap { $0 as? NSSlider }.first)
        row.setValue(0.4)
        XCTAssertEqual(slider.accessibleControl.accessibilityLabel(), "Volume")
        XCTAssertEqual((slider.accessibleControl.accessibilityValue() as? NSNumber)?.doubleValue ?? -1, 0.4, accuracy: 0.001)
        XCTAssertEqual(slider.accessibleControl.accessibilityValueDescription(), "40%")
        var values: [Float] = []
        row.onVolumeChanged = { values.append($0) }
        slider.floatValue = 0.65
        slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(values, [0.65])
        XCTAssertEqual(slider.accessibleControl.accessibilityValueDescription(), "65%")
    }

    func test_switchUsesNativeActionAndRollsBackToAuthoritativeValue() throws {
        _ = NSApplication.shared
        let row = ToggleRow(icon: "play.fill", label: "Play at Start")
        let toggle = try XCTUnwrap(row.subviews.compactMap { $0 as? NSSwitch }.first)
        XCTAssertEqual(toggle.accessibleControl.accessibilityLabel(), "Play at Start")
        var values: [Bool] = []
        row.onToggle = { values.append($0); row.isOn = false }
        toggle.performClick(nil)
        XCTAssertEqual(values, [true])
        XCTAssertEqual(toggle.state, .off)
        XCTAssertEqual((toggle.accessibleControl.accessibilityValue() as? NSNumber)?.intValue, 0)
    }

    func test_actionRowNativePressInvokesCallbackOnce() throws {
        _ = NSApplication.shared
        let row = MenuRow(icon: "info.circle.fill", label: "About Code FM")
        let button = try XCTUnwrap(row.subviews.compactMap { $0 as? NSButton }.first)
        var count = 0
        row.onClick = { count += 1 }
        button.performClick(nil)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(button.accessibleControl.accessibilityLabel(), "About Code FM")
    }

    func test_nativeVolumeAccessibilityActionsPersistAndUpdateDescription() throws {
        _ = NSApplication.shared
        let row = GlassVolumeRow()
        let slider = try XCTUnwrap(row.subviews.compactMap { $0 as? NSSlider }.first)
        row.setValue(0.4)
        var values: [Float] = []
        row.onVolumeChanged = { values.append($0) }
        // AppKit's legacy cell API reports false even after performing the action.
        // Assert the actual value, callback count and spoken percent instead.
        _ = slider.accessibleControl.accessibilityPerformIncrement()
        XCTAssertEqual(slider.doubleValue, 0.45, accuracy: 0.001)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.last ?? -1, 0.45, accuracy: 0.001)
        XCTAssertEqual(slider.accessibleControl.accessibilityValueDescription(), "45%")
        _ = slider.accessibleControl.accessibilityPerformDecrement()
        XCTAssertEqual(slider.doubleValue, 0.4, accuracy: 0.001)
        XCTAssertEqual(values.count, 2)
        slider.accessibleControl.setAccessibilityValue(NSNumber(value: 0.75))
        XCTAssertEqual(slider.doubleValue, 0.75, accuracy: 0.001)
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(slider.accessibleControl.accessibilityValueDescription(), "75%")
    }

    func test_stationMenuRebuildsFullNamesSelectionAndNativeActions() throws {
        let (panel, _) = makePanel()
        defer { panel.close() }
        let station = try StreamCatalog.loadBundled().streams[0]
        panel.allStreams = [station]
        panel.currentStreamId = station.id
        let chooser = try XCTUnwrap(try control("Station", in: panel) as? NSPopUpButton)
        XCTAssertTrue(chooser.pullsDown)
        let menu = try XCTUnwrap(chooser.menu)
        panel.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.items.first { ($0.representedObject as? CodeFM.Stream)?.id == station.id })
        XCTAssertEqual(item.title, station.displayName)
        XCTAssertEqual(item.indentationLevel, 1)
        XCTAssertEqual(item.state, .on)
        XCTAssertFalse(try XCTUnwrap(menu.items.first { $0.title == station.subgenre.displayName }).isEnabled)
        let random = try XCTUnwrap(menu.items.first { $0.title == "🎲  Random" })
        XCTAssertEqual(random.accessibilityLabel(), "Random station")
        var selected: [String] = []
        var randomCalls = 0
        var libraryCalls = 0
        panel.onSelectStream = { selected.append($0.id) }
        panel.onSelectRandom = { randomCalls += 1 }
        panel.onOpenStreamLibrary = { libraryCalls += 1 }
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(selected, [station.id])
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(random.action), to: random.target, from: random))
        XCTAssertEqual(randomCalls, 1)
        let library = try XCTUnwrap(menu.items.first { $0.title == "Open Stream Library…" })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(library.action), to: library.target, from: library))
        XCTAssertEqual(libraryCalls, 1)
        panel.allStreams = []
        panel.menuNeedsUpdate(menu)
        XCTAssertFalse(menu.items.contains { $0.representedObject is CodeFM.Stream })
    }

    func test_panelSwitchesResyncAndHotkeyHelpUsesSpokenModifiers() throws {
        let suite = "CodeFM.PanelSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        settings.hotkey = HotkeyShortcut(keyCode: 36, modifiers: 256 + 512 + 2048 + 4096)
        let (panel, _) = makePanel(settings: settings)
        defer { panel.close() }
        let play = try XCTUnwrap(try control("Play at Start", in: panel) as? NSSwitch)
        play.performClick(nil)
        XCTAssertTrue(settings.playAtStart)
        XCTAssertEqual(play.state, .on)
        let hotkey = try XCTUnwrap(try control("Enable Global Hotkey", in: panel) as? NSSwitch)
        var registrations = 0
        panel.onHotkeyEnabledChanged = { registrations += 1; settings.globalHotkeyEnabled = false }
        hotkey.performClick(nil)
        XCTAssertEqual(registrations, 1)
        XCTAssertFalse(settings.globalHotkeyEnabled)
        XCTAssertEqual(hotkey.state, .off)
        XCTAssertEqual(try control("Configure Hotkey", in: panel).accessibleControl.accessibilityHelp(),
                       "Control Option Shift Command Return")
        XCTAssertEqual(try control("Start at Login", in: panel).accessibleControl.accessibilityValue() as? NSNumber,
                       NSNumber(value: LoginItemManager.shared.isEnabled))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        XCTAssertEqual(try control("What's New", in: panel).accessibleControl.accessibilityHelp(), "Version " + version)
    }

    func test_realEventsApplyDismissalBeforeKeysAndPassOtherWindowKeysThrough() throws {
        let (panel, _) = makePanel()
        let other = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
        defer { panel.close(); other.orderOut(nil) }
        panel.orderFront(nil)
        let about = try control("About Code FM", in: panel)
        var presses = 0
        panel.onShowAbout = { presses += 1 }
        XCTAssertTrue(panel.makeFirstResponder(about))
        let otherReturn = try keyEvent(36, window: other)
        XCTAssertEqual(MenuPanelPolicy.action(for: .keyDown, keyCode: 36, isPanelWindow: false, isStatusItem: false), .passThrough)
        XCTAssertTrue(panel.handleLocalEvent(otherReturn) === otherReturn)
        XCTAssertEqual(presses, 0)
        XCTAssertTrue(panel.isVisible)
        let escape = try keyEvent(53, window: panel)
        XCTAssertEqual(MenuPanelPolicy.action(for: .keyDown, keyCode: 53, isPanelWindow: true, isStatusItem: false), .dismissAndConsume)
        XCTAssertNil(panel.handleLocalEvent(escape))
        XCTAssertEqual(presses, 0)
        XCTAssertFalse(panel.isVisible)
        panel.orderFront(nil)
        XCTAssertTrue(panel.makeFirstResponder(about))
        XCTAssertNil(panel.handleLocalEvent(try keyEvent(36, window: panel)))
        XCTAssertEqual(presses, 1)
        XCTAssertFalse(panel.isVisible)
    }

    func test_realSliderEventsClampPersistOnceAndLeaveModifiedKeysNative() throws {
        let suite = "CodeFM.PanelKeys.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        settings.volume = 0.98
        let (panel, source) = makePanel(settings: settings)
        defer { panel.close() }
        panel.orderFront(nil)
        let slider = try XCTUnwrap(try control("Volume", in: panel) as? NSSlider)
        XCTAssertTrue(panel.makeFirstResponder(slider))
        let right = try keyEvent(124, window: panel)
        XCTAssertNil(panel.handleLocalEvent(right))
        XCTAssertEqual(settings.volume, 1)
        XCTAssertEqual(source.volume, 1)
        XCTAssertEqual(slider.accessibleControl.accessibilityValueDescription(), "100%")
        XCTAssertNil(panel.handleLocalEvent(try keyEvent(123, window: panel)))
        XCTAssertEqual(settings.volume, 0.95, accuracy: 0.001)
        XCTAssertNil(panel.handleLocalEvent(try keyEvent(115, window: panel)))
        XCTAssertEqual(settings.volume, 0)
        XCTAssertNil(panel.handleLocalEvent(try keyEvent(125, window: panel)))
        XCTAssertEqual(settings.volume, 0)
        XCTAssertNil(panel.handleLocalEvent(try keyEvent(119, window: panel)))
        XCTAssertEqual(settings.volume, 1)
        let modified = try keyEvent(123, window: panel, modifiers: [.control, .option])
        XCTAssertTrue(panel.handleLocalEvent(modified) === modified)
        XCTAssertEqual(settings.volume, 1)
    }

    func test_keyboardExecutionClampsVolumeAndPersistsExactlyOncePerKey() throws {
        let suite = "CodeFM.PanelKeyExecution.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        settings.volume = 0.98
        let (panel, source) = makePanel(settings: settings)
        defer { panel.close() }
        let slider = try XCTUnwrap(try control("Volume", in: panel) as? NSSlider)
        XCTAssertTrue(panel.makeFirstResponder(slider))
        source.volumeWrites = 0
        let cases: [(UInt16, Float, String)] = [
            (124, 1, "100%"), (123, 0.95, "95%"), (115, 0, "0%"),
            (125, 0, "0%"), (126, 0.05, "5%"), (119, 1, "100%")
        ]
        for (index, entry) in cases.enumerated() {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: true, keyCode: entry.0))
            XCTAssertTrue(panel.handlePanelKey(event))
            XCTAssertEqual(settings.volume, entry.1, accuracy: 0.001)
            XCTAssertEqual(source.volume, entry.1, accuracy: 0.001)
            XCTAssertEqual(source.volumeWrites, index + 1)
            XCTAssertEqual(slider.accessibleControl.accessibilityValueDescription(), entry.2)
        }
    }

    func test_returnRepeatIsConsumedWithoutTogglingAgainAndANewPressStillWorks() throws {
        let suite = "CodeFM.PanelReturnRepeat.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        let (panel, _) = makePanel(settings: settings)
        defer { panel.close() }
        let toggle = try control("Play at Start", in: panel)
        XCTAssertTrue(panel.makeFirstResponder(toggle))
        for (isRepeat, expected) in [(false, true), (true, true), (true, true), (false, false)] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: isRepeat, keyCode: 36))
            XCTAssertTrue(panel.handlePanelKey(event))
            XCTAssertEqual(settings.playAtStart, expected)
        }
    }

    func test_playbackAccessibilityPressAndActionRowsRemainSingleNativeActions() throws {
        _ = NSApplication.shared
        let card = NowPlayingCardView()
        var presses = 0
        card.onTogglePlayPause = { presses += 1 }
        for state: PlayerState in [.playing, .loading, .stopped, .offline] {
            card.apply(state: state)
            _ = card.playButton.accessibleControl.accessibilityPerformPress()
        }
        XCTAssertEqual(presses, 4)
        let row = MenuRow(icon: "info.circle.fill", label: "About Code FM")
        row.onClick = { presses += 1 }
        _ = row.button.accessibleControl.accessibilityPerformPress()
        XCTAssertEqual(presses, 5)
    }

    func test_menuTrackingEscapeIsNativeThenPanelEscapeDismisses() throws {
        let (panel, _) = makePanel()
        defer { panel.close() }
        panel.orderFront(nil)
        let menu = try XCTUnwrap((try control("Station", in: panel) as? NSPopUpButton)?.menu)
        let escape = try keyEvent(53, window: panel)
        panel.menuWillOpen(menu)
        XCTAssertTrue(panel.handleLocalEvent(escape) === escape)
        XCTAssertTrue(panel.isVisible)
        panel.menuDidClose(menu)
        XCTAssertNil(panel.handleLocalEvent(escape))
        XCTAssertFalse(panel.isVisible)
    }

    func test_performCloseUsesPanelDismissalAndValidatesVisibility() {
        let (panel, _) = makePanel()
        defer { panel.close() }
        let item = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        panel.orderFront(nil)
        XCTAssertTrue(panel.validateMenuItem(item))
        panel.performClose(nil)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.validateMenuItem(item))
    }

    private func keyEvent(_ key: UInt16, window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTSkipIf(window.windowNumber <= 0, "WindowServer registration unavailable; run outside worker sandbox")
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: key))
    }

    private func control(_ label: String, in panel: NSPanel) throws -> NSControl {
        try XCTUnwrap(descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSControl }
            .first { $0.accessibleControl.isAccessibilityElement() && $0.accessibleControl.accessibilityLabel() == label })
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func makePanel(settings: Settings = .shared) -> (LiquidGlassMenuPanel, AccessibilityStreamSource) {
        _ = NSApplication.shared
        let source = AccessibilityStreamSource()
        let station = CodeFM.Stream(
            id: "station", displayName: "Station", subgenre: .lofi,
            type: .directAudio(url: URL(string: "https://example.com/audio")!),
            attribution: Attribution(artist: "Artist", website: URL(string: "https://example.com")!),
            description: "Music", providerLabel: "Provider"
        )
        let player = StreamPlayer(initialStream: station, sourceFactory: { _ in source })
        return (LiquidGlassMenuPanel(streamPlayer: player, settings: settings), source)
    }
}

private final class AccessibilityStreamSource: StreamSource {
    var state: PlayerState = .offline
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1 { didSet { volumeWrites += 1 } }
    var volumeWrites = 0
    func play() {}
    func stop() {}
    func dispose() {}
}
