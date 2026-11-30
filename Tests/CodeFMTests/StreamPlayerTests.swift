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
    func play() { state = .loading }
    func stop() { state = .stopped }
    func dispose() {}
}
