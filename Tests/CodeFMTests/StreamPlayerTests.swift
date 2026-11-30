import XCTest
@testable import CodeFM

final class StreamPlayerTests: XCTestCase {
    func test_toggleWhileLoadingStopsAndClearsIntent() {
        let source = ControlledStreamSource()
        let player = StreamPlayer(initialStream: station(), sourceFactory: { _ in source })
        var states: [PlayerState] = []
        player.onStateChange = { states.append($0) }
        player.togglePlayback()
        XCTAssertEqual(player.state, .loading)
        XCTAssertTrue(player.wantsPlayback)
        player.togglePlayback()
        XCTAssertEqual(player.state, .stopped)
        XCTAssertFalse(player.isPlaybackRequested)
        XCTAssertFalse(player.wantsPlayback)
        XCTAssertEqual(states, [.loading, .stopped])
    }

    func test_failureKeepsIntentUntilExplicitStop() {
        let source = ControlledStreamSource()
        let player = StreamPlayer(initialStream: station(), sourceFactory: { _ in source })
        player.togglePlayback()
        source.state = .offline
        XCTAssertEqual(player.state, .offline)
        XCTAssertTrue(player.wantsPlayback)
        player.stop()
        XCTAssertFalse(player.wantsPlayback)
    }

    func test_networkBackRetriesRequestedOfflineStationOncePerSignal() {
        for playedBeforeFailure in [false, true] {
            let center = NotificationCenter()
            let source = ControlledStreamSource()
            var sourceCount = 0
            let player = StreamPlayer(initialStream: station(), notificationCenter: center, sourceFactory: { _ in
                sourceCount += 1
                return source
            })
            player.togglePlayback()
            if playedBeforeFailure { source.state = .playing }
            source.state = .offline
            var states: [PlayerState] = []
            player.onStateChange = { states.append($0) }
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(source.playCount, 2)
            XCTAssertEqual(sourceCount, 1)
            XCTAssertEqual(player.currentStream.id, "station")
            XCTAssertEqual(player.state, .loading)
            XCTAssertTrue(player.wantsPlayback)
            XCTAssertEqual(states, [.loading])
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(source.playCount, 2)
            source.state = .offline
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(source.playCount, 3)
            XCTAssertEqual(states, [.loading, .offline, .loading])
        }
    }

    func test_networkBackDoesNothingWhileUserStoppedLoadingOrPlaying() {
        for state: PlayerState in [.stopped, .loading, .playing] {
            let center = NotificationCenter()
            let source = ControlledStreamSource()
            let player = StreamPlayer(initialStream: station(), notificationCenter: center, sourceFactory: { _ in source })
            player.togglePlayback()
            if state == .stopped { player.stop() } else { source.state = state }
            var states: [PlayerState] = []
            player.onStateChange = { states.append($0) }
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(source.playCount, 1)
            XCTAssertEqual(player.state, state)
            XCTAssertEqual(states, [])
        }
    }

    func test_networkBackDoesNotRestartPlayerSelfPauseEvenIfItThenGoesOffline() {
        for state: PlayerState in [.stopped, .offline] {
            let center = NotificationCenter()
            let source = ControlledStreamSource()
            let player = StreamPlayer(initialStream: station(), notificationCenter: center, sourceFactory: { _ in source })
            player.togglePlayback()
            source.isPausedByPlayer = true
            source.state = state
            XCTAssertTrue(player.isPlaybackRequested)
            XCTAssertFalse(player.wantsPlayback)
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(source.playCount, 1)
            XCTAssertEqual(player.state, state)
        }
    }

    func test_networkBackDoesNotRetryOfflineSourceAfterUserClearsRequest() {
        let center = NotificationCenter()
        let source = ControlledStreamSource()
        let player = StreamPlayer(initialStream: station(), notificationCenter: center, sourceFactory: { _ in source })
        player.togglePlayback()
        player.stop()
        source.state = .offline
        center.post(name: .codeFMNetworkCameBack, object: nil)
        XCTAssertEqual(source.playCount, 1)
        XCTAssertEqual(player.state, .offline)
        XCTAssertFalse(player.wantsPlayback)
    }

    func test_sleepStopsAndClearsRequestSoWakeAndNetworkBackCannotRestart() {
        for state: PlayerState in [.stopped, .loading, .playing, .offline] {
            let center = NotificationCenter()
            let source = ControlledStreamSource()
            let player = StreamPlayer(initialStream: station(), notificationCenter: center, sourceFactory: { _ in source })
            player.togglePlayback()
            source.state = state
            center.post(name: .codeFMWillSleep, object: nil)
            XCTAssertEqual(source.stopCount, 1)
            XCTAssertEqual(player.state, .stopped)
            XCTAssertFalse(player.isPlaybackRequested)
            XCTAssertFalse(player.wantsPlayback)
            center.post(name: .codeFMNetworkCameBack, object: nil)
            center.post(name: .codeFMDidWake, object: nil)
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(source.playCount, 1)
            XCTAssertEqual(player.state, .stopped)
        }
    }

    func test_wakeAloneDoesNotRetryRequestedOfflineStation() {
        let center = NotificationCenter()
        let source = ControlledStreamSource()
        let player = StreamPlayer(initialStream: station(), notificationCenter: center, sourceFactory: { _ in source })
        player.togglePlayback()
        source.state = .offline
        center.post(name: .codeFMDidWake, object: nil)
        XCTAssertEqual(player.state, .offline)
        XCTAssertTrue(player.wantsPlayback)
        XCTAssertEqual(source.playCount, 1)
    }

    func test_networkBackDuringLoadingDoesNotQueueRetryForLaterFailure() {
        let center = NotificationCenter()
        let source = ControlledStreamSource()
        let player = StreamPlayer(initialStream: station(), notificationCenter: center, sourceFactory: { _ in source })
        player.togglePlayback()
        center.post(name: .codeFMNetworkCameBack, object: nil)
        source.state = .offline
        XCTAssertEqual(player.state, .offline)
        XCTAssertTrue(player.wantsPlayback)
        XCTAssertEqual(source.playCount, 1)
    }

    private func station() -> CodeFM.Stream {
        CodeFM.Stream(id: "station", displayName: "Station", subgenre: .lofi,
                      type: .directAudio(url: URL(string: "https://example.com/audio")!),
                      attribution: Attribution(artist: "Artist", website: URL(string: "https://example.com")!),
                      description: "Music", providerLabel: "Provider")
    }
}

private final class ControlledStreamSource: StreamSource {
    var state: PlayerState = .stopped { didSet { onStateChange?(state) } }
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    var isPausedByPlayer = false
    private(set) var playCount = 0
    private(set) var stopCount = 0
    func play() {
        playCount += 1
        isPausedByPlayer = false
        state = .loading
    }
    func stop() {
        stopCount += 1
        isPausedByPlayer = false
        state = .stopped
    }
    func dispose() {}
}
