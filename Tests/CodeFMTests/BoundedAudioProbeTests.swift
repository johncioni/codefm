import XCTest
@testable import CodeFM

final class BoundedAudioProbeTests: XCTestCase {
    func test_streamingTransportStopsAtHeadersOrBodyCap() {
        let fixtures: [(String, [String: String], Data?, ProbeResult)] = [
            ("audio", ["Content-Type": "audio/mpeg"], nil, .live),
            ("ogg", ["Content-Type": "application/ogg"], nil, .live),
            ("icy", ["Content-Type": "application/octet-stream", "icy-name": "Station"], nil, .live),
            ("radio.pls", ["Content-Type": "audio/x-scpls"], Data("[playlist]\nFile1=https://example.com/live\n".utf8), .live),
            ("radio.m3u", ["Content-Type": "audio/x-mpegurl"], Data("https://example.com/live\n".utf8), .live),
            ("hls", ["Content-Type": "application/vnd.apple.mpegurl"], Data("#EXTM3U\n#EXT-X-TARGETDURATION:10\nsegment.ts".utf8), .live),
            ("oversized", [:], Data(repeating: 65, count: 128 * 1024), .noAnswer),
            ("binary", ["Content-Type": "application/octet-stream"], Data(repeating: 255, count: 128 * 1024), .noAnswer),
            ("oversized.html", ["Content-Type": "text/html"], Data(repeating: 65, count: 128 * 1024), .notLive),
            ("oversized.txt", ["Content-Type": "text/plain"], Data(repeating: 255, count: 128 * 1024), .notLive)
        ]
        for (name, headers, body, expected) in fixtures {
            let completed = expectation(description: "\(name) completed")
            completed.assertForOverFulfill = true
            let cancelled = expectation(description: "\(name) cancelled the open stream")
            ProbeURLProtocol.headers = headers
            ProbeURLProtocol.body = body
            ProbeURLProtocol.onStop = { cancelled.fulfill() }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [ProbeURLProtocol.self]
            let request = URLRequest(url: URL(string: "https://example.com/\(name)")!)
            BoundedAudioProbe.load(request, configuration: config) { data, response, error in
                XCTAssertEqual(ProbeResult.classifyDirectAudio(url: request.url!, data: data, response: response, error: error), expected, name)
                XCTAssertLessThanOrEqual(data?.count ?? 0, 64 * 1024)
                if body == nil { XCTAssertEqual(data?.count, 0) }
                completed.fulfill()
            }
            wait(for: [completed, cancelled], timeout: 2)
        }
        ProbeURLProtocol.onStop = nil
    }

    func test_playlistHealthMatchesPlaybackRouting() {
        let hls = "#EXTM3U\n#EXT-X-TARGETDURATION:10\nsegment.ts"
        let insecure = "#EXTM3U\n#EXTINF:-1,Radio\nhttp://example.com/live"
        for (path, body, expected) in [
            ("radio.m3u", insecure, ProbeResult.notLive),
            ("radio.m3u", hls, .notLive),
            ("radio.pls", hls, .notLive),
            ("radio.m3u8", hls, .live),
            ("live", hls, .live),
            ("live", "[playlist]\nFile1=https://example.com/live", .notLive)
        ] {
            let response = HTTPURLResponse(url: URL(string: "https://example.com/\(path)")!, statusCode: 200,
                                           httpVersion: nil, headerFields: ["Content-Type": "text/plain"])
            XCTAssertEqual(ProbeResult.classifyDirectAudio(url: response!.url!, data: Data(body.utf8), response: response, error: nil), expected, path)
        }
    }

    func test_playlistRoutingUsesRequestedPathEvenAfterRedirect() {
        let response = HTTPURLResponse(url: URL(string: "https://example.com/live")!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "audio/mpeg"])
        let original = URL(string: "https://example.com/RADIO.M3U?token=value")!
        XCTAssertEqual(ProbeResult.classifyDirectAudio(url: original, data: Data("not a playlist".utf8),
                                                      response: response, error: nil), .notLive)
    }

    func test_statusAndInvalidBodiesKeepDefiniteAnswerRules() {
        for (status, expected) in [(200, ProbeResult.notLive), (404, .notLive), (429, .noAnswer), (503, .noAnswer)] {
            let response = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: status,
                                           httpVersion: nil, headerFields: nil)
            XCTAssertEqual(ProbeResult.classifyDirectAudio(url: response!.url!, data: Data("not a playlist".utf8),
                                                          response: response, error: nil), expected)
        }
        let response = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "audio/x-mpegurl"])
        XCTAssertEqual(ProbeResult.classifyDirectAudio(url: response!.url!, data: Data(), response: response, error: nil), .notLive)
        XCTAssertEqual(ProbeResult.classifyDirectAudio(url: response!.url!, data: nil, response: response, error: URLError(.timedOut)), .noAnswer)
    }
}

/// Never finishes: the production transport must cancel the open response itself.
private final class ProbeURLProtocol: URLProtocol {
    static var headers: [String: String] = [:]
    static var body: Data?
    static var onStop: (() -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let body = Self.body { client?.urlProtocol(self, didLoad: body) }
    }
    override func stopLoading() { Self.onStop?() }
}
