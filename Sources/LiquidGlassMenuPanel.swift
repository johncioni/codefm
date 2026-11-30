import AppKit
import QuartzCore

final class LiquidGlassMenuPanel: NSPanel, NSMenuDelegate {
    enum OpeningOrigin { case mouse, accessibility }
    private let streamPlayer: StreamPlayer
    private let settings: Settings
    private let application: PanelApplication
    private let activationTimeout: TimeInterval

    private let nowPlayingCard = NowPlayingCardView()
    private let streamRow = StationRow()
    private let volumeRow = GlassVolumeRow()
    private let playAtStartToggle = ToggleRow(icon: "play.fill", label: "Play at Start")
    private let startAtLoginToggle = ToggleRow(icon: "arrow.right.to.line", label: "Start at Login")
    private let enableHotkeyToggle = ToggleRow(icon: "bolt.fill", label: "Enable Global Hotkey")
    private let configureHotkeyRow = MenuRow(icon: "key.fill", label: "Configure Hotkey", trail: .keyHint(""))
    private let aboutRow = MenuRow(icon: "info.circle.fill", label: "About Code FM")
    private let whatsNewRow = MenuRow(icon: "newspaper.fill", label: "What's New", trail: .pill(""))
    private let quitRow = MenuRow(icon: "power", label: "Quit", trail: .keyHint("⌘Q"))

    private var eventMonitorGlobal: Any?
    private var eventMonitorLocal: Any?
    private var statusItemScreenFrame: NSRect = .zero
    private weak var pendingOpeningButton: NSStatusBarButton?
    private var pendingOpeningID: UUID?
    private var activationFallback: DispatchWorkItem?
    private var activatedApplicationForPanel = false
    private var openingAnotherWindow = false
    private var isTrackingMenu = false

    var allStreams: [Stream] = [] {
        didSet { refreshStreamLabel() }
    }
    var currentStreamId: String = "" {
        didSet { refreshStreamLabel() }
    }
    var onSelectStream: ((Stream) -> Void)?
    var onSelectRandom: (() -> Void)?
    var onOpenStreamLibrary: (() -> Void)?

    var onShowAbout: (() -> Void)?
    var onShowWhatsNew: (() -> Void)?
    var onConfigureHotkey: ((Bool) -> Void)?  // true only for the enable toggle's first recording
    var onHotkeyEnabledChanged: (() -> Void)?

    // Panel geometry
    private static let panelWidth: CGFloat = 320
    private static let glassMargin: CGFloat = 8

    init(streamPlayer: StreamPlayer, settings: Settings = .shared,
         application: PanelApplication = PanelApplication(), activationTimeout: TimeInterval = 0.5) {
        self.application = application
        self.activationTimeout = activationTimeout
        self.settings = settings
        self.streamPlayer = streamPlayer
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        title = "Code FM controls"
        isFloatingPanel = true
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .utilityWindow

        buildContent()
        configureKeyLoop()
        streamRow.chooser.menu?.delegate = self
        quitRow.button.accessibleControl.setAccessibilityLabel("Quit Code FM")
        wireActions()
        syncState()
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidResignActive(_:)),
            name: NSApplication.didResignActiveNotification, object: NSApp
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidBecomeActive(_:)),
            name: NSApplication.didBecomeActiveNotification, object: NSApp
        )
    }

    deinit {
        activationFallback?.cancel()
        NotificationCenter.default.removeObserver(self)
        removeEventMonitors()
    }

    // MARK: - Layout

    private func buildContent() {
        let width = Self.panelWidth
        let margin = Self.glassMargin

        // Outer shadow-bearing container is the panel itself (hasShadow = true on NSPanel).
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 420))
        root.wantsLayer = true
        root.excludeFromAccessibility()
        root.layer?.backgroundColor = .clear

        let glassRect = NSRect(x: margin, y: margin, width: width - margin * 2, height: 0)

        // Frosted backdrop — system blur of whatever is behind the window
        let glassEffect = NSVisualEffectView(frame: glassRect)
        glassEffect.material = .popover
        glassEffect.blendingMode = .behindWindow
        glassEffect.state = .active
        glassEffect.wantsLayer = true
        glassEffect.excludeFromAccessibility()
        glassEffect.layer?.cornerRadius = 14
        glassEffect.layer?.cornerCurve = .continuous
        glassEffect.layer?.borderWidth = 0.5
        glassEffect.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        glassEffect.layer?.masksToBounds = true
        glassEffect.autoresizingMask = [.width]
        root.addSubview(glassEffect)

        // Faint white wash on top of the system blur to bias it lighter (matches the design's rgba(245,245,250,0.78))
        let wash = NSView(frame: glassEffect.bounds)
        wash.wantsLayer = true
        wash.excludeFromAccessibility()
        wash.layer?.backgroundColor = NSColor(calibratedWhite: 0.97, alpha: 0.45).cgColor
        wash.layer?.cornerRadius = 14
        wash.layer?.cornerCurve = .continuous
        wash.autoresizingMask = [.width, .height]
        glassEffect.addSubview(wash)

        // Inner highlight (1px top inset)
        let topHighlight = NSView(frame: NSRect(x: 0, y: 0, width: glassEffect.bounds.width, height: 1))
        topHighlight.wantsLayer = true
        topHighlight.excludeFromAccessibility()
        topHighlight.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.6).cgColor
        topHighlight.autoresizingMask = [.width]
        glassEffect.addSubview(topHighlight)

        // Stack content inside the glass with padding 8
        let pad: CGFloat = 8
        let stack = FlippedView(frame: NSRect(x: pad, y: pad, width: glassEffect.bounds.width - pad * 2, height: 0))
        stack.autoresizingMask = [.width]
        stack.excludeFromAccessibility()
        glassEffect.addSubview(stack)

        var cursor: CGFloat = 0
        let gap: CGFloat = 6

        // Now Playing card
        nowPlayingCard.frame = NSRect(x: 0, y: cursor, width: stack.bounds.width, height: 60)
        nowPlayingCard.autoresizingMask = [.width]
        stack.addSubview(nowPlayingCard)
        cursor += nowPlayingCard.frame.height + gap

        // Stream row (current stream + dropdown chevron)
        let streamGroup = GroupContainer()
        streamGroup.set(rows: [streamRow])
        streamGroup.frame = NSRect(x: 0, y: cursor, width: stack.bounds.width, height: streamGroup.fittingHeight)
        streamGroup.autoresizingMask = [.width]
        stack.addSubview(streamGroup)
        cursor += streamGroup.frame.height + gap

        // Volume row
        volumeRow.frame = NSRect(x: 0, y: cursor, width: stack.bounds.width, height: 34)
        volumeRow.autoresizingMask = [.width]
        stack.addSubview(volumeRow)
        cursor += volumeRow.frame.height + gap

        // Settings group
        let settings = GroupContainer()
        let toggles: [NSView] = [
            playAtStartToggle, startAtLoginToggle, enableHotkeyToggle, configureHotkeyRow
        ]
        settings.set(rows: toggles)
        settings.frame = NSRect(x: 0, y: cursor, width: stack.bounds.width, height: settings.fittingHeight)
        settings.autoresizingMask = [.width]
        stack.addSubview(settings)
        cursor += settings.frame.height + gap

        // About / What's New group
        let aboutGroup = GroupContainer()
        aboutGroup.set(rows: [aboutRow, whatsNewRow])
        aboutGroup.frame = NSRect(x: 0, y: cursor, width: stack.bounds.width, height: aboutGroup.fittingHeight)
        aboutGroup.autoresizingMask = [.width]
        stack.addSubview(aboutGroup)
        cursor += aboutGroup.frame.height + gap

        // Quit row — standalone "flat" panel
        let quitContainer = GroupContainer()
        quitContainer.set(rows: [quitRow])
        quitContainer.frame = NSRect(x: 0, y: cursor, width: stack.bounds.width, height: quitContainer.fittingHeight)
        quitContainer.autoresizingMask = [.width]
        stack.addSubview(quitContainer)
        cursor += quitContainer.frame.height

        // Finalize sizes
        stack.frame.size.height = cursor
        let glassHeight = cursor + pad * 2
        glassEffect.frame = NSRect(x: margin, y: margin, width: glassEffect.bounds.width, height: glassHeight)
        let panelHeight = glassHeight + margin * 2
        root.frame.size.height = panelHeight
        setContentSize(NSSize(width: width, height: panelHeight))

        contentView = root
    }

    private func wireActions() {
        nowPlayingCard.onTogglePlayPause = { [weak self] in
            self?.streamPlayer.togglePlayback()
        }

        volumeRow.onVolumeChanged = { [weak self] value in
            self?.streamPlayer.volume = value
            self?.settings.volume = value
        }

        playAtStartToggle.onToggle = { [weak self] _ in
            guard let self else { return }
            self.settings.playAtStart.toggle()
            self.playAtStartToggle.isOn = self.settings.playAtStart
        }

        startAtLoginToggle.onToggle = { [weak self] _ in
            let newState = !LoginItemManager.shared.isEnabled
            LoginItemManager.shared.setEnabled(newState)
            // Re-sync the switch from the real SMAppService status — if register()
            // failed (e.g. user denied the prompt), the optimistic toggle would
            // otherwise lie about being on.
            self?.startAtLoginToggle.isOn = LoginItemManager.shared.isEnabled
        }

        enableHotkeyToggle.onToggle = { [weak self] _ in
            guard let self else { return }
            if !self.settings.globalHotkeyEnabled, self.settings.hotkey == nil {
                self.enableHotkeyToggle.isOn = false
                self.closeForWindowTransition()
                self.onConfigureHotkey?(true)
                return
            }
            self.settings.globalHotkeyEnabled.toggle()
            self.onHotkeyEnabledChanged?()
            // Re-sync the switch from settings in case the controller failed to
            // register the hotkey and flipped the setting back off.
            self.enableHotkeyToggle.isOn = self.settings.globalHotkeyEnabled
        }

        configureHotkeyRow.onClick = { [weak self] in
            self?.closeForWindowTransition()
            self?.onConfigureHotkey?(false)
        }

        aboutRow.onClick = { [weak self] in
            self?.closeForWindowTransition()
            self?.onShowAbout?()
        }

        whatsNewRow.onClick = { [weak self] in
            self?.closeForWindowTransition()
            self?.onShowWhatsNew?()
        }

        quitRow.onClick = {
            NSApp.terminate(nil)
        }
    }

    // MARK: - State sync

    func syncState() {
        nowPlayingCard.apply(state: streamPlayer.state)
        isStreamOffline = MenuPanelPolicy.isOffline(streamPlayer.state)
        refreshStreamLabel()
        volumeRow.setValue(settings.volume)
        playAtStartToggle.isOn = settings.playAtStart
        startAtLoginToggle.isOn = LoginItemManager.shared.isEnabled
        enableHotkeyToggle.isOn = settings.globalHotkeyEnabled

        let desc = settings.hotkey?.displayName ?? "Not set"
        configureHotkeyRow.setTrail(.keyHint(desc))
        configureHotkeyRow.button.accessibleControl.setAccessibilityHelp(settings.hotkey?.spokenName ?? "Not set")

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        whatsNewRow.setTrail(.pill(version))
        whatsNewRow.button.accessibleControl.setAccessibilityHelp("Version " + version)
    }

    func updatePlayerState(_ state: PlayerState) {
        nowPlayingCard.apply(state: state)
        let nowOffline = MenuPanelPolicy.isOffline(state)
        if nowOffline != isStreamOffline {
            isStreamOffline = nowOffline
            refreshStreamLabel()
        }
    }

    // MARK: - Stream submenu

    private var isStreamOffline = false

    func refreshStreamLabel() {
        let name = allStreams.first(where: { $0.id == currentStreamId })?.displayName
            ?? streamPlayer.currentStream.displayName
        streamRow.setStation(name, offline: isStreamOffline)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === streamRow.chooser.menu else { return }
        let title = streamRow.chooser.title
        menu.removeAllItems()
        // A pull-down's first item supplies its title and is not a selectable station.
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let randomItem = NSMenuItem(
            title: "🎲  Random",
            action: #selector(handleRandomSelected(_:)),
            keyEquivalent: ""
        )
        randomItem.target = self
        randomItem.setAccessibilityLabel("Random station")
        menu.addItem(randomItem)
        menu.addItem(NSMenuItem.separator())

        let grouped = Dictionary(grouping: allStreams, by: \.subgenre)
        let order: [Subgenre] = [.lofi, .jazzhop, .synthwave, .ambient, .brand, .other]
        for genre in order {
            guard let group = grouped[genre], !group.isEmpty else { continue }
            let header = NSMenuItem()
            header.title = genre.displayName
            header.isEnabled = false
            menu.addItem(header)
            for stream in group.sorted(by: { $0.displayName < $1.displayName }) {
                let item = NSMenuItem(
                    title: stream.displayName,
                    action: #selector(handleStreamSelected(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.indentationLevel = 1
                item.representedObject = stream
                if stream.id == currentStreamId { item.state = .on }
                menu.addItem(item)
            }
        }

        menu.addItem(NSMenuItem.separator())
        let openLib = NSMenuItem(
            title: "Open Stream Library…",
            action: #selector(handleOpenLibrary(_:)),
            keyEquivalent: ""
        )
        openLib.target = self
        menu.addItem(openLib)

        refreshStreamLabel()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isTrackingMenu = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isTrackingMenu = false
        if isVisible { makeFirstResponder(streamRow.chooser) }
    }

    @objc private func handleRandomSelected(_ sender: NSMenuItem) {
        onSelectRandom?()
    }

    @objc private func handleStreamSelected(_ sender: NSMenuItem) {
        guard let stream = sender.representedObject as? Stream else { return }
        onSelectStream?(stream)
    }

    @objc private func handleOpenLibrary(_ sender: NSMenuItem) {
        closeForWindowTransition()
        onOpenStreamLibrary?()
    }

    // MARK: - Show / close

    func show(below button: NSStatusBarButton, origin: OpeningOrigin) {
        if isVisible {
            // Repeated accessibility opening must not restart animation or move focus.
            makeKeyAndOrderFront(nil)
            return
        }
        if origin == .accessibility {
            if pendingOpeningID != nil {
                if application.isActive() { finishPendingOpening(activated: true) }
                return
            }
            if !application.isActive() {
                let requestID = UUID()
                pendingOpeningID = requestID
                pendingOpeningButton = button
                let fallback = DispatchWorkItem { [weak self] in
                    guard let self, self.pendingOpeningID == requestID else { return }
                    self.finishPendingOpening(activated: self.application.isActive())
                }
                activationFallback = fallback
                application.schedule(activationTimeout, fallback)
                application.activate()
                if application.isActive() { finishPendingOpening(activated: true) }
                return
            }
        }
        clearPendingOpening()
        showActivated(below: button, origin: origin)
    }

    @objc private func applicationDidBecomeActive(_ notification: Notification) {
        guard application.isActive() else { return }
        finishPendingOpening(activated: true)
    }

    private func finishPendingOpening(activated: Bool) {
        guard pendingOpeningID != nil else { return }
        let button = pendingOpeningButton
        clearPendingOpening()
        guard let button else { return }
        activatedApplicationForPanel = activated
        // On timeout the same keyboard-focus path opens without another activation request.
        showActivated(below: button, origin: .accessibility)
    }

    private func clearPendingOpening() {
        pendingOpeningID = nil
        pendingOpeningButton = nil
        activationFallback?.cancel()
        activationFallback = nil
    }

    private func showActivated(below button: NSStatusBarButton, origin openingOrigin: OpeningOrigin) {
        guard let buttonFrame = button.window?.frame else { return }
        statusItemScreenFrame = buttonFrame

        syncState()

        let width = frame.width
        let height = frame.height

        // Native menubar dropdowns sit flush against the menubar (no gap) with the
        // menu's left edge under the icon, extending rightward. If that would bleed
        // past the right edge of the screen, flip so the menu's right edge aligns
        // with the icon's right edge and the menu extends leftward instead.
        let screen = NSScreen.screens.first(where: { $0.frame.contains(buttonFrame.origin) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let edgePadding: CGFloat = 6

        var originX = buttonFrame.minX
        if originX + width > visible.maxX - edgePadding {
            originX = buttonFrame.maxX - width
        }
        originX = max(visible.minX + edgePadding, min(originX, visible.maxX - width - edgePadding))

        // Anchor the top of the panel to the bottom of the menu bar (the top of the
        // visible frame) — this keeps the panel flush even when the status item's
        // window extends a few points below the menu bar.
        var origin = NSPoint(x: originX, y: visible.maxY - height)
        if origin.y < visible.minY + 4 {
            origin.y = visible.minY + 4
        }

        setFrameOrigin(origin)
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        makeFirstResponder(openingOrigin == .accessibility ? nowPlayingCard.playButton : nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            animator().alphaValue = 1
        }

        installEventMonitors()
    }

    func closeForWindowTransition() {
        openingAnotherWindow = true
        close()
    }

    override func close() {
        let shouldHide = prepareToDismiss()
        super.close()
        if shouldHide { application.hide() }
    }

    override func orderOut(_ sender: Any?) {
        let shouldHide = prepareToDismiss()
        super.orderOut(sender)
        if shouldHide { application.hide() }
    }

    private func prepareToDismiss() -> Bool {
        clearPendingOpening()
        removeEventMonitors()
        let hasVisibleWindows = NSApp.windows.contains {
            $0 !== self && $0.isVisible && $0.canBecomeKey
        }
        let shouldHide = PanelDismissalPolicy.shouldHideApplication(
            activatedForPanel: activatedApplicationForPanel, hasVisibleWindows: hasVisibleWindows,
            openingAnotherWindow: openingAnotherWindow
        )
        // Clear before calling AppKit, which can reenter through orderOut/resignKey.
        activatedApplicationForPanel = false
        openingAnotherWindow = false
        return shouldHide
    }

    override func performClose(_ sender: Any?) {
        close()
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(performClose(_:)) { return isVisible }
        return super.validateMenuItem(menuItem)
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { close() }
    }

    @objc private func applicationDidResignActive(_ notification: Notification) {
        close()
    }

    private func installEventMonitors() {
        removeEventMonitors()
        let mouseDownEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        eventMonitorGlobal = NSEvent.addGlobalMonitorForEvents(matching: mouseDownEvents) { [weak self] event in
            guard let self else { return }
            self.handleGlobalEvent(
                event, mouseLocation: NSEvent.mouseLocation, statusItemFrame: self.statusItemScreenFrame
            )
        }
        eventMonitorLocal = NSEvent.addLocalMonitorForEvents(matching: mouseDownEvents.union(.keyDown)) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalEvent(event)
        }
    }

    func handleGlobalEvent(_ event: NSEvent, mouseLocation: NSPoint, statusItemFrame: NSRect) {
        // The status item's own click handler toggles the panel.
        let action = MenuPanelPolicy.action(
            for: event.type, isPanelWindow: false,
            isStatusItem: statusItemFrame.contains(mouseLocation)
        )
        if action == .dismiss { close() }
    }

    func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        let action = MenuPanelPolicy.action(
            for: event.type, keyCode: event.type == .keyDown ? event.keyCode : 0,
            isPanelWindow: event.window === self,
            isStatusItem: statusItemScreenFrame.contains(NSEvent.mouseLocation)
        )
        // AppKit owns the chooser's tracking loop, including the first Escape.
        if isTrackingMenu { return event }
        switch action {
        case .passThrough:
            guard event.type == .keyDown, event.window === self else { return event }
            return handlePanelKey(event) ? nil : event
        case .dismiss:
            close()
            return event
        case .dismissAndConsume:
            close()
            return nil
        }
    }

    private var keyboardControls: [NSControl] {
        [nowPlayingCard.playButton, streamRow.chooser, volumeRow.slider,
         playAtStartToggle.toggle, startAtLoginToggle.toggle, enableHotkeyToggle.toggle,
         configureHotkeyRow.button, aboutRow.button, whatsNewRow.button, quitRow.button]
    }

    private func configureKeyLoop() {
        autorecalculatesKeyViewLoop = false
        // Seed AppKit's first-display loop discovery; show still requests focus explicitly.
        initialFirstResponder = nowPlayingCard.playButton
        let controls = keyboardControls
        for index in controls.indices {
            controls[index].nextKeyView = controls[(index + 1) % controls.count]
        }
    }

    @discardableResult
    func handlePanelKey(_ event: NSEvent) -> Bool {
        guard let control = firstResponder as? NSControl, control.isEnabled else { return false }
        let kind: PanelKeyboardAction.Control
        if control === streamRow.chooser { kind = .chooser }
        else if control === volumeRow.slider { kind = .slider }
        else if control is NSSwitch { kind = .toggle }
        else if control is NSButton { kind = .button }
        else { kind = .none }
        let action = PanelKeyboardAction.decide(
            control: kind, key: event.keyCode, modifiers: event.modifierFlags, isARepeat: event.isARepeat
        )
        switch action {
        case .passThrough: return false
        case .consume: return true
        case .press: control.performClick(nil)
        case .openMenu: streamRow.chooser.performClick(nil)
        case .adjustVolume(let delta): volumeRow.changeValue(to: volumeRow.slider.doubleValue + delta)
        case .setVolume(let value): volumeRow.changeValue(to: value)
        }
        return true
    }

    private func removeEventMonitors() {
        if let m = eventMonitorGlobal {
            NSEvent.removeMonitor(m)
            eventMonitorGlobal = nil
        }
        if let m = eventMonitorLocal {
            NSEvent.removeMonitor(m)
            eventMonitorLocal = nil
        }
    }

    override var canBecomeKey: Bool { true }
}
