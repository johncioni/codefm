import AppKit
import XCTest
@testable import CodeFM

final class MenuPanelTests: XCTestCase {
    func test_firstPanelSyncShowsOfflinePillAndLaterSyncRestoresHint() {
        let (panel, source) = makePanel()
        defer { panel.close() }

        XCTAssertEqual(streamRowTexts(in: panel), ["Station", "Offline"])
        source.state = .playing
        panel.syncState()
        XCTAssertEqual(streamRowTexts(in: panel), ["Station", "▾"])
        panel.updatePlayerState(.offline)
        XCTAssertEqual(streamRowTexts(in: panel), ["Station", "Offline"])
    }

    func test_resigningKeyDismissesPanel() {
        let (panel, _) = makePanel()
        defer { panel.close() }
        panel.orderFront(nil)
        XCTAssertTrue(panel.isVisible)
        panel.resignKey()
        XCTAssertFalse(panel.isVisible)
    }

    func test_appDeactivationDismissesPanel() {
        let (panel, _) = makePanel()
        defer { panel.close() }
        panel.orderFront(nil)
        XCTAssertTrue(panel.isVisible)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(panel.isVisible)
    }

    private func makePanel() -> (LiquidGlassMenuPanel, PanelStreamSource) {
        _ = NSApplication.shared
        let source = PanelStreamSource()
        let station = CodeFM.Stream(
            id: "station", displayName: "Station", subgenre: .lofi,
            type: .directAudio(url: URL(string: "https://example.com/audio")!),
            attribution: Attribution(artist: "Artist", website: URL(string: "https://example.com")!),
            description: "Music", providerLabel: "Provider"
        )
        let player = StreamPlayer(initialStream: station, sourceFactory: { _ in source })
        return (LiquidGlassMenuPanel(streamPlayer: player), source)
    }

    private func streamRowTexts(in panel: NSPanel) -> [String] {
        guard let root = panel.contentView,
              let row = descendants(of: root).first(where: { $0.toolTip == "Switch stream"
                  || $0.toolTip == "Stream temporarily unavailable — pick another" }) else { return [] }
        return descendants(of: row).compactMap { view in
            guard !view.isHiddenOrHasHiddenAncestor, let label = view as? NSTextField else { return nil }
            return label.stringValue
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

private final class PanelStreamSource: StreamSource {
    var state: PlayerState = .offline
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    func play() {}
    func stop() {}
    func dispose() {}
}
