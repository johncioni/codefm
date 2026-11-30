import XCTest
@testable import CodeFM

final class ProbeResultPolicyTests: XCTestCase {
    func test_resultForCurrentDefinitionApplies() {
        let youtube = StreamType.youtubeLive(videoId: "current", channelLiveUrl: URL(string: "https://www.youtube.com/@station/live")!, liveFallback: true)
        let audio = StreamType.directAudio(url: URL(string: "https://example.com/current.pls")!)

        XCTAssertTrue(ProbeResultPolicy.shouldApply(probed: youtube, current: youtube))
        XCTAssertTrue(ProbeResultPolicy.shouldApply(probed: audio, current: audio))
    }

    func test_resultForReplacedDefinitionIsIgnored() {
        let channelLiveUrl = URL(string: "https://www.youtube.com/@station/live")!
        let oldYouTube = StreamType.youtubeLive(videoId: "old", channelLiveUrl: channelLiveUrl, liveFallback: true)
        let currentYouTube = StreamType.youtubeLive(videoId: "current", channelLiveUrl: channelLiveUrl, liveFallback: true)
        let oldAudio = StreamType.directAudio(url: URL(string: "https://example.com/old.pls")!)
        let currentAudio = StreamType.directAudio(url: URL(string: "https://example.com/current.pls")!)

        XCTAssertFalse(ProbeResultPolicy.shouldApply(probed: oldYouTube, current: currentYouTube))
        XCTAssertFalse(ProbeResultPolicy.shouldApply(probed: oldAudio, current: currentAudio))
    }

    func test_resultWithNoRecordedDefinitionApplies() {
        let youtube = StreamType.youtubeLive(videoId: "current", channelLiveUrl: URL(string: "https://www.youtube.com/@station/live")!, liveFallback: true)

        XCTAssertTrue(ProbeResultPolicy.shouldApply(probed: youtube, current: nil))
    }

    func test_probeWithNoPlayerReportApplies() {
        XCTAssertTrue(ProbeResultPolicy.startedAfterPlayerReport(startedAt: 5, lastPlayerReport: nil))
    }

    func test_probeStartedAfterPlayerReportApplies() {
        XCTAssertTrue(ProbeResultPolicy.startedAfterPlayerReport(startedAt: 5, lastPlayerReport: 3))
    }

    func test_probeStartedBeforePlayerReportIsIgnored() {
        XCTAssertFalse(ProbeResultPolicy.startedAfterPlayerReport(startedAt: 5, lastPlayerReport: 7))
    }
    func test_onlyNewerProbeResultsApply() {
        XCTAssertTrue(ProbeResultPolicy.isNewerResult(startedAt: 5, lastProbeResult: nil))
        XCTAssertTrue(ProbeResultPolicy.isNewerResult(startedAt: 5, lastProbeResult: 3))
        XCTAssertFalse(ProbeResultPolicy.isNewerResult(startedAt: 5, lastProbeResult: 7))
        XCTAssertFalse(ProbeResultPolicy.isNewerResult(startedAt: 5, lastProbeResult: 5))
    }

    func test_httpStatusAndCompleteBodyDetermineWhetherThereIsAnAnswer() {
        let url = URL(string: "https://example.com")!
        func result(_ status: Int, data: Data? = Data("live".utf8), error: Error? = nil) -> ProbeResult {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            return ProbeResult.classify(data: data, response: response, error: error) { $0 == "live" }
        }
        XCTAssertEqual(result(200), .live)
        XCTAssertEqual(result(200, data: Data("ended".utf8)), .notLive)
        XCTAssertEqual(result(200, data: Data()), .notLive)
        XCTAssertEqual(result(200, data: nil), .noAnswer)
        XCTAssertEqual(result(200, data: Data([0xFF])), .noAnswer)
        XCTAssertEqual(result(200, error: URLError(.timedOut)), .noAnswer)
        XCTAssertEqual(result(404, data: nil), .notLive)
        for status in [204, 206, 301, 429, 500, 502, 503] {
            XCTAssertEqual(result(status), .noAnswer, "HTTP \(status)")
        }
        XCTAssertEqual(ProbeResult.classify(data: Data("live".utf8), response: nil, error: nil) { _ in true }, .noAnswer)
    }

}
