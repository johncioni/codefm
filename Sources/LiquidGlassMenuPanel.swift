import AppKit
import QuartzCore

final class LiquidGlassMenuPanel: NSPanel {
    private let streamPlayer: StreamPlayer

    private let nowPlayingCard = NowPlayingCardView()
    private let streamRow = MenuRow(icon: "music.note.list", label: "—", trail: .keyHint("▾"))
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

    init(streamPlayer: StreamPlayer) {
        self.streamPlayer = streamPlayer
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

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
        wireActions()
        syncState()
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidResignActive(_:)),
            name: NSApplication.didResignActiveNotification, object: NSApp
        )
    }

    deinit {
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
        root.layer?.backgroundColor = .clear

        let glassRect = NSRect(x: margin, y: margin, width: width - margin * 2, height: 0)

        // Frosted backdrop — system blur of whatever is behind the window
        let glassEffect = NSVisualEffectView(frame: glassRect)
        glassEffect.material = .popover
        glassEffect.blendingMode = .behindWindow
        glassEffect.state = .active
        glassEffect.wantsLayer = true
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
        wash.layer?.backgroundColor = NSColor(calibratedWhite: 0.97, alpha: 0.45).cgColor
        wash.layer?.cornerRadius = 14
        wash.layer?.cornerCurve = .continuous
        wash.autoresizingMask = [.width, .height]
        glassEffect.addSubview(wash)

        // Inner highlight (1px top inset)
        let topHighlight = NSView(frame: NSRect(x: 0, y: 0, width: glassEffect.bounds.width, height: 1))
        topHighlight.wantsLayer = true
        topHighlight.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.6).cgColor
        topHighlight.autoresizingMask = [.width]
        glassEffect.addSubview(topHighlight)

        // Stack content inside the glass with padding 8
        let pad: CGFloat = 8
        let stack = FlippedView(frame: NSRect(x: pad, y: pad, width: glassEffect.bounds.width - pad * 2, height: 0))
        stack.autoresizingMask = [.width]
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

        streamRow.onClick = { [weak self] in
            self?.presentStreamMenu()
        }

        volumeRow.onVolumeChanged = { [weak self] value in
            self?.streamPlayer.volume = value
            Settings.shared.volume = value
        }

        playAtStartToggle.onToggle = { _ in
            Settings.shared.playAtStart.toggle()
        }

        startAtLoginToggle.onToggle = { [weak self] _ in
            let newState = !LoginItemManager.shared.isEnabled
            LoginItemManager.shared.setEnabled(newState)
            // Re-sync the pill from the real SMAppService status — if register()
            // failed (e.g. user denied the prompt), the optimistic toggle would
            // otherwise lie about being on.
            self?.startAtLoginToggle.isOn = LoginItemManager.shared.isEnabled
        }

        enableHotkeyToggle.onToggle = { [weak self] _ in
            if !Settings.shared.globalHotkeyEnabled, Settings.shared.hotkey == nil {
                self?.enableHotkeyToggle.isOn = false
                self?.close()
                self?.onConfigureHotkey?(true)
                return
            }
            Settings.shared.globalHotkeyEnabled.toggle()
            self?.onHotkeyEnabledChanged?()
            // Re-sync the pill from settings in case the controller failed to
            // register the hotkey and flipped the setting back off.
            self?.enableHotkeyToggle.isOn = Settings.shared.globalHotkeyEnabled
        }

        configureHotkeyRow.onClick = { [weak self] in
            self?.close()
            self?.onConfigureHotkey?(false)
        }

        aboutRow.onClick = { [weak self] in
            self?.close()
            self?.onShowAbout?()
        }

        whatsNewRow.onClick = { [weak self] in
            self?.close()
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
        volumeRow.setValue(Settings.shared.volume)
        playAtStartToggle.isOn = Settings.shared.playAtStart
        startAtLoginToggle.isOn = LoginItemManager.shared.isEnabled
        enableHotkeyToggle.isOn = Settings.shared.globalHotkeyEnabled

        let desc = Settings.shared.hotkey?.displayName ?? "Not set"
        configureHotkeyRow.setTrail(.keyHint(desc))

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        whatsNewRow.setTrail(.pill(version))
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
        if isStreamOffline {
            streamRow.setLabel(name)
            streamRow.setTrailPill("Offline")
            streamRow.toolTip = "Stream temporarily unavailable — pick another"
        } else {
            streamRow.setLabel(name)
            streamRow.setTrailHint("▾")
            streamRow.toolTip = "Switch stream"
        }
    }

    private func presentStreamMenu() {
        let menu = NSMenu()
        let randomItem = NSMenuItem(
            title: "🎲  Random",
            action: #selector(handleRandomSelected(_:)),
            keyEquivalent: ""
        )
        randomItem.target = self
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
                    title: "    " + stream.displayName,
                    action: #selector(handleStreamSelected(_:)),
                    keyEquivalent: ""
                )
                item.target = self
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

        menu.popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: streamRow.bounds.height),
            in: streamRow
        )
    }

    @objc private func handleRandomSelected(_ sender: NSMenuItem) {
        onSelectRandom?()
    }

    @objc private func handleStreamSelected(_ sender: NSMenuItem) {
        guard let stream = sender.representedObject as? Stream else { return }
        onSelectStream?(stream)
    }

    @objc private func handleOpenLibrary(_ sender: NSMenuItem) {
        close()
        onOpenStreamLibrary?()
    }

    // MARK: - Show / close

    func show(below button: NSStatusBarButton) {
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

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            animator().alphaValue = 1
        }

        installEventMonitors()
    }

    override func close() {
        removeEventMonitors()
        super.close()
    }

    override func orderOut(_ sender: Any?) {
        removeEventMonitors()
        super.orderOut(sender)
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
        switch action {
        case .passThrough:
            return event
        case .dismiss:
            close()
            return event
        case .dismissAndConsume:
            close()
            return nil
        }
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
