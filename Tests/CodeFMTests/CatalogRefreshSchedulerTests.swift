import XCTest
@testable import CodeFM

final class CatalogRefreshSchedulerTests: XCTestCase {
    @MainActor
    func test_noHTTPAnswerAllowsImmediateNetworkRecoveryRetry() async throws {
        let updated = try StreamCatalog.loadBundled()
        for wakeInsteadOfOffline in [false, true] {
            var now = Date(timeIntervalSince1970: 0)
            let center = NotificationCenter()
            var fetches = 0
            var applied: [StreamCatalog] = []
            var appliedTriggers: [CatalogRefreshTrigger] = []
            let scheduler = CatalogRefreshScheduler(notificationCenter: center, now: { now }, refresh: { done in
                fetches += 1
                done(fetches == 1 ? .noAnswer : .answered(updated))
            }, onUpdate: { catalog, trigger in
                applied.append(catalog)
                appliedTriggers.append(trigger)
            })
            scheduler.launchRefreshCompleted(.answered(updated))
            now.addTimeInterval(900)
            if wakeInsteadOfOffline {
                center.post(name: .codeFMDidWake, object: nil)
            } else {
                scheduler.stationWentOffline()
            }
            XCTAssertEqual(fetches, 1)
            XCTAssertEqual(applied, [])
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(fetches, 2)
            XCTAssertEqual(applied, [updated])
            XCTAssertEqual(appliedTriggers, [.networkRecovery])
            center.post(name: .codeFMNetworkCameBack, object: nil)
            XCTAssertEqual(fetches, 2, "The successful retry now holds the window")
        }
    }

    @MainActor
    func test_allTriggersShareRateLimitForHTTPResponses() async throws {
        var now = Date(timeIntervalSince1970: 0)
        let center = NotificationCenter()
        var fetches = 0
        var applied: [StreamCatalog] = []
        var appliedTriggers: [CatalogRefreshTrigger] = []
        let updated = try StreamCatalog.loadBundled()
        let scheduler = CatalogRefreshScheduler(notificationCenter: center, now: { now }, refresh: { done in
            fetches += 1
            done(.answered(fetches == 2 ? nil : updated))
        }, onUpdate: { catalog, trigger in
                applied.append(catalog)
                appliedTriggers.append(trigger)
            })

        scheduler.launchRefreshCompleted(.answered(updated))
        scheduler.stationWentOffline()
        center.post(name: .codeFMNetworkCameBack, object: nil)
        center.post(name: .codeFMDidWake, object: nil)
        XCTAssertEqual(fetches, 0, "Launch refresh counts toward the rate limit")
        now.addTimeInterval(899)
        scheduler.stationWentOffline()
        XCTAssertEqual(fetches, 0)
        now.addTimeInterval(1)
        scheduler.stationWentOffline()
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(applied, [updated])
        center.post(name: .codeFMDidWake, object: nil)
        center.post(name: .codeFMNetworkCameBack, object: nil)
        XCTAssertEqual(fetches, 1)

        now.addTimeInterval(900)
        center.post(name: .codeFMNetworkCameBack, object: nil)
        XCTAssertEqual(fetches, 2)
        XCTAssertEqual(applied, [updated], "Failed refresh must not apply a catalog")
        scheduler.stationWentOffline()
        XCTAssertEqual(fetches, 2, "Rejected HTTP responses also consume the limit")
        now.addTimeInterval(900)
        center.post(name: .codeFMDidWake, object: nil)
        XCTAssertEqual(fetches, 3)
        XCTAssertEqual(applied, [updated, updated])

        now.addTimeInterval(6 * 60 * 60)
        XCTAssertEqual(scheduler.timer?.timeInterval, 6 * 60 * 60)
        scheduler.timer?.fire()
        XCTAssertEqual(fetches, 4)
        XCTAssertEqual(applied, [updated, updated, updated])
        XCTAssertEqual(appliedTriggers, [.stationOffline, .wake, .periodic])
    }

    @MainActor
    func test_inFlightRefreshCannotOverlapAndObserversAreRemoved() async {
        var now = Date(timeIntervalSince1970: 0)
        let center = NotificationCenter()
        var completions: [(StreamCatalog.RefreshResult) -> Void] = []
        var scheduler: CatalogRefreshScheduler? = CatalogRefreshScheduler(
            notificationCenter: center, now: { now }, refresh: { completions.append($0) }, onUpdate: { _, _ in
                XCTFail("Failed refresh must not update")
            })
        scheduler?.launchRefreshCompleted(.noAnswer)
        now.addTimeInterval(900)
        scheduler?.stationWentOffline()
        now.addTimeInterval(900)
        center.post(name: .codeFMDidWake, object: nil)
        XCTAssertEqual(completions.count, 1)
        completions[0](.noAnswer)
        center.post(name: .codeFMNetworkCameBack, object: nil)
        XCTAssertEqual(completions.count, 2)
        let timer = scheduler?.timer
        scheduler = nil
        XCTAssertEqual(timer?.isValid, false)
        now.addTimeInterval(900)
        center.post(name: .codeFMDidWake, object: nil)
        XCTAssertEqual(completions.count, 2)
        completions[1](.noAnswer)
    }

    @MainActor
    func test_catalogRefreshKeepsPlaybackIntentButSleepEndsIt() async throws {
        for sleepBeforeCompletion in [false, true] {
            var now = Date(timeIntervalSince1970: 0)
            let center = NotificationCenter()
            let initial = try StreamCatalog.loadBundled().streams[0]
            let updated = CodeFM.Stream(id: initial.id, displayName: initial.displayName, subgenre: initial.subgenre,
                                    type: .directAudio(url: URL(string: "https://example.com/new-stream")!),
                                    attribution: initial.attribution, description: initial.description,
                                    providerLabel: initial.providerLabel)
            var sources: [RefreshStreamSource] = []
            let player = StreamPlayer(initialStream: initial, notificationCenter: center, sourceFactory: { _ in
                let source = RefreshStreamSource()
                sources.append(source)
                return source
            })
            var completion: ((StreamCatalog.RefreshResult) -> Void)?
            let scheduler = CatalogRefreshScheduler(notificationCenter: center, now: { now }, refresh: { completion = $0 },
                                                    onUpdate: { catalog, _ in player.refresh(with: catalog.streams[0]) })
            scheduler.launchRefreshCompleted(.noAnswer)
            player.togglePlayback()
            sources[0].state = .offline
            now.addTimeInterval(900)
            scheduler.stationWentOffline()
            if sleepBeforeCompletion { center.post(name: .codeFMWillSleep, object: nil) }
            completion?(.answered(StreamCatalog(schemaVersion: 1, defaultStreamId: updated.id, streams: [updated])))
            center.post(name: .codeFMDidWake, object: nil)
            XCTAssertEqual(player.currentStream.type, updated.type)
            XCTAssertEqual(sources.count, 2)
            XCTAssertEqual(sources[1].playCount, sleepBeforeCompletion ? 0 : 1)
            XCTAssertEqual(player.state, sleepBeforeCompletion ? .stopped : .playing)
            XCTAssertEqual(player.wantsPlayback, !sleepBeforeCompletion)
        }
    }
}

private final class RefreshStreamSource: StreamSource {
    var state: PlayerState = .stopped
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    var playCount = 0
    func play() { playCount += 1; state = .playing }
    func stop() { state = .stopped }
    func dispose() {}
}
