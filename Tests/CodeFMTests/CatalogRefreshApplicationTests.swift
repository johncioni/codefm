import AppKit
import XCTest
@testable import CodeFM

final class CatalogRefreshApplicationTests: XCTestCase {
    private let triggers: [CatalogRefreshTrigger] = [.launch, .stationOffline, .periodic, .wake, .networkRecovery]

    @MainActor
    func test_offlineReloadAndRemovalRespectRefreshTrigger() async {
        for (trigger, allowedPlays) in [(CatalogRefreshTrigger.launch, 1), (.stationOffline, 1),
                                       (.periodic, 0), (.wake, 0), (.networkRecovery, 0)] {
            for removesCurrent in [false, true] {
                for provisional in [false, true] {
                    // An established station's removal still needs an active attempt.
                    let expected = removesCurrent && !provisional ? 0 : allowedPlays
                    checkRefresh(trigger: trigger, state: .offline, removesCurrent: removesCurrent,
                                 provisional: provisional, expectedPlays: expected)
                }
            }
        }
    }

    @MainActor
    func test_activePlaybackKeepsExistingReloadAndRemovalRules() async {
        for trigger in triggers {
            for state in [PlayerState.loading, .playing] {
                for removesCurrent in [false, true] {
                    checkRefresh(trigger: trigger, state: state, removesCurrent: removesCurrent,
                                 provisional: false, expectedPlays: 1)
                }
            }
        }
    }

    @MainActor
    func test_sleepBeforeCatalogArrivesPreventsAutoplayForEveryTrigger() async {
        for trigger in triggers {
            for removesCurrent in [false, true] {
                checkRefresh(trigger: trigger, state: .offline, removesCurrent: removesCurrent,
                             provisional: true, expectedPlays: 0, sleepBeforeRefresh: true)
            }
        }
    }

    @MainActor
    private func checkRefresh(trigger: CatalogRefreshTrigger, state: PlayerState, removesCurrent: Bool,
                              provisional: Bool, expectedPlays: Int, sleepBeforeRefresh: Bool = false) {
        _ = NSApplication.shared
        let initial = station(id: "current", videoId: "old")
        let refreshed = station(id: removesCurrent ? "replacement" : "current", videoId: "new")
        let center = NotificationCenter()
        var sources: [CatalogApplicationSource] = []
        let player = StreamPlayer(initialStream: initial, notificationCenter: center, sourceFactory: { _ in
            let source = CatalogApplicationSource()
            sources.append(source)
            return source
        })
        // A detached item avoids contacting the system menubar in the worker sandbox.
        let controller = StatusBarController(streamPlayer: player, catalog: catalog(initial),
                                             isLaunchStreamProvisional: provisional, statusItem: NSStatusItem())
        player.togglePlayback()
        sources[0].state = state
        XCTAssertTrue(player.wantsPlayback)
        if sleepBeforeRefresh { center.post(name: .codeFMWillSleep, object: nil) }
        controller.applyUpdatedCatalog(catalog(refreshed), trigger: trigger)
        // A repeated catalog response must not start another attempt.
        controller.applyUpdatedCatalog(catalog(refreshed), trigger: trigger)
        XCTAssertEqual(player.currentStream.id, refreshed.id)
        XCTAssertEqual(player.currentStream.type, refreshed.type)
        XCTAssertEqual(sources.map(\.playCount), [1, expectedPlays], "\(trigger), \(state), removal=\(removesCurrent)")
        XCTAssertEqual(player.state, expectedPlays == 0 ? .stopped : .playing)
    }

    private func station(id: String, videoId: String) -> CodeFM.Stream {
        CodeFM.Stream(id: id, displayName: "Station", subgenre: .lofi,
                      type: .youtubeLive(videoId: videoId, channelLiveUrl: URL(string: "https://www.youtube.com/@station/live")!,
                                         liveFallback: false),
                      attribution: Attribution(artist: "Artist", website: URL(string: "https://example.com")!),
                      description: "Music", providerLabel: "Provider")
    }

    private func catalog(_ stream: CodeFM.Stream) -> StreamCatalog {
        StreamCatalog(schemaVersion: 1, defaultStreamId: stream.id, streams: [stream])
    }
}

private final class CatalogApplicationSource: StreamSource {
    var state: PlayerState = .stopped
    var onStateChange: ((PlayerState) -> Void)?
    var volume: Float = 1
    var playCount = 0
    func play() { playCount += 1; state = .playing }
    func stop() { state = .stopped }
    func dispose() {}
}
