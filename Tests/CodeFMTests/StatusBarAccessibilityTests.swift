import AppKit
import XCTest
@testable import CodeFM

final class StatusBarAccessibilityTests: XCTestCase {
    func test_statusButtonAdvertisesActionAndSecondaryActivationNeverStartsPlayback() throws {
        _ = NSApplication.shared
        let catalog = try StreamCatalog.loadBundled()
        let source = StatusAccessibilitySource()
        let player = StreamPlayer(initialStream: catalog.streams[0], sourceFactory: { _ in source })
        // Replace only WindowServer registration; exercise a real native button.
        let item = AccessibilityStatusItem()
        let controller = StatusBarController(streamPlayer: player, catalog: catalog,
            isLaunchStreamProvisional: false, statusItem: item)
        let button = try XCTUnwrap(item.button)
        let element = try XCTUnwrap(NSAccessibility.unignoredDescendant(of: button) as? NSAccessibilityProtocol)
        XCTAssertEqual(element.accessibilityLabel(), "Code FM")
        XCTAssertEqual(element.accessibilityValue() as? String, "Stopped")
        let actions = try XCTUnwrap(element.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Show Code FM controls"])
        let handler = try XCTUnwrap(actions.first?.handler)
        XCTAssertTrue(handler())
        XCTAssertTrue(handler())
        button.performClick(nil)
        _ = element.accessibilityPerformPress()
        XCTAssertEqual(source.playCount, 0)
        XCTAssertFalse(player.wantsPlayback)
        withExtendedLifetime(controller) {}
    }
}

private final class AccessibilityStatusItem: NSStatusItem {
    private let nativeButton = NSStatusBarButton(frame: .zero)
    override var button: NSStatusBarButton? { nativeButton }
}

private final class StatusAccessibilitySource: StreamSource {
    var state: PlayerState = .stopped
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    var playCount = 0
    func play() { playCount += 1 }
    func stop() {}
    func dispose() {}
}
