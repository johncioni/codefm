import AVFoundation
import XCTest
@testable import CodeFM

final class DirectAudioStreamSourceTests: XCTestCase {
    @MainActor
    func test_playArmsStartDeadlineBeforeAnyTransportCallback() async throws {
        var players: [SilentAVPlayer] = []
        let source = makeSource { players.append($0) }
        defer { source.dispose() }
        XCTAssertNil(source.bufferTimer)
        source.play()
        let deadline = try XCTUnwrap(source.bufferTimer)
        XCTAssertTrue(deadline.isValid)
        deadline.fire()
        XCTAssertEqual(source.state, .offline)
        XCTAssertNil(source.bufferTimer)
        XCTAssertFalse(deadline.isValid)
        XCTAssertEqual(players[0].pauseCount, 1)
        XCTAssertNil(players[0].currentItem)
    }

    @MainActor
    func test_timeoutReleasesTransportAndRejectsLateEventsEvenAfterRetry() async {
        var players: [SilentAVPlayer] = []
        let source = makeSource { players.append($0) }
        defer { source.dispose() }
        source.play()
        let oldPlayer = players[0]
        let oldItem = oldPlayer.currentItem!
        source.handleTimeControlChange(.waitingToPlayAtSpecifiedRate, from: oldPlayer)
        source.bufferingTimedOut()
        XCTAssertEqual(source.state, .offline)
        XCTAssertEqual(oldPlayer.pauseCount, 1)
        XCTAssertNil(oldPlayer.currentItem)
        source.handleTimeControlChange(.playing, from: oldPlayer)
        source.handleTimeControlChange(.waitingToPlayAtSpecifiedRate, from: oldPlayer)
        XCTAssertEqual(source.state, .offline)
        source.play()
        XCTAssertEqual(players.count, 2)
        source.handleTimeControlChange(.playing, from: oldPlayer)
        source.handleItemStatusChange(.failed, from: oldItem)
        XCTAssertEqual(source.state, .loading)
        source.handleTimeControlChange(.playing, from: players[1])
        XCTAssertEqual(source.state, .playing)
    }

    @MainActor
    func test_failureWinsInBothCallbackOrders() async {
        for failureFirst in [true, false] {
            var players: [SilentAVPlayer] = []
            let source = makeSource { players.append($0) }
            source.play()
            let player = players[0]
            let item = player.currentItem!
            if failureFirst { source.handleItemStatusChange(.failed, from: item) }
            source.handleTimeControlChange(.paused, from: player)
            if !failureFirst { source.handleItemStatusChange(.failed, from: item) }
            XCTAssertEqual(source.state, .offline)
            XCTAssertEqual(player.pauseCount, 1)
            XCTAssertNil(player.currentItem)
            source.dispose()
        }
    }

    @MainActor
    func test_stopRejectsQueuedFailureAndPlayback() async {
        var players: [SilentAVPlayer] = []
        let source = makeSource { players.append($0) }
        defer { source.dispose() }
        source.play()
        let player = players[0]
        let item = player.currentItem!
        source.stop()
        source.handleItemStatusChange(.failed, from: item)
        source.handleTimeControlChange(.playing, from: player)
        XCTAssertEqual(source.state, .stopped)
        XCTAssertNil(player.currentItem)
    }

    @MainActor
    func test_playlistCompletionCannotReviveTimedOutOrStoppedAttempt() async {
        for stopInsteadOfTimeout in [false, true] {
            var completions: [(Data?, URLResponse?, Error?) -> Void] = []
            var players: [SilentAVPlayer] = []
            let task = ControlledDataTask()
            let source = DirectAudioStreamSource(url: URL(string: "https://example.com/radio.pls")!, makePlayer: {
                let player = SilentAVPlayer(playerItem: $0)
                players.append(player)
                return player
            }, makeDataTask: { _, completion in
                completions.append(completion)
                return task
            })
            source.play()
            XCTAssertEqual(completions.count, 1)
            if stopInsteadOfTimeout { source.stop() } else { source.bufferingTimedOut() }
            XCTAssertTrue(task.cancelled)
            completions[0](Data("[playlist]\nFile1=https://example.com/live".utf8), nil, nil)
            await drainMainQueue()
            XCTAssertEqual(source.state, stopInsteadOfTimeout ? .stopped : .offline)
            XCTAssertTrue(players.isEmpty)
            source.play()
            XCTAssertEqual(completions.count, 2)
            completions[0](nil, nil, URLError(.notConnectedToInternet))
            await drainMainQueue()
            XCTAssertEqual(source.state, .loading)
            completions[1](Data("not a playlist".utf8), nil, nil)
            await drainMainQueue()
            XCTAssertEqual(source.state, .offline)
            XCTAssertTrue(players.isEmpty)
            source.dispose()
        }
    }

    @MainActor
    func test_hlsAndPlainAudioGoDirectlyToPlayer() async {
        for path in ["radio.m3u8", "live"] {
            let url = URL(string: "https://example.com/\(path)")!
            var playerURLs: [URL] = []
            let source = DirectAudioStreamSource(url: url, makePlayer: { item in
                if let asset = item.asset as? AVURLAsset { playerURLs.append(asset.url) }
                return SilentAVPlayer(playerItem: item)
            }, makeDataTask: { _, _ in
                XCTFail("HLS and direct streams must bypass playlist resolution")
                return ControlledDataTask()
            })
            source.play()
            XCTAssertEqual(playerURLs, [url])
            source.dispose()
        }
    }

    @MainActor
    func test_m3uResolvesFirstHTTPSStreamForPlayer() async {
        var playerURLs: [URL] = []
        let source = DirectAudioStreamSource(url: URL(string: "https://example.com/radio.m3u")!, makePlayer: { item in
            if let asset = item.asset as? AVURLAsset { playerURLs.append(asset.url) }
            return SilentAVPlayer(playerItem: item)
        }, makeDataTask: { _, done in
            done(Data("#EXTM3U\nhttps://example.com/first\nhttps://example.com/second".utf8), nil, nil)
            return ControlledDataTask()
        })
        source.play()
        await drainMainQueue()
        XCTAssertEqual(playerURLs, [URL(string: "https://example.com/first")!])
        source.dispose()
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func makeSource(record: @escaping (SilentAVPlayer) -> Void) -> DirectAudioStreamSource {
        DirectAudioStreamSource(url: URL(fileURLWithPath: "/dev/null"), makePlayer: { item in
            let player = SilentAVPlayer(playerItem: item)
            record(player)
            return player
        })
    }
}

private final class SilentAVPlayer: AVPlayer {
    private(set) var pauseCount = 0
    override func play() {}
    override func pause() { pauseCount += 1 }
}

private final class ControlledDataTask: StreamDataTask {
    private(set) var cancelled = false
    func resume() {}
    func cancel() { cancelled = true }
}
