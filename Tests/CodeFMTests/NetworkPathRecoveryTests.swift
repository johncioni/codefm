import XCTest
@testable import CodeFM

final class NetworkPathRecoveryTests: XCTestCase {
    func test_initialSatisfiedPathAndRepeatedUpdatesAreNotRecoveries() {
        var recovery = NetworkPathRecovery()
        XCTAssertFalse(recovery.update(isSatisfied: true))
        XCTAssertFalse(recovery.update(isSatisfied: true))
        XCTAssertFalse(recovery.update(isSatisfied: false))
        XCTAssertFalse(recovery.update(isSatisfied: false))
        XCTAssertTrue(recovery.update(isSatisfied: true))
        XCTAssertFalse(recovery.update(isSatisfied: true))
    }

    func test_launchOfflineThenReconnectAndLaterReconnectBothSignalRecovery() {
        var recovery = NetworkPathRecovery()
        XCTAssertFalse(recovery.update(isSatisfied: false))
        XCTAssertTrue(recovery.update(isSatisfied: true))
        XCTAssertFalse(recovery.update(isSatisfied: false))
        XCTAssertTrue(recovery.update(isSatisfied: true))
    }
}
