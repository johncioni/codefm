import XCTest
@testable import CodeFM

final class LiveLookupActionTests: XCTestCase {
    func test_missingResolvedIdGoesOfflineDuringActiveAttempt() {
        for state: PlayerState in [.loading, .playing] {
            XCTAssertEqual(LiveLookupAction.decide(resolvedId: nil, currentId: "current", isPlayRequested: true, state: state), .goOffline)
        }
    }

    func test_unchangedResolvedIdGoesOfflineDuringActiveAttempt() {
        for state: PlayerState in [.loading, .playing] {
            XCTAssertEqual(LiveLookupAction.decide(resolvedId: "current", currentId: "current", isPlayRequested: true, state: state), .goOffline)
        }
    }

    func test_missingOrUnchangedIdAfterStopIsIgnored() {
        for resolvedId: String? in [nil, "current"] {
            for isPlayRequested in [false, true] {
                XCTAssertEqual(LiveLookupAction.decide(resolvedId: resolvedId, currentId: "current", isPlayRequested: isPlayRequested, state: .stopped), .ignore)
            }
        }
    }

    func test_missingOrUnchangedIdWithoutPlayRequestIsIgnored() {
        for resolvedId: String? in [nil, "current"] {
            for state: PlayerState in [.stopped, .loading, .playing, .offline] {
                XCTAssertEqual(LiveLookupAction.decide(resolvedId: resolvedId, currentId: "current", isPlayRequested: false, state: state), .ignore)
            }
        }
    }

    func test_missingOrUnchangedIdForRequestedOfflineSourceIsIgnored() {
        for resolvedId: String? in [nil, "current"] {
            XCTAssertEqual(LiveLookupAction.decide(resolvedId: resolvedId, currentId: "current", isPlayRequested: true, state: .offline), .ignore)
        }
    }

    func test_newIdDuringRequestedPlayAttemptReloadsWithAutoplay() {
        for state: PlayerState in [.loading, .playing] {
            XCTAssertEqual(LiveLookupAction.decide(resolvedId: "new", currentId: "current", isPlayRequested: true, state: state), .reload(videoId: "new", autoplay: true))
        }
    }

    func test_newIdForRequestedStoppedOrOfflinePlayerReloadsSilently() {
        for state: PlayerState in [.stopped, .offline] {
            XCTAssertEqual(LiveLookupAction.decide(resolvedId: "new", currentId: "current", isPlayRequested: true, state: state), .reload(videoId: "new", autoplay: false))
        }
    }

    func test_newIdWithoutPlayRequestReloadsSilentlyInEveryState() {
        for state: PlayerState in [.stopped, .loading, .playing, .offline] {
            XCTAssertEqual(LiveLookupAction.decide(resolvedId: "new", currentId: "current", isPlayRequested: false, state: state), .reload(videoId: "new", autoplay: false))
        }
    }
}
