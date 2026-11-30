import XCTest
@testable import CodeFM

final class BoundedAudioProbeTests: XCTestCase {
    func test_streamingTransportStopsAtHeadersOrBodyCap() {
        let fixtures: [(String, [String: String], Data?, ProbeResult)] = [
            ("audio", ["Content-Type": "audio/mpeg"], nil, .live),
            ("ogg", ["Content-Type": "application/ogg"], nil, .live),
            ("icy", ["Content-Type": "application/octet-stream", "icy-name": "Station"], nil, .live),
            ("pls", ["Content-Type": "audio/x-scpls"], Data("[playlist]\nFile1=https://example.com/live\n".utf8), .live),
            ("m3u", ["Content-Type": "audio/x-mpegurl"], Data("https://example.com/live\n".utf8), .live),
            ("hls", ["Content-Type": "application/vnd.apple.mpegurl"], Data("#EXTM3U\n#EXT-X-TARGETDURATION:10\nsegment.ts".utf8), .live),
            ("oversized", [:], Data(repeating: 65, count: 128 * 1024), .noAnswer)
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
                XCTAssertEqual(ProbeResult.classifyDirectAudio(data: data, response: response, error: error), expected, name)
                XCTAssertLessThanOrEqual(data?.count ?? 0, 64 * 1024)
                if body == nil { XCTAssertEqual(data?.count, 0) }
                completed.fulfill()
            }
            wait(for: [completed, cancelled], timeout: 2)
        }
        ProbeURLProtocol.onStop = nil
    }

    func test_statusAndInvalidBodiesKeepDefiniteAnswerRules() {
        for (status, expected) in [(200, ProbeResult.notLive), (404, .notLive), (429, .noAnswer), (503, .noAnswer)] {
            let response = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: status,
                                           httpVersion: nil, headerFields: nil)
            XCTAssertEqual(ProbeResult.classifyDirectAudio(data: Data("not a playlist".utf8),
                                                          response: response, error: nil), expected)
        }
        let response = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "audio/x-mpegurl"])
        XCTAssertEqual(ProbeResult.classifyDirectAudio(data: Data(), response: response, error: nil), .notLive)
        XCTAssertEqual(ProbeResult.classifyDirectAudio(data: nil, response: response, error: URLError(.timedOut)), .noAnswer)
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
