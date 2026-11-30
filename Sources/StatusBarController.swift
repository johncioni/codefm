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
    private var spinnerView: NSView?
    private var liquidGlassPanel: LiquidGlassMenuPanel?

    init(streamPlayer: StreamPlayer, catalog: StreamCatalog, isLaunchStreamProvisional: Bool,
         statusItem: NSStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)) {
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
            selector: #selector(handleHotkeyConfigChanged),
            name: .codeFMHotkeyConfigChanged,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenSettingsLibrary),
            name: .codeFMOpenSettingsLibrary,
            object: nil
        )

        updateIcon(for: .stopped)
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

    @objc private func handleHotkeyConfigChanged() {
        if Settings.shared.globalHotkeyEnabled {
            registerCurrentHotkey()
        } else {
            HotkeyManager.shared.unregister()
        }
        liquidGlassPanel?.syncState()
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
        button.action = #selector(handleClick)
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func showLiquidGlassPanel() {
        guard let button = statusItem.button else { return }

        if liquidGlassPanel == nil {
            let panel = LiquidGlassMenuPanel(streamPlayer: streamPlayer)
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
            panel.onConfigureHotkey = { [weak self] in self?.configureHotkey() }
            panel.onHotkeyEnabledChanged = { [weak self] in
                guard let self else { return }
                if Settings.shared.globalHotkeyEnabled {
                    self.registerCurrentHotkey()
                } else {
                    HotkeyManager.shared.unregister()
                }
            }
            liquidGlassPanel = panel
        }

        // The panel's global event monitor ignores clicks on the status item, so the
        // panel stays open if the user clicks elsewhere on the icon — this toggle is
        // what closes it on a subsequent icon click.
        if let panel = liquidGlassPanel, panel.isVisible {
            panel.close()
            return
        }

        liquidGlassPanel?.show(below: button)
    }

    // MARK: - Actions

    @objc private func handleClick() {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .rightMouseUp {
            showLiquidGlassPanel()
        } else {
            streamPlayer.togglePlayback()
        }
    }

    @objc private func configureHotkey() {
        openSettingsWindow(section: .general)
    }

    private func openStreamLibrary() {
        openSettingsWindow(section: .library)
    }

    func openSettingsWindow(section: SettingsSection) {
        if settingsWindowController == nil {
            let win = SettingsWindow(catalog: catalog, settings: .shared, player: streamPlayer)
            win.onPlayStream = { [weak self] stream in
                guard let self else { return }
                self.isLaunchStreamProvisional = false
                self.streamPlayer.load(stream: stream, autoplay: true)
            }
            win.onSetDefaultStream = { _ in /* persisted by the window directly */ }
            settingsWindowController = win
        }
        settingsWindowController?.scroll(to: section)
        activateApp()
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func showAbout() {
        if aboutWindow == nil { aboutWindow = AboutWindow() }
        activateApp()
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showWhatsNew() {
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
        let didRegister = HotkeyManager.shared.register(
            keyCode: Settings.shared.hotkeyKeyCode,
            modifiers: Settings.shared.hotkeyModifiers
        ) { [weak self] in
            self?.streamPlayer.togglePlayback()
        }

        if !didRegister {
            Settings.shared.globalHotkeyEnabled = false
        }

        return didRegister
    }

    // MARK: - Icon

    private func updateIcon(for state: PlayerState) {
        guard let button = statusItem.button else { return }

        // Reset opacity unconditionally — otherwise transitioning from .offline
        // (alpha 0.3) straight to .loading would render the spinner at 30% opacity.
        button.alphaValue = state.opacity

        let label = state.accessibilityLabel(streamName: streamPlayer.currentStream.displayName)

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
    }

    private func hideSpinner() {
        spinnerView?.isHidden = true
    }

    private static func makeSpinnerView(in bounds: NSRect) -> NSView {
        let size: CGFloat = 17
        let view = NSView(frame: bounds)
        view.wantsLayer = true

        let container = CALayer()
        container.bounds = NSRect(x: 0, y: 0, width: size, height: size)
        container.position = CGPoint(x: bounds.midX, y: bounds.midY + 2.5)

        let dotCount = 8
        let dotSize: CGFloat = 2.5
        let radius: CGFloat = (size - dotSize) / 2.2

        for i in 0..<dotCount {
            let angle = (CGFloat(i) / CGFloat(dotCount)) * .pi * 2 - .pi / 2
            let x = size / 2 + cos(angle) * radius - dotSize / 2
            let y = size / 2 + sin(angle) * radius - dotSize / 2

            let dot = CALayer()
            dot.frame = NSRect(x: x, y: y, width: dotSize, height: dotSize)
            dot.cornerRadius = dotSize / 2
            dot.backgroundColor = NSColor.white.cgColor
            dot.opacity = Float(1.0 - (CGFloat(i) / CGFloat(dotCount)) * 0.75)
            container.addSublayer(dot)
        }

        let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotation.fromValue = 0
        rotation.toValue = -Double.pi * 2
        rotation.duration = 0.8
        rotation.repeatCount = .infinity
        rotation.isRemovedOnCompletion = false
        container.add(rotation, forKey: "spin")

        view.layer?.addSublayer(container)
        return view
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
