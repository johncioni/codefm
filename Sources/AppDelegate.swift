import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?
    private var streamPlayer: StreamPlayer?
    private var connectivityMonitor: ConnectivityMonitor?
    private var catalogRefreshScheduler: CatalogRefreshScheduler?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.shared.registerDefaults()

        catalogRefreshScheduler = CatalogRefreshScheduler { [weak self] refreshed in
            self?.applyCatalog(refreshed)
        }
        let catalog = StreamCatalog.loadAtLaunch { [weak self] refreshed in
            self?.applyCatalog(refreshed)
        }
        StreamHealthMonitor.shared.checkAll(catalog: catalog)

        let initialStream = DefaultStreamResolver.resolve(
            catalog: catalog,
            userDefaultId: Settings.shared.defaultStreamId
        )

        let streamPlayer = StreamPlayer(initialStream: initialStream)
        streamPlayer.volume = Settings.shared.volume
        self.streamPlayer = streamPlayer

        let controller = StatusBarController(
            streamPlayer: streamPlayer,
            catalog: catalog,
            isLaunchStreamProvisional: Settings.shared.defaultStreamId == DefaultStreamResolver.randomSentinel
        )
        controller.onStationOffline = { [weak self] in
            self?.catalogRefreshScheduler?.stationWentOffline()
        }
        statusBarController = controller
        connectivityMonitor = ConnectivityMonitor()

        if Settings.shared.playAtStart {
            streamPlayer.togglePlayback()
        } else {
            streamPlayer.prefetch()
        }

        if Settings.shared.globalHotkeyEnabled {
            controller.registerCurrentHotkey()
        }
    }

    private func applyCatalog(_ catalog: StreamCatalog) {
        statusBarController?.applyUpdatedCatalog(catalog)
        StreamHealthMonitor.shared.checkUpdatedCatalog(catalog)
    }

    func applicationWillTerminate(_ notification: Notification) {
        streamPlayer?.stop()
        HotkeyManager.shared.unregister()
    }
}
