import AppKit

final class StatusBarController: NSObject {
    var onStationOffline: (() -> Void)?
    private let statusItem: NSStatusItem
    private let streamPlayer: StreamPlayer
    private var catalog: StreamCatalog
    private var isLaunchStreamProvisional: Bool

    private var aboutWindow: AboutWindow?
    private var whatsNewWindow: WhatsNewWindow?
    private var settingsWindowController: SettingsWindow?
    private var spinnerView: NSProgressIndicator?
    private(set) var liquidGlassPanel: LiquidGlassMenuPanel?
    private let panelApplication: PanelApplication
    private var statusMouseMonitor: Any?
    private lazy var mouseAdapter = StatusItemMouseAdapter { [weak self] action in
        switch action {
        case .togglePlayback: self?.streamPlayer.togglePlayback()
        case .togglePanel: self?.showLiquidGlassPanel(origin: .mouse)
        case .ignore: break
        }
    }
    private lazy var hotkeyRegistration = HotkeyRegistration(
        settings: .shared,
        register: { [weak self] shortcut in
            HotkeyManager.shared.register(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
                self?.streamPlayer.togglePlayback()
            }
        },
        unregister: { HotkeyManager.shared.unregister() }
    )

    init(streamPlayer: StreamPlayer, catalog: StreamCatalog, isLaunchStreamProvisional: Bool,
         statusItem: NSStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength),
         panelApplication: PanelApplication = PanelApplication()) {
        self.panelApplication = panelApplication
        self.streamPlayer = streamPlayer
        self.catalog = catalog
        self.isLaunchStreamProvisional = isLaunchStreamProvisional
        self.statusItem = statusItem

        super.init()

        setupButton()

        streamPlayer.onStateChange = { [weak self] state in
            guard let self else { return }
            self.updateIcon(for: state)
            self.liquidGlassPanel?.updatePlayerState(state)
            switch state {
            case .offline:
                StreamHealthMonitor.shared.markUnavailable(streamPlayer.currentStream.id)
                self.onStationOffline?()
            case .playing:
                self.isLaunchStreamProvisional = false
                StreamHealthMonitor.shared.markAvailable(streamPlayer.currentStream.id)
            case .loading, .stopped: break
            }
        }

        streamPlayer.onCurrentStreamChange = { [weak self] stream in
            self?.liquidGlassPanel?.currentStreamId = stream.id
            // A new source starts without reporting its state.
            self?.liquidGlassPanel?.updatePlayerState(streamPlayer.state)
            self?.updateIcon(for: streamPlayer.state)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStreamHealthChanged),
            name: .codeFMStreamHealthChanged,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenSettingsLibrary),
            name: .codeFMOpenSettingsLibrary,
            object: nil
        )

        updateIcon(for: streamPlayer.state)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let statusMouseMonitor { NSEvent.removeMonitor(statusMouseMonitor) }
    }

    @objc private func handleOpenSettingsLibrary() {
        openSettingsWindow(section: .library)
    }

    @objc private func handleStreamHealthChanged() {
        liquidGlassPanel?.allStreams = StreamHealthMonitor.shared.available(in: catalog.streams)
        guard let replacement = RandomLaunchPolicy.replacement(
            in: catalog,
            currentStreamId: streamPlayer.currentStream.id,
            unavailableIds: StreamHealthMonitor.shared.unavailableIds,
            noAnswerIds: StreamHealthMonitor.shared.noAnswerIds,
            isProvisional: isLaunchStreamProvisional
        ) else { return }

        // Keep the app's play request through a failure (a failed direct-audio
        // item also reports stopped), but not after the player paused itself.
        let autoplay = streamPlayer.wantsPlayback
        streamPlayer.load(stream: replacement, autoplay: autoplay)
        if !autoplay {
            streamPlayer.prefetch()
            liquidGlassPanel?.updatePlayerState(streamPlayer.state)
        }
    }

    func applyUpdatedCatalog(_ updated: StreamCatalog, trigger: CatalogRefreshTrigger) {
        self.catalog = updated
        liquidGlassPanel?.allStreams = StreamHealthMonitor.shared.available(in: updated.streams)
        settingsWindowController?.updateCatalog(updated)
        // If the current stream is gone after a remote refresh, swap to the resolved
        // default. Preserve a provisional stream's play request unless the player
        // paused itself; otherwise resume only if the previous stream was loading
        // or playing.
        // Background refreshes never start an Offline station; launch and the
        // immediate Offline-triggered refresh retain the existing autoplay rules.
        // If the current stream is still there, apply its refreshed entry.
        if !updated.streams.contains(streamPlayer.currentStream) {
            let healthyRandom = Settings.shared.defaultStreamId == DefaultStreamResolver.randomSentinel
                ? RandomPicker.pick(from: updated, excluding: StreamHealthMonitor.shared.unavailableIds)
                : nil
            let newDefault = healthyRandom ?? DefaultStreamResolver.resolve(
                catalog: updated,
                userDefaultId: Settings.shared.defaultStreamId
            )
            let autoplay = RemovedStreamAutoplay.decide(
                isProvisional: isLaunchStreamProvisional,
                wantsPlayback: streamPlayer.wantsPlayback,
                state: streamPlayer.state,
                trigger: trigger
            )
            streamPlayer.load(stream: newDefault, autoplay: autoplay)
            if isLaunchStreamProvisional && !autoplay {
                streamPlayer.prefetch()
                liquidGlassPanel?.updatePlayerState(streamPlayer.state)
            }
        } else if let refreshed = updated.stream(withId: streamPlayer.currentStream.id) {
            streamPlayer.refresh(with: refreshed,
                                 allowAutoplay: trigger.allowsOfflineAutoplay || streamPlayer.state != .offline)
            liquidGlassPanel?.updatePlayerState(streamPlayer.state)
        }
    }

    private func setupButton() {
        guard let button = statusItem.button else { return }
        button.action = #selector(showControls)
        button.target = self
        button.setAccessibilityLabel("Code FM")
        button.accessibleControl.setAccessibilityLabel("Code FM")
        let actions = [
            NSAccessibilityCustomAction(name: "Show Code FM controls") { [weak self] in
                guard let self else { return false }
                self.showControls()
                return true
            }
        ]
        button.setAccessibilityCustomActions(actions)
        // AppKit can expose the cell as the unignored status-button element.
        button.accessibleControl.setAccessibilityCustomActions(actions)
        // Consume mouse activation before the native button sends its action;
        // performClick, keyboard activation and accessibility press stay native.
        let events: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp
        ]
        statusMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self, weak button] event in
            guard let self, let button else { return event }
            return self.handleStatusMouseEvent(event, button: button)
        }
    }

    func handleStatusMouseEvent(_ event: NSEvent, button: NSStatusBarButton) -> NSEvent? {
        let isInside = button.window != nil && event.window === button.window
            && button.bounds.contains(button.convert(event.locationInWindow, from: nil))
        let consumed = mouseAdapter.handle(event, isInside: isInside)
        button.highlight(mouseAdapter.isPressed)
        return consumed ? nil : event
    }

    private func showLiquidGlassPanel(origin: LiquidGlassMenuPanel.OpeningOrigin) {
        guard let button = statusItem.button else { return }

        if liquidGlassPanel == nil {
            let panel = LiquidGlassMenuPanel(streamPlayer: streamPlayer, application: panelApplication)
            panel.allStreams = StreamHealthMonitor.shared.available(in: catalog.streams)
            panel.currentStreamId = streamPlayer.currentStream.id
            panel.onSelectStream = { [weak self] stream in
                guard let self else { return }
                self.isLaunchStreamProvisional = false
                self.streamPlayer.load(stream: stream, autoplay: true)
            }
            panel.onSelectRandom = { [weak self] in
                guard let self else { return }
                self.isLaunchStreamProvisional = false
                let healthy = StreamHealthMonitor.shared.available(in: self.catalog.streams)
                let pool = healthy.isEmpty ? self.catalog.streams : healthy
                let stream = pool.randomElement() ?? self.catalog.streams[0]
                self.streamPlayer.load(stream: stream, autoplay: true)
            }
            panel.onOpenStreamLibrary = { [weak self] in
                self?.openStreamLibrary()
            }
            panel.onShowAbout = { [weak self] in self?.showAbout() }
            panel.onShowWhatsNew = { [weak self] in self?.showWhatsNew() }
            panel.onConfigureHotkey = { [weak self] enable in self?.configureHotkey(enablingHotkey: enable) }
            panel.onHotkeyEnabledChanged = { [weak self] in
                guard let self else { return }
                self.hotkeyRegistration.setEnabled(Settings.shared.globalHotkeyEnabled)
            }
            liquidGlassPanel = panel
        }

        // The panel's global event monitor ignores clicks on the status item, so the
        // panel stays open if the user clicks elsewhere on the icon — this toggle is
        // what closes it on a subsequent icon click.
        if origin == .mouse, let panel = liquidGlassPanel, panel.isVisible {
            panel.close()
            return
        }

        liquidGlassPanel?.show(below: button, origin: origin)
    }

    // MARK: - Actions

    @objc func showControls() {
        showLiquidGlassPanel(origin: .accessibility)
    }

    private func configureHotkey(enablingHotkey: Bool) {
        openSettingsWindow(section: .general)
        settingsWindowController?.recordHotkeyIfNeeded(enablingHotkey: enablingHotkey)
    }

    private func openStreamLibrary() {
        openSettingsWindow(section: .library)
    }

    func openSettingsWindow(section: SettingsSection) {
        liquidGlassPanel?.closeForWindowTransition()
        if settingsWindowController == nil {
            let win = SettingsWindow(catalog: catalog, settings: .shared,
                                     hotkeyRegistration: hotkeyRegistration)
            win.onPlayStream = { [weak self] stream in
                guard let self else { return }
                self.isLaunchStreamProvisional = false
                self.streamPlayer.load(stream: stream, autoplay: true)
            }
            settingsWindowController = win
        }
        activateApp()
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.scroll(to: section)
    }

    @objc private func showAbout() {
        liquidGlassPanel?.closeForWindowTransition()
        if aboutWindow == nil { aboutWindow = AboutWindow() }
        activateApp()
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showWhatsNew() {
        liquidGlassPanel?.closeForWindowTransition()
        if whatsNewWindow == nil { whatsNewWindow = WhatsNewWindow() }
        activateApp()
        whatsNewWindow?.makeKeyAndOrderFront(nil)
    }

    private func activateApp() {
        // Always pass ignoringOtherApps: true — for an LSUIElement (menubar-only)
        // app, the macOS 14+ flagless NSApp.activate() often refuses to bring our
        // window forward over another regular app, leaving the window behind.
        NSApp.activate(ignoringOtherApps: true)
    }

    @discardableResult
    func registerCurrentHotkey() -> Bool {
        hotkeyRegistration.setEnabled(true)
    }

    // MARK: - Icon

    private func updateIcon(for state: PlayerState) {
        guard let button = statusItem.button else { return }

        // Reset opacity unconditionally — otherwise transitioning from .offline
        // (alpha 0.3) straight to .loading would render the spinner at 30% opacity.
        button.alphaValue = state.opacity

        let label = state.accessibilityLabel(streamName: streamPlayer.currentStream.displayName)
        if button.accessibilityValue() as? String != state.panelStatus {
            button.setAccessibilityValue(state.panelStatus)
            button.accessibleControl.setAccessibilityValue(state.panelStatus)
            NSAccessibility.post(element: button.accessibleControl, notification: .valueChanged)
        }

        if state == .loading {
            showSpinner(in: button)
        } else {
            hideSpinner()
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            let image = NSImage(
                systemSymbolName: state.symbolName,
                accessibilityDescription: label
            )?.withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
        }

        button.toolTip = label
    }

    private func showSpinner(in button: NSStatusBarButton) {
        button.image = nil

        if spinnerView == nil {
            spinnerView = Self.makeSpinnerView(in: button.bounds)
        }
        guard let spinner = spinnerView else { return }
        if spinner.superview !== button {
            button.addSubview(spinner)
        }
        spinner.isHidden = false
        spinner.startAnimation(nil)
    }

    private func hideSpinner() {
        spinnerView?.stopAnimation(nil)
        spinnerView?.isHidden = true
    }

    private static func makeSpinnerView(in bounds: NSRect) -> NSProgressIndicator {
        let spinner = NSProgressIndicator(frame: .zero)
        spinner.excludeFromAccessibility()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.sizeToFit()
        spinner.setFrameOrigin(NSPoint(
            x: bounds.midX - spinner.frame.width / 2,
            y: bounds.midY - spinner.frame.height / 2
        ))
        spinner.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        return spinner
    }
}

/// Whether the station that replaces one a catalog refresh removed should
/// play. The provisional launch pick keeps the app's play request unless
/// the player paused itself; an established station carries over only an
/// active attempt (loading or playing), so one that failed is replaced
/// silently.
enum RemovedStreamAutoplay {
    static func decide(isProvisional: Bool, wantsPlayback: Bool, state: PlayerState,
                       trigger: CatalogRefreshTrigger = .launch) -> Bool {
        guard state != .offline || trigger.allowsOfflineAutoplay else { return false }
        return isProvisional ? wantsPlayback : (state == .loading || state == .playing)
    }
}
