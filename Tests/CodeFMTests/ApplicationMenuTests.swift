import AppKit
import XCTest
@testable import CodeFM

final class ApplicationMenuTests: XCTestCase {
    func test_applicationMenuTargetsQuitAndResponderChainClose() throws {
        _ = NSApplication.shared
        let menu = ApplicationMenu.make()
        let quit = try XCTUnwrap(menu.items.first?.submenu?.items.first)
        XCTAssertEqual(quit.title, "Quit Code FM")
        XCTAssertEqual(quit.keyEquivalent, "q")
        XCTAssertEqual(quit.keyEquivalentModifierMask, .command)
        XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
        XCTAssertTrue(quit.target === NSApp)
        let close = try XCTUnwrap(menu.items.last?.submenu?.items.first)
        XCTAssertEqual(close.title, "Close Window")
        XCTAssertEqual(close.keyEquivalent, "w")
        XCTAssertEqual(close.keyEquivalentModifierMask, .command)
        XCTAssertEqual(close.action, #selector(NSWindow.performClose(_:)))
        XCTAssertNil(close.target)
    }
}
