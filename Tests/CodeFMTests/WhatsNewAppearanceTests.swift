import AppKit
import XCTest
@testable import CodeFM

@MainActor
final class WhatsNewAppearanceTests: XCTestCase {
    func test_cardColorsFollowAppearanceWithoutRebuildingWindow() throws {
        _ = NSApplication.shared
        let window = WhatsNewWindow()
        defer { window.close() }
        let scroll = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? NSScrollView }.first)
        let card = try XCTUnwrap(scroll.documentView?.subviews.first)
        XCTAssertTrue(card.wantsUpdateLayer)
        for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            window.appearance = try XCTUnwrap(NSAppearance(named: name))
            card.viewDidChangeEffectiveAppearance()
            card.updateLayer()
            card.effectiveAppearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(card.layer?.backgroundColor, NSColor.controlBackgroundColor.cgColor)
                XCTAssertEqual(card.layer?.borderColor, NSColor.separatorColor.cgColor)
            }
        }
    }
}
