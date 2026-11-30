import XCTest
@testable import CodeFM

final class StreamHealthRecoveryTests: XCTestCase {
    func test_noAnswerPreservesAvailableAndUnavailableHealth() {
        for initiallyUnavailable in [false, true] {
            for status in [nil, 429, 500, 503] as [Int?] {
                let loader = HealthRequestLoader()
                let monitor = StreamHealthMonitor(loadRequest: loader.load)
                let stream = audio("station")
                if initiallyUnavailable { monitor.markUnavailable(stream.id) }
                monitor.recheck(stream)
                loader.complete(0, status: status)
                XCTAssertEqual(monitor.unavailableIds, initiallyUnavailable ? [stream.id] : [])
            }
        }
    }

    func test_definiteResponsesChangeHealth() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stream = audio("station")
        for status in [200, 400, 403, 404, 410] {
            monitor.recheck(stream)
            loader.complete(loader.requests.count - 1, status: status, body: "not a playlist")
            XCTAssertEqual(monitor.unavailableIds, [stream.id])
            monitor.recheck(stream)
            loader.complete(loader.requests.count - 1, status: 200)
            XCTAssertEqual(monitor.unavailableIds, [])
        }
    }

    func test_olderProbeCannotOverwriteNewerSuccess() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stream = audio("station")
        monitor.recheck(stream)
        monitor.recheck(stream)
        loader.complete(1, status: 200)
        loader.complete(0, status: 404)
        XCTAssertEqual(monitor.unavailableIds, [])
    }

    func test_olderProbeCannotOverwriteNewerFailure() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stream = audio("station")
        monitor.recheck(stream)
        monitor.recheck(stream)
        loader.complete(1, status: 404)
        loader.complete(0, status: 200)
        XCTAssertEqual(monitor.unavailableIds, [stream.id])
    }

    func test_noAnswerDoesNotSupersedeOlderDefiniteFailure() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stream = audio("station")
        monitor.recheck(stream)
        monitor.recheck(stream)
        loader.complete(1, status: nil)
        loader.complete(0, status: 404)
        XCTAssertEqual(monitor.unavailableIds, [stream.id])
    }

    func test_olderDefiniteSuccessRecoversStationAfterNewerNoAnswer() {
        for status in [nil, 429] as [Int?] {
            let center = NotificationCenter()
            let loader = HealthRequestLoader()
            let monitor = StreamHealthMonitor(notificationCenter: center, loadRequest: loader.load)
            let stream = audio("station")
            monitor.markUnavailable(stream.id)
            monitor.checkAll(catalog: catalog([stream]))
            monitor.recheck(stream)
            loader.complete(1, status: status)
            XCTAssertEqual(monitor.unavailableIds, [stream.id])
            loader.complete(0, status: 200)
            XCTAssertEqual(monitor.unavailableIds, [])
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(loader.requests.count, 2)
        }
    }

    func test_playerReportsStillOutrankInFlightProbes() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stream = audio("station")
        monitor.recheck(stream)
        monitor.markAvailable(stream.id)
        loader.complete(0, status: 404)
        XCTAssertEqual(monitor.unavailableIds, [])
        monitor.recheck(stream)
        monitor.markUnavailable(stream.id)
        loader.complete(1, status: 200)
        XCTAssertEqual(monitor.unavailableIds, [stream.id])
    }

    func test_refreshProbesOnlyNewOrChangedPlaybackDefinitions() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let launch = catalog([audio("unchanged"), audio("changed"), youtube(fallback: true), audio("removed")])
        monitor.checkAll(catalog: launch)
        XCTAssertEqual(loader.requests.count, 4)

        // loadAtLaunch returns the same catalog after a failed remote refresh.
        monitor.checkUpdatedCatalog(launch)
        XCTAssertEqual(loader.requests.count, 4)
        let updated = catalog([
            audio("unchanged", name: "Renamed"), audio("changed", url: "https://example.com/new.pls"),
            youtube(fallback: false), audio("added")
        ])
        monitor.checkUpdatedCatalog(updated)
        XCTAssertEqual(loader.requests.dropFirst(4).map { $0.url!.absoluteString }, [
            "https://example.com/new.pls", "https://www.youtube.com/watch?v=current", "https://example.com/added.pls"
        ])
        monitor.checkUpdatedCatalog(updated)
        XCTAssertEqual(loader.requests.count, 7)
    }

    func test_replacedDefinitionRejectsOldResultEvenBeforeReplacementFinishes() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        monitor.checkAll(catalog: catalog([audio("station")]))
        monitor.checkUpdatedCatalog(catalog([audio("station", url: "https://example.com/new.pls")]))
        loader.complete(0, status: 404)
        XCTAssertEqual(monitor.unavailableIds, [])
        loader.complete(1, status: 404)
        XCTAssertEqual(monitor.unavailableIds, ["station"])
    }

    func test_recoveryRetriesOnlyCurrentUnavailableAndUnansweredStations() {
        for signal in [Notification.Name.codeFMNetworkCameBack, .codeFMDidWake] {
            let center = NotificationCenter()
            let loader = HealthRequestLoader()
            let monitor = StreamHealthMonitor(notificationCenter: center, loadRequest: loader.load)
            monitor.checkAll(catalog: catalog([audio("live"), audio("offline"), audio("unknown"), audio("removed")]))
            loader.complete(0, status: 200)
            loader.complete(1, status: 404)
            loader.complete(2, status: nil)
            loader.complete(3, status: 404)
            monitor.checkUpdatedCatalog(catalog([audio("live"), audio("offline"), audio("unknown")]))
            center.post(name: signal, object: nil)
            XCTAssertEqual(loader.requests.dropFirst(4).map { $0.url!.lastPathComponent }, ["offline.pls", "unknown.pls"])
            loader.complete(4, status: 200)
            loader.complete(5, status: 200)
            let currentStreams = [audio("live"), audio("offline"), audio("unknown")]
            XCTAssertEqual(monitor.available(in: currentStreams).map(\.id), ["live", "offline", "unknown"])
            center.post(name: signal, object: nil)
            XCTAssertEqual(loader.requests.count, 6)
        }
    }

    func test_oldNoAnswerCannotScheduleRetryAfterNewerSuccess() {
        let center = NotificationCenter()
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(notificationCenter: center, loadRequest: loader.load)
        let stream = audio("station")
        monitor.checkAll(catalog: catalog([stream]))
        monitor.recheck(stream)
        loader.complete(1, status: 200)
        loader.complete(0, status: nil)
        center.post(name: .codeFMNetworkCameBack, object: nil)
        XCTAssertEqual(loader.requests.count, 2)
        XCTAssertEqual(monitor.unavailableIds, [])
    }

    func test_offlineLaunchKeepsUnansweredStationsVisibleWithoutReplacingFailedPick() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stations = catalog([audio("first"), audio("second")])
        monitor.checkAll(catalog: stations)
        loader.complete(0, status: nil)
        loader.complete(1, status: nil)
        monitor.markUnavailable("first")
        XCTAssertEqual(monitor.noAnswerIds, ["first", "second"])
        XCTAssertEqual(monitor.available(in: stations.streams).map(\.id), ["second"])
        XCTAssertNil(RandomLaunchPolicy.replacement(
            in: stations, currentStreamId: "first", unavailableIds: monitor.unavailableIds,
            noAnswerIds: monitor.noAnswerIds, isProvisional: true
        ))

        monitor.recheck(stations.streams[1])
        loader.complete(2, status: 200)
        XCTAssertEqual(monitor.noAnswerIds, ["first"])
        XCTAssertEqual(RandomLaunchPolicy.replacement(
            in: stations, currentStreamId: "first", unavailableIds: monitor.unavailableIds,
            noAnswerIds: monitor.noAnswerIds, isProvisional: true
        )?.id, "second")
    }

    func test_provisionalReplacementCanUseStationWhoseProbeHasNotFinished() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stations = catalog([audio("first"), audio("pending")])
        monitor.checkAll(catalog: stations)
        loader.complete(0, status: nil)
        monitor.markUnavailable("first")
        XCTAssertEqual(monitor.noAnswerIds, ["first"])
        XCTAssertEqual(RandomLaunchPolicy.replacement(
            in: stations, currentStreamId: "first", unavailableIds: monitor.unavailableIds,
            noAnswerIds: monitor.noAnswerIds, isProvisional: true
        )?.id, "pending")
    }

    func test_youtubeFallbackRequiresTwoDefiniteFailuresToHideStation() {
        for statuses in [(nil, 404), (404, nil), (503, 404), (429, 404), (404, 404)] as [(Int?, Int?)] {
            let loader = HealthRequestLoader()
            let monitor = StreamHealthMonitor(loadRequest: loader.load)
            monitor.recheck(youtube(fallback: true))
            loader.complete(0, status: statuses.0, body: "ended")
            XCTAssertEqual(loader.requests.count, 2)
            XCTAssertEqual(loader.requests[1].url!.absoluteString, "https://www.youtube.com/@station/live")
            loader.complete(1, status: statuses.1, body: "ended")
            XCTAssertEqual(monitor.unavailableIds, statuses.0 == 404 && statuses.1 == 404 ? ["youtube"] : [])
        }
    }

    func test_youtubeFallbackCanRecoverAfterNoAnswer() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        monitor.markUnavailable("youtube")
        monitor.recheck(youtube(fallback: true))
        loader.complete(0, status: nil)
        loader.complete(1, status: 200, body: #"{"playabilityStatus":{"status":"OK"},"isLive":true}"#)
        XCTAssertEqual(monitor.unavailableIds, [])
    }

    func test_youtubeWithoutFallbackKeepsHealthOnNoAnswerAndUsesExistingPredicate() {
        let loader = HealthRequestLoader()
        let monitor = StreamHealthMonitor(loadRequest: loader.load)
        let stream = youtube(fallback: false)
        monitor.recheck(stream)
        loader.complete(0, status: nil)
        XCTAssertEqual(loader.requests.count, 1)
        XCTAssertEqual(monitor.unavailableIds, [])
        monitor.recheck(stream)
        loader.complete(1, status: 200, body: #"{"playabilityStatus":{"status":"OK"},"isLive":false}"#)
        XCTAssertEqual(monitor.unavailableIds, ["youtube"])
        monitor.recheck(stream)
        loader.complete(2, status: 200, body: #"{"playabilityStatus":{"status":"OK"},"isLiveContent":true}"#)
        XCTAssertEqual(monitor.unavailableIds, [])
    }

    func test_loginRequiredPreservesHealthUnlessFallbackProvesLive() {
        let login = #"{"playabilityStatus": {"status": "LOGIN_REQUIRED", "reason": "Sign in to confirm you’re not a bot"}}"#
        let ended = #"{"playabilityStatus":{"status":"ERROR"}}"#
        let live = #"{"playabilityStatus":{"status":"OK"},"isLive":true}"#
        for initiallyUnavailable in [false, true] {
            for pages in [[login], [login, ended], [ended, login], [login, live]] {
                let loader = HealthRequestLoader()
                let monitor = StreamHealthMonitor(loadRequest: loader.load)
                if initiallyUnavailable { monitor.markUnavailable("youtube") }
                monitor.recheck(youtube(fallback: pages.count == 2))
                for (index, page) in pages.enumerated() { loader.complete(index, status: 200, body: page) }
                let recovered = pages.last == live
                XCTAssertEqual(monitor.unavailableIds, initiallyUnavailable && !recovered ? ["youtube"] : [])
                XCTAssertEqual(monitor.noAnswerIds, recovered ? [] : ["youtube"])
            }
        }
    }

    func test_consentOrBotPagePreservesHealthForWatchAndLiveFallback() {
        let blockedPage = "<html><title>Before you continue to YouTube</title><body>Accept cookies</body></html>"
        let ended = #"{"playabilityStatus":{"status":"ERROR"}}"#
        for initiallyUnavailable in [false, true] {
            for pages in [[blockedPage], [blockedPage, ended], [ended, blockedPage], [blockedPage, blockedPage]] {
                let loader = HealthRequestLoader()
                let monitor = StreamHealthMonitor(loadRequest: loader.load)
                if initiallyUnavailable { monitor.markUnavailable("youtube") }
                monitor.recheck(youtube(fallback: pages.count == 2))
                for (index, page) in pages.enumerated() { loader.complete(index, status: 200, body: page) }
                XCTAssertEqual(monitor.unavailableIds, initiallyUnavailable ? ["youtube"] : [])
                XCTAssertEqual(monitor.noAnswerIds, ["youtube"])
            }
        }
    }

    func test_directAudioSupportsEveryPlaybackFormat() {
        let fixtures: [(String, String, [String: String])] = [
            ("radio.pls", "[playlist]\nFile1=https://example.com/live", [:]),
            ("radio.m3u", "https://example.com/live\n", [:]),
            ("radio.m3u8", "#EXTM3U\n#EXT-X-TARGETDURATION:10\nsegment.ts", [:]),
            ("live", "", ["Content-Type": "audio/mpeg"]),
            ("live.ogg", "", ["Content-Type": "application/ogg"]),
            ("live", "", ["icy-metaint": "16000"])
        ]
        for (path, body, headers) in fixtures {
            let stream = audio("station", url: "https://example.com/\(path)")
            let monitor = StreamHealthMonitor(loadRequest: { request, done in
                done(Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                     httpVersion: nil, headerFields: headers), nil)
            })
            monitor.markUnavailable(stream.id)
            monitor.recheck(stream)
            XCTAssertEqual(monitor.unavailableIds, [], path)
            XCTAssertEqual(monitor.noAnswerIds, [], path)
        }
    }

    private func catalog(_ streams: [CodeFM.Stream]) -> StreamCatalog {
        StreamCatalog(schemaVersion: 1, defaultStreamId: streams[0].id, streams: streams)
    }

    private func youtube(fallback: Bool) -> CodeFM.Stream {
        CodeFM.Stream(
            id: "youtube", displayName: "YouTube", subgenre: .ambient,
            type: .youtubeLive(videoId: "current", channelLiveUrl: URL(string: "https://www.youtube.com/@station/live")!,
                               liveFallback: fallback),
            attribution: Attribution(artist: "Artist", website: URL(string: "https://example.com")!),
            description: "Description", providerLabel: "Provider"
        )
    }

    private func audio(_ id: String, url: String? = nil, name: String = "Station") -> CodeFM.Stream {
        CodeFM.Stream(
            id: id, displayName: name, subgenre: .ambient,
            type: .directAudio(url: URL(string: url ?? "https://example.com/\(id).pls")!),
            attribution: Attribution(artist: "Artist", website: URL(string: "https://example.com")!),
            description: "Description", providerLabel: "Provider"
        )
    }
}

private final class HealthRequestLoader {
    var requests: [URLRequest] = []
    var completions: [StreamHealthMonitor.RequestCompletion] = []

    func load(_ request: URLRequest, completion: @escaping StreamHealthMonitor.RequestCompletion) {
        requests.append(request)
        completions.append(completion)
    }

    func complete(_ index: Int, status: Int?, body: String = "[playlist]\nFile1=https://example.com/live") {
        let response = status.flatMap {
            HTTPURLResponse(url: requests[index].url!, statusCode: $0, httpVersion: nil, headerFields: nil)
        }
        completions[index](status == nil ? nil : Data(body.utf8), response,
                           status == nil ? URLError(.notConnectedToInternet) : nil)
    }
}
