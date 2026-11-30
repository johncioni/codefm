import XCTest
@testable import CodeFM

final class StreamCatalogTests: XCTestCase {
    func test_decodesYouTubeStream() throws {
        let json = """
        {
          "id": "lofigirl-main",
          "displayName": "Lofi Girl — Beats to Relax/Study",
          "subgenre": "lofi",
          "type": "youtube_live",
          "videoId": "jfKfPfyJRdk",
          "channelLiveUrl": "https://www.youtube.com/@LofiGirl/live",
          "attribution": { "artist": "Lofi Girl", "website": "https://lofigirl.com" },
          "description": "The original 24/7 lo-fi study stream.",
          "providerLabel": "YouTube"
        }
        """.data(using: .utf8)!

        let stream = try JSONDecoder().decode(Stream.self, from: json)

        XCTAssertEqual(stream.id, "lofigirl-main")
        XCTAssertEqual(stream.subgenre, .lofi)
        XCTAssertEqual(stream.providerLabel, "YouTube")
        guard case let .youtubeLive(videoId, channelLiveUrl, liveFallback) = stream.type else {
            return XCTFail("expected youtubeLive type")
        }
        XCTAssertTrue(liveFallback)
        XCTAssertEqual(videoId, "jfKfPfyJRdk")
        XCTAssertEqual(channelLiveUrl, URL(string: "https://www.youtube.com/@LofiGirl/live"))
    }

    func test_decodesYouTubeStreamWithLiveFallbackDisabled() throws {
        let json = """
        {
          "id": "lofigirl-main",
          "displayName": "Lofi Girl — Beats to Relax/Study",
          "subgenre": "lofi",
          "type": "youtube_live",
          "videoId": "jfKfPfyJRdk",
          "channelLiveUrl": "https://www.youtube.com/@LofiGirl/live",
          "liveFallback": false,
          "attribution": { "artist": "Lofi Girl", "website": "https://lofigirl.com" },
          "description": "The original 24/7 lo-fi study stream.",
          "providerLabel": "YouTube"
        }
        """.data(using: .utf8)!

        let stream = try JSONDecoder().decode(Stream.self, from: json)

        guard case let .youtubeLive(_, _, liveFallback) = stream.type else {
            return XCTFail("expected youtubeLive type")
        }
        XCTAssertFalse(liveFallback)
    }

    func test_decodesDirectAudioStream() throws {
        let json = """
        {
          "id": "somafm-groovesalad",
          "displayName": "SomaFM — Groove Salad",
          "subgenre": "ambient",
          "type": "direct_audio",
          "url": "https://somafm.com/groovesalad256.pls",
          "attribution": { "artist": "SomaFM", "website": "https://somafm.com/groovesalad/" },
          "description": "Chilled ambient downtempo.",
          "providerLabel": "SomaFM"
        }
        """.data(using: .utf8)!

        let stream = try JSONDecoder().decode(Stream.self, from: json)

        guard case let .directAudio(url) = stream.type else {
            return XCTFail("expected directAudio type")
        }
        XCTAssertEqual(url, URL(string: "https://somafm.com/groovesalad256.pls"))
    }

    func test_unknownSubgenreMapsToOther() throws {
        let json = """
        {
          "id": "x", "displayName": "X", "subgenre": "weird-new-genre",
          "type": "direct_audio", "url": "https://example.com/x.pls",
          "attribution": { "artist": "X", "website": "https://example.com" },
          "description": "x", "providerLabel": "X"
        }
        """.data(using: .utf8)!

        let stream = try JSONDecoder().decode(Stream.self, from: json)
        XCTAssertEqual(stream.subgenre, .other)
    }

    func test_catalogLoadsBundled() throws {
        let catalog = try StreamCatalog.loadBundled()
        XCTAssertGreaterThanOrEqual(catalog.streams.count, 10)
        XCTAssertEqual(catalog.defaultStreamId, "claude-fm")
        XCTAssertTrue(catalog.streams.contains(where: { $0.id == "claude-fm" }))
    }

    func test_malformedStreamIsSkippedNotRejected() throws {
        let json = """
        {
          "schemaVersion": 1,
          "defaultStreamId": "a",
          "streams": [
            { "id": "a", "displayName": "A", "subgenre": "lofi", "type": "direct_audio",
              "url": "https://example.com/a.pls",
              "attribution": { "artist": "A", "website": "https://example.com" },
              "description": "a", "providerLabel": "X" },
            { "id": "broken", "displayName": "Broken", "subgenre": "lofi", "type": "invented_type",
              "attribution": { "artist": "B", "website": "https://example.com" },
              "description": "b", "providerLabel": "X" }
          ]
        }
        """.data(using: .utf8)!

        let catalog = try StreamCatalog.decode(from: json)
        XCTAssertEqual(catalog.streams.count, 1)
        XCTAssertEqual(catalog.streams.first?.id, "a")
    }
}

extension StreamCatalogTests {
    private func entry(id: String = "good", type: String = "direct_audio") -> [String: Any] {
        ["id": id, "displayName": id, "subgenre": "lofi", "type": type,
         "url": "https://example.com/radio.pls", "videoId": "jfKfPfyJRdk",
         "channelLiveUrl": "https://www.youtube.com/@station/live",
         "attribution": ["artist": "Artist", "website": "https://example.com"],
         "description": "Radio", "providerLabel": "Radio"]
    }

    private func catalogData(_ entries: [[String: Any]], version: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schemaVersion": version, "defaultStreamId": "good", "streams": entries
        ])
    }

    func test_rejectsEmptyCatalog() throws {
        XCTAssertThrowsError(try StreamCatalog.decode(from: catalogData([]))) {
            XCTAssertEqual($0 as? StreamCatalog.ValidationError, .noUsableStreams)
        }
    }

    func test_rejectsAllMalformedCatalog() throws {
        XCTAssertThrowsError(try StreamCatalog.decode(from: catalogData([["id": "broken"]]))) {
            XCTAssertEqual($0 as? StreamCatalog.ValidationError, .noUsableStreams)
        }
    }

    func test_rejectsUnsupportedSchemaVersion() throws {
        XCTAssertThrowsError(try StreamCatalog.decode(from: catalogData([entry()], version: 2))) {
            XCTAssertEqual($0 as? StreamCatalog.ValidationError, .unsupportedSchemaVersion(2))
        }
    }

    func test_invalidVideoIdsDropOnlyTheirEntry() throws {
        for videoId in ["", "short", "jfKfPfyJRdkx", "jfKfPfyJRdk\n", "abcdefghij'", "ébcdefghijk"] {
            var bad = entry(id: "bad", type: "youtube_live")
            bad["videoId"] = videoId
            let catalog = try StreamCatalog.decode(from: catalogData([bad, entry()]))
            XCTAssertEqual(catalog.streams.map(\.id), ["good"], videoId)
        }
    }

    func test_nonHTTPSURLsDropOnlyTheirEntry() throws {
        for scheme in ["http", "file", "javascript", "custom"] {
            for field in ["url", "channelLiveUrl", "website"] {
                var bad = entry(id: "bad", type: field == "channelLiveUrl" ? "youtube_live" : "direct_audio")
                if field == "website" {
                    bad["attribution"] = ["artist": "Artist", "website": "\(scheme)://example.com"]
                } else {
                    bad[field] = "\(scheme)://example.com/radio.pls"
                }
                let catalog = try StreamCatalog.decode(from: catalogData([bad, entry()]))
                XCTAssertEqual(catalog.streams.map(\.id), ["good"], "\(scheme) \(field)")
            }
        }
    }

    private func isSupportedDirectAudioURL(_ url: URL) -> Bool {
        url.host?.isEmpty == false && ["", "pls", "m3u", "m3u8"].contains(url.pathExtension.lowercased())
    }

    func test_strictCatalogAcceptsOnlySupportedDirectAudioPaths() {
        for path in ["radio.pls", "radio.m3u", "radio.m3u8", "live", "RADIO.M3U?token=value"] {
            XCTAssertTrue(isSupportedDirectAudioURL(URL(string: "https://example.com/\(path)")!), path)
        }
        XCTAssertFalse(isSupportedDirectAudioURL(URL(string: "https://example.com/radio.xspf")!))
    }

    func test_shippedCatalogIsStrictlyValid() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/streams.json"))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try XCTUnwrap(raw["streams"] as? [[String: Any]])
        let catalog = try StreamCatalog.decode(from: data)
        XCTAssertEqual(catalog.streams.count, entries.count)
        XCTAssertFalse(catalog.streams.isEmpty)
        XCTAssertEqual(Set(catalog.streams.map(\.id)).count, entries.count)
        XCTAssertNotNil(catalog.stream(withId: catalog.defaultStreamId))
        XCTAssertEqual(try StreamCatalog.loadBundled(), catalog)
        for stream in catalog.streams {
            XCTAssertEqual(stream.attribution.website.scheme?.lowercased(), "https")
            switch stream.type {
            case let .youtubeLive(videoId, channelURL, _):
                XCTAssertEqual(videoId.count, 11)
                XCTAssertNotNil(videoId.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression))
                XCTAssertEqual(channelURL.scheme?.lowercased(), "https")
            case let .directAudio(url):
                XCTAssertEqual(url.scheme?.lowercased(), "https")
                // PLS, M3U, HLS and extensionless audio endpoints are supported.
                XCTAssertTrue(isSupportedDirectAudioURL(url))
            }
        }
    }
}

extension StreamCatalogTests {
    private func withCache(_ body: (URL) throws -> Void) throws {
        // XCTest's per-user temporary directory is outside the worker sandbox.
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("streams.json"))
    }

    private func response(_ data: Data, status: Int = 200) -> StreamCatalog.Fetch {
        { request, done in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)
            done(data, response)
        }
    }

    private func rejectedCatalogs() throws -> [Data] {
        try [catalogData([]), catalogData([["id": "broken"]]), catalogData([entry()], version: 2)]
    }

    func test_refreshCreatesCacheDirectoryOnlyForAcceptedResponse() throws {
        let data = try catalogData([entry()])
        try withCache { baseURL in
            let cacheURL = baseURL.deletingLastPathComponent()
                .appendingPathComponent("missing/streams.json")
            let directory = cacheURL.deletingLastPathComponent()
            for status in [503, 200] {
                let refreshed = expectation(description: "refresh status \(status)")
                StreamCatalog.refreshRemoteInBackground(cacheURL: cacheURL, fetch: response(data, status: status)) { _ in
                    refreshed.fulfill()
                }
                wait(for: [refreshed], timeout: 2)
                XCTAssertEqual(FileManager.default.fileExists(atPath: directory.path), status == 200)
            }
            XCTAssertEqual(try Data(contentsOf: cacheURL), data)
        }
    }

    func test_refreshReplacesCacheWithoutMutatingExistingReader() throws {
        let original = try catalogData([entry(id: "original")])
        let replacement = try catalogData([entry()])
        try withCache { cacheURL in
            try original.write(to: cacheURL)
            let reader = try FileHandle(forReadingFrom: cacheURL)
            defer { try? reader.close() }
            let refreshed = expectation(description: "cache replaced")
            StreamCatalog.refreshRemoteInBackground(cacheURL: cacheURL, fetch: response(replacement)) { _ in
                refreshed.fulfill()
            }
            wait(for: [refreshed], timeout: 2)
            XCTAssertEqual(try Data(contentsOf: cacheURL), replacement)
            XCTAssertEqual(try reader.readToEnd(), original)
        }
    }

    func test_launchResponseDeterminesImmediateNetworkRecoveryEligibility() throws {
        let data = try catalogData([entry()])
        let updated = try StreamCatalog.decode(from: data)
        for status in [nil, 200, 503] as [Int?] {
            try withCache { cacheURL in
                let center = NotificationCenter()
                var fetches = 0
                let scheduler = CatalogRefreshScheduler(notificationCenter: center,
                    now: { Date(timeIntervalSince1970: 0) }, refresh: { done in
                        fetches += 1
                        done(.answered(updated))
                    }, onUpdate: { _, _ in })
                let completed = expectation(description: "launch response recorded")
                _ = StreamCatalog.loadAtLaunch(cacheURL: cacheURL, fetch: { request, done in
                    fetches += 1
                    let response = status.flatMap {
                        HTTPURLResponse(url: request.url!, statusCode: $0, httpVersion: nil, headerFields: nil)
                    }
                    done(response == nil ? nil : data, response)
                }) { _, result in
                    XCTAssertEqual(result, status == nil ? .noAnswer : .answered(status == 200 ? updated : nil))
                    scheduler.launchRefreshCompleted(result)
                    completed.fulfill()
                }
                wait(for: [completed], timeout: 2)
                center.post(name: .codeFMNetworkCameBack, object: nil)
                XCTAssertEqual(fetches, status == nil ? 2 : 1)
                center.post(name: .codeFMNetworkCameBack, object: nil)
                XCTAssertEqual(fetches, status == nil ? 2 : 1)
            }
        }
    }

    func test_rejectedCachesFallBackToBundleAndFailedRefreshKeepsIt() throws {
        let bundled = try StreamCatalog.loadBundled()
        for data in try rejectedCatalogs() {
            try withCache { cacheURL in
                try data.write(to: cacheURL)
                try FileManager.default.setAttributes([.modificationDate: Date.distantFuture], ofItemAtPath: cacheURL.path)
                let refreshed = expectation(description: "failed refresh retains bundle")
                let catalog = StreamCatalog.loadAtLaunch(cacheURL: cacheURL, fetch: response(data)) { updated, result in
                    XCTAssertEqual(result, .answered(nil))
                    XCTAssertEqual(updated.streams.map(\.id), bundled.streams.map(\.id))
                    refreshed.fulfill()
                }
                XCTAssertEqual(catalog.streams.map(\.id), bundled.streams.map(\.id))
                wait(for: [refreshed], timeout: 2)
            }
        }
    }

    func test_rejectedRefreshReportsFailureWithoutOverwritingCache() throws {
        let original = try catalogData([entry()])
        for data in try rejectedCatalogs() {
            try withCache { cacheURL in
                try original.write(to: cacheURL)
                let refreshed = expectation(description: "rejected refresh")
                StreamCatalog.refreshRemoteInBackground(cacheURL: cacheURL, fetch: response(data)) { updated in
                    XCTAssertEqual(updated, .answered(nil))
                    refreshed.fulfill()
                }
                wait(for: [refreshed], timeout: 2)
                XCTAssertEqual(try Data(contentsOf: cacheURL), original)
                try FileManager.default.removeItem(at: cacheURL)
                let uncached = expectation(description: "rejected refresh creates no cache")
                StreamCatalog.refreshRemoteInBackground(cacheURL: cacheURL, fetch: response(data)) { updated in
                    XCTAssertEqual(updated, .answered(nil))
                    uncached.fulfill()
                }
                wait(for: [uncached], timeout: 2)
                XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path))
            }
        }
    }

    func test_validRefreshCachesResponseAndNextLaunchUsesIt() throws {
        let data = try catalogData([entry()])
        try withCache { cacheURL in
            let refreshed = expectation(description: "valid refresh")
            StreamCatalog.refreshRemoteInBackground(cacheURL: cacheURL, fetch: response(data)) { updated in
                XCTAssertEqual(updated.catalog?.streams.map(\.id), ["good"])
                refreshed.fulfill()
            }
            wait(for: [refreshed], timeout: 2)
            XCTAssertEqual(try Data(contentsOf: cacheURL), data)
            try FileManager.default.setAttributes([.modificationDate: Date.distantFuture], ofItemAtPath: cacheURL.path)
            let retained = expectation(description: "failed refresh retains cache")
            let catalog = StreamCatalog.loadAtLaunch(cacheURL: cacheURL, fetch: response(data, status: 500)) { updated, result in
                XCTAssertEqual(result, .answered(nil))
                XCTAssertEqual(updated.streams.map(\.id), ["good"])
                retained.fulfill()
            }
            XCTAssertEqual(catalog.streams.map(\.id), ["good"])
            XCTAssertEqual(DefaultStreamResolver.resolve(catalog: catalog, userDefaultId: "missing").id, "good")
            XCTAssertEqual(DefaultStreamResolver.resolve(catalog: catalog, userDefaultId: "random").id, "good")
            XCTAssertEqual(RandomPicker.pick(from: catalog).id, "good")
            XCTAssertNil(RandomPicker.pick(from: catalog, excluding: ["good"]))
            wait(for: [retained], timeout: 2)
        }
    }
}
