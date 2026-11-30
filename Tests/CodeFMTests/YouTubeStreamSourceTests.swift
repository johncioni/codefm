import AppKit
import WebKit
import XCTest
@testable import CodeFM

final class YouTubeStreamSourceTests: XCTestCase {
    @MainActor
    func test_notLiveWithoutFallbackGoesOfflineWithoutPublishingPlaying() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        var states: [PlayerState] = []
        source.onStateChange = { states.append($0) }
        source.play()
        source.handlePlayerMessage(["type": "ready"], from: views[0])
        source.handlePlayerMessage(["type": "notLive"], from: views[0])
        XCTAssertEqual(source.state, .offline)
        XCTAssertEqual(states, [.loading, .offline])
        XCTAssertNil(views[0].window)
    }

    @MainActor
    func test_notLiveUsesChannelFallbackWithoutSendingAnotherStop() async {
        for resolvedId: String? in [nil, "newvideo123"] {
            var views: [SilentWebView] = []
            var completion: ((String?) -> Void)?
            var lookups = 0
            let source = makeSource(liveFallback: true, resolver: { _, callback in
                lookups += 1
                completion = callback
            }) { views.append($0) }
            defer { source.dispose() }
            var states: [PlayerState] = []
            source.onStateChange = { states.append($0) }
            source.play()
            source.handlePlayerMessage(["type": "ready"], from: views[0])
            let scriptsBeforeReport = views[0].scripts
            source.handlePlayerMessage(["type": "notLive"], from: views[0])
            XCTAssertEqual(lookups, 1)
            XCTAssertEqual(views[0].scripts, scriptsBeforeReport)
            source.handlePlayerMessage(["type": "state", "state": "stopped", "reason": "command"], from: views[0])
            source.handlePlayerMessage(["type": "state", "state": "stopped", "reason": "cued"], from: views[0])
            XCTAssertEqual(states, [.loading])
            XCTAssertFalse(source.isPausedByPlayer)
            completion?(resolvedId)
            if resolvedId != nil {
                XCTAssertEqual(views.count, 2)
                guard views.count == 2 else { continue }
                source.handlePlayerMessage(["type": "ready"], from: views[1])
                XCTAssertEqual(views[1].scripts.last, "window.CodeFMPlayer && window.CodeFMPlayer.play();")
                source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[1])
                XCTAssertEqual(states, [.loading, .playing])
            } else {
                XCTAssertEqual(states, [.loading, .offline])
            }
        }
    }

    @MainActor
    func test_notLiveWithoutPlayRequestPreservesStoppedWithoutLookup() async {
        for liveFallback in [false, true] {
            for stopAfterPlay in [false, true] {
                var views: [SilentWebView] = []
                var lookups = 0
                let source = makeSource(liveFallback: liveFallback, resolver: { _, _ in lookups += 1 }) { views.append($0) }
                defer { source.dispose() }
                source.prefetch()
                source.handlePlayerMessage(["type": "ready"], from: views[0])
                if stopAfterPlay {
                    source.play()
                    source.stop()
                }
                var states: [PlayerState] = []
                source.onStateChange = { states.append($0) }
                let scriptsBeforeReport = views[0].scripts
                source.handlePlayerMessage(["type": "notLive"], from: views[0])
                XCTAssertEqual(source.state, .stopped)
                XCTAssertEqual(states, [])
                XCTAssertEqual(lookups, 0)
                XCTAssertEqual(views[0].scripts, scriptsBeforeReport)
                XCTAssertNotNil(views[0].window)
                source.play()
                XCTAssertEqual(views.count, 1)
                XCTAssertEqual(source.state, .loading)
            }
        }
    }

    @MainActor
    func test_quickStopThenPlayIgnoresCueAndCommandStopsInEitherOrder() async {
        for cueBeforePlay in [false, true] {
            var views: [SilentWebView] = []
            let source = makeSource { views.append($0) }
            defer { source.dispose() }
            source.play()
            source.handlePlayerMessage(["type": "ready"], from: views[0])
            source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[0])
            source.stop()
            let cued: [String: Any] = ["type": "state", "state": "stopped", "reason": "cued"]
            if cueBeforePlay { source.handlePlayerMessage(cued, from: views[0]) }
            var states: [PlayerState] = []
            source.onStateChange = { states.append($0) }
            source.play()
            source.handlePlayerMessage(["type": "state", "state": "stopped", "reason": "command"], from: views[0])
            source.handlePlayerMessage(cued, from: views[0])
            XCTAssertEqual(source.state, .loading)
            XCTAssertEqual(states, [.loading])
            XCTAssertFalse(source.isPausedByPlayer)
            source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[0])
            source.handlePlayerMessage(cued, from: views[0])
            XCTAssertEqual(source.state, .playing)
            XCTAssertEqual(states, [.loading, .playing])
            XCTAssertFalse(source.isPausedByPlayer)
        }
    }

    @MainActor
    func test_cuedStopDoesNotPreventPlaybackTimeout() async throws {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.play()
        let deadline = try XCTUnwrap(source.playbackTimer)
        for reason in ["cued", "command"] {
            source.handlePlayerMessage(["type": "state", "state": "stopped", "reason": reason], from: views[0])
            XCTAssertTrue(source.playbackTimer === deadline)
            XCTAssertTrue(deadline.isValid)
        }
        deadline.fire()
        XCTAssertEqual(source.state, .offline)
        XCTAssertNil(source.playbackTimer)
        XCTAssertFalse(deadline.isValid)
    }

    @MainActor
    func test_selfPauseStillStopsAndPreventsProcessExitAutoplay() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.play()
        source.handlePlayerMessage(["type": "ready"], from: views[0])
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[0])
        source.handlePlayerMessage(["type": "state", "state": "stopped"], from: views[0])
        XCTAssertEqual(source.state, .stopped)
        XCTAssertTrue(source.isPausedByPlayer)
        source.webViewWebContentProcessDidTerminate(views[0])
        XCTAssertEqual(views.count, 1)
        XCTAssertNil(views[0].window)
        XCTAssertEqual(source.state, .stopped)
    }

    @MainActor
    func test_navigationAllowanceIsConsumedAndRearmedOnlyForNewViews() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.prefetch()
        let initial = PlayerNavigationAction(url: "https://codefm.app/", mainFrame: true)
        let embed = PlayerNavigationAction(url: "https://www.youtube.com/embed/abcdefghijk", mainFrame: false)
        func decide(_ action: WKNavigationAction, view: WKWebView) -> [WKNavigationActionPolicy] {
            var decisions: [WKNavigationActionPolicy] = []
            source.webView(view, decidePolicyFor: action) { decisions.append($0) }
            return decisions
        }
        XCTAssertEqual(decide(initial, view: views[0]), [.allow])
        XCTAssertEqual(decide(initial, view: views[0]), [.cancel])
        XCTAssertEqual(decide(embed, view: views[0]), [.allow])
        source.play()
        source.stop()
        XCTAssertEqual(decide(initial, view: views[0]), [.cancel])
        source.play()
        source.playbackTimedOut()
        XCTAssertEqual(source.state, .offline)
        source.play()
        XCTAssertEqual(views.count, 2)
        XCTAssertEqual(decide(initial, view: views[0]), [.cancel])
        XCTAssertEqual(decide(initial, view: views[1]), [.allow])
        source.webViewWebContentProcessDidTerminate(views[1])
        XCTAssertEqual(views.count, 3)
        XCTAssertEqual(decide(initial, view: views[2]), [.allow])
        XCTAssertEqual(decide(initial, view: views[2]), [.cancel])
    }

    @MainActor
    func test_newWindowIsCancelledAndGetsNoWebView() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.prefetch()
        let popup = PlayerNavigationAction(url: "https://www.youtube.com/", mainFrame: nil)
        var decisions: [WKNavigationActionPolicy] = []
        source.webView(views[0], decidePolicyFor: popup) { decisions.append($0) }
        XCTAssertEqual(decisions, [.cancel])
        XCTAssertTrue(views[0].uiDelegate === source)
        XCTAssertNil(source.webView(views[0], createWebViewWith: WKWebViewConfiguration(),
                                    for: popup, windowFeatures: WKWindowFeatures()))
    }

    @MainActor
    func test_prefetchArmsAPIDeadlineAndReadyMessagesDisarmIt() async throws {
        for message in ["apiReady", "ready"] {
            var views: [SilentWebView] = []
            let source = makeSource { views.append($0) }
            defer { source.dispose() }
            XCTAssertNil(source.apiTimer)
            source.prefetch()
            let deadline = try XCTUnwrap(source.apiTimer)
            XCTAssertTrue(deadline.isValid)
            source.handlePlayerMessage(["type": message], from: views[0])
            XCTAssertNil(source.apiTimer)
            XCTAssertFalse(deadline.isValid)
            XCTAssertEqual(source.state, .stopped)
            source.play()
            source.stop()
            XCTAssertNil(source.apiTimer)
        }
    }

    @MainActor
    func test_prefetchDeadlineCannotExpireLaterPlayAttempt() async throws {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.prefetch()
        let prefetchDeadline = try XCTUnwrap(source.apiTimer)
        source.play()
        XCTAssertNil(source.apiTimer)
        XCTAssertFalse(prefetchDeadline.isValid)
        prefetchDeadline.fire()
        source.iframeAPITimedOut()
        XCTAssertEqual(source.state, .loading)
        XCTAssertNotNil(views[0].window)
        source.handlePlayerMessage(["type": "ready"], from: views[0])
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[0])
        XCTAssertEqual(source.state, .playing)
        XCTAssertEqual(views.count, 1)
    }

    @MainActor
    func test_playBuildsViewWithOnlyItsOwnDeadlineAndScriptErrorStillFailsImmediately() async {
        for scriptError in [false, true] {
            var views: [SilentWebView] = []
            let source = makeSource { views.append($0) }
            source.play()
            XCTAssertNil(source.apiTimer)
            if scriptError {
                source.handlePlayerMessage(["type": "apiLoadFailed"], from: views[0])
            } else {
                source.playbackTimedOut()
            }
            XCTAssertEqual(source.state, .offline)
            XCTAssertNil(views[0].window)
            source.dispose()
        }
    }

    @MainActor
    func test_startTimeoutDropsTransportAndRejectsOldEventsAfterRetry() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.play()
        let oldView = views[0]
        source.handlePlayerMessage(["type": "ready"], from: oldView)
        source.playbackTimedOut()
        XCTAssertEqual(source.state, .offline)
        XCTAssertEqual(oldView.stopLoadingCount, 1)
        XCTAssertNil(oldView.window)
        XCTAssertTrue(oldView.scripts.contains("window.CodeFMPlayer && window.CodeFMPlayer.stop();"))
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: oldView)
        source.handlePlayerMessage(["type": "state", "state": "loading"], from: oldView)
        XCTAssertEqual(source.state, .offline)
        source.play()
        XCTAssertEqual(views.count, 2)
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: oldView)
        source.webViewWebContentProcessDidTerminate(oldView)
        XCTAssertEqual(source.state, .loading)
        XCTAssertEqual(views.count, 2)
        source.handlePlayerMessage(["type": "ready"], from: views[1])
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[1])
        XCTAssertEqual(source.state, .playing)
    }

    @MainActor
    func test_bufferingTimeoutAndPlayerErrorEndTransport() async {
        for buffering in [true, false] {
            var views: [SilentWebView] = []
            let source = makeSource { views.append($0) }
            source.play()
            let view = views[0]
            source.handlePlayerMessage(["type": "ready"], from: view)
            source.handlePlayerMessage(["type": "state", "state": "playing"], from: view)
            if buffering {
                source.handlePlayerMessage(["type": "state", "state": "loading"], from: view)
                source.bufferingTimedOut()
            } else {
                source.handlePlayerMessage(["type": "error"], from: view)
            }
            XCTAssertEqual(source.state, .offline)
            XCTAssertEqual(view.stopLoadingCount, 1)
            XCTAssertNil(view.window)
            source.handlePlayerMessage(["type": "state", "state": "stopped"], from: view)
            XCTAssertEqual(source.state, .offline)
            source.dispose()
        }
    }

    @MainActor
    func test_failedPrefetchStaysSilentAndFirstPlayRebuilds() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        var states: [PlayerState] = []
        source.onStateChange = { states.append($0) }
        source.prefetch()
        source.handlePlayerMessage(["type": "apiLoadFailed"], from: views[0])
        XCTAssertEqual(source.state, .stopped)
        XCTAssertEqual(states, [])
        source.play()
        XCTAssertEqual(views.count, 2)
        let view = views.last!
        source.handlePlayerMessage(["type": "ready"], from: view)
        XCTAssertTrue(view.scripts.contains("window.CodeFMPlayer && window.CodeFMPlayer.play();"))
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: view)
        XCTAssertEqual(states, [.loading, .playing])
    }

    @MainActor
    func test_prefetchWithNoAPIReadyCallbackExpiresSilently() async throws {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        var states: [PlayerState] = []
        source.onStateChange = { states.append($0) }
        source.prefetch()
        let deadline = try XCTUnwrap(source.apiTimer)
        deadline.fire()
        XCTAssertFalse(deadline.isValid)
        XCTAssertNil(source.apiTimer)
        XCTAssertEqual(source.state, .stopped)
        XCTAssertEqual(states, [])
        source.play()
        XCTAssertEqual(views.count, 2)
        source.handlePlayerMessage(["type": "ready"], from: views[1])
        XCTAssertTrue(views[1].scripts.contains("window.CodeFMPlayer && window.CodeFMPlayer.play();"))
        XCTAssertEqual(states, [.loading])
    }

    @MainActor
    func test_lookupThatEndsOfflineDropsViewAndCannotReviveAttempt() async {
        var completion: ((String?) -> Void)?
        var views: [SilentWebView] = []
        let source = makeSource(liveFallback: true, resolver: { _, callback in completion = callback }) { views.append($0) }
        defer { source.dispose() }
        source.play()
        source.playbackTimedOut()
        XCTAssertEqual(source.state, .loading)
        XCTAssertNotNil(completion)
        completion?(nil)
        XCTAssertEqual(source.state, .offline)
        XCTAssertNil(views[0].window)
        completion?("newvideo123")
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[0])
        XCTAssertEqual(source.state, .offline)
        XCTAssertEqual(views.count, 1)
    }

    @MainActor
    func test_lookupFailureAfterStopLeavesStoppedWithoutPublishingHealthChange() async {
        for resolvedId: String? in [nil, "abcdefghijk"] {
            for wasPlaying in [false, true] {
                var completion: ((String?) -> Void)?
                var views: [SilentWebView] = []
                let source = makeSource(liveFallback: true, resolver: { _, callback in completion = callback }) { views.append($0) }
                defer { source.dispose() }
                source.play()
                if wasPlaying {
                    source.handlePlayerMessage(["type": "ready"], from: views[0])
                    source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[0])
                    source.bufferingTimedOut()
                } else {
                    source.playbackTimedOut()
                }
                XCTAssertNotNil(completion)
                source.stop()
                var states: [PlayerState] = []
                source.onStateChange = { states.append($0) }
                completion?(resolvedId)
                XCTAssertEqual(source.state, .stopped)
                XCTAssertEqual(states, [])
                XCTAssertEqual(views.count, 1)
                XCTAssertNotNil(views[0].window)
                XCTAssertEqual(views[0].stopLoadingCount, 0)
            }
        }
    }

    @MainActor
    func test_lookupReloadsWithAutoplayOnlyWhileAttemptIsActive() async {
        for stopBeforeResolution in [false, true] {
            var completion: ((String?) -> Void)?
            var views: [SilentWebView] = []
            let source = makeSource(liveFallback: true, resolver: { _, callback in completion = callback }) { views.append($0) }
            source.play()
            source.playbackTimedOut()
            if stopBeforeResolution { source.stop() }
            completion?("newvideo123")
            XCTAssertEqual(views.count, 2)
            source.handlePlayerMessage(["type": "ready"], from: views[1])
            XCTAssertEqual(views[1].scripts.contains("window.CodeFMPlayer && window.CodeFMPlayer.play();"), !stopBeforeResolution)
            XCTAssertEqual(source.state, stopBeforeResolution ? .stopped : .loading)
            source.dispose()
        }
    }

    @MainActor
    func test_disposeInvalidatesPendingLookup() async {
        var completion: ((String?) -> Void)?
        var views: [SilentWebView] = []
        let source = makeSource(liveFallback: true, resolver: { _, callback in completion = callback }) { views.append($0) }
        source.play()
        source.playbackTimedOut()
        source.dispose()
        completion?("newvideo123")
        XCTAssertEqual(views.count, 1)
        XCTAssertNil(views[0].window)
    }

    @MainActor
    func test_stopKeepsViewAndSilencesLatePlaybackBeforeReusingIt() async {
        for readyBeforeStop in [false, true] {
            var views: [SilentWebView] = []
            let source = makeSource { views.append($0) }
            var states: [PlayerState] = []
            source.onStateChange = { states.append($0) }
            source.play()
            let view = views[0]
            if readyBeforeStop { source.handlePlayerMessage(["type": "ready"], from: view) }
            source.stop()
            XCTAssertNotNil(view.window)
            XCTAssertEqual(view.stopLoadingCount, 0)
            XCTAssertEqual(view.scripts.filter { $0 == "window.CodeFMPlayer && window.CodeFMPlayer.stop();" }.count, 1)
            if !readyBeforeStop { source.handlePlayerMessage(["type": "ready"], from: view) }
            source.handlePlayerMessage(["type": "state", "state": "playing"], from: view)
            source.handlePlayerMessage(["type": "state", "state": "loading"], from: view)
            XCTAssertEqual(source.state, .stopped)
            XCTAssertEqual(states, [.loading, .stopped])
            XCTAssertEqual(view.scripts.filter { $0 == "window.CodeFMPlayer && window.CodeFMPlayer.stop();" }.count, 2)
            XCTAssertEqual(view.scripts.filter { $0 == "window.CodeFMPlayer && window.CodeFMPlayer.play();" }.count, readyBeforeStop ? 1 : 0)
            source.play()
            XCTAssertEqual(views.count, 1)
            XCTAssertEqual(source.state, .loading)
            XCTAssertEqual(view.scripts.last, "window.CodeFMPlayer && window.CodeFMPlayer.play();")
            source.handlePlayerMessage(["type": "state", "state": "playing"], from: view)
            XCTAssertEqual(states, [.loading, .stopped, .loading, .playing])
            source.dispose()
        }
    }

    @MainActor
    func test_stopDuringAPILoadKeepsFailureDetectionSilentAndRebuildsOnPlay() async throws {
        for scriptError in [false, true] {
            var views: [SilentWebView] = []
            let source = makeSource { views.append($0) }
            var states: [PlayerState] = []
            source.onStateChange = { states.append($0) }
            source.play()
            source.stop()
            XCTAssertNotNil(views[0].window)
            let deadline = try XCTUnwrap(source.apiTimer)
            XCTAssertTrue(deadline.isValid)
            if scriptError {
                source.handlePlayerMessage(["type": "apiLoadFailed"], from: views[0])
            } else {
                deadline.fire()
            }
            XCTAssertFalse(deadline.isValid)
            XCTAssertNil(source.apiTimer)
            XCTAssertEqual(source.state, .stopped)
            XCTAssertEqual(states, [.loading, .stopped])
            source.play()
            XCTAssertEqual(views.count, 2)
            XCTAssertNil(views[0].window)
            source.handlePlayerMessage(["type": "ready"], from: views[1])
            XCTAssertEqual(views[1].scripts.last, "window.CodeFMPlayer && window.CodeFMPlayer.play();")
            source.dispose()
        }
    }

    @MainActor
    func test_processExitRebuildsOnceForActiveAttemptThenEndsOffline() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.play()
        source.webViewWebContentProcessDidTerminate(views[0])
        XCTAssertEqual(views.count, 2)
        XCTAssertEqual(source.state, .loading)
        source.handlePlayerMessage(["type": "ready"], from: views[1])
        XCTAssertTrue(views[1].scripts.contains("window.CodeFMPlayer && window.CodeFMPlayer.play();"))
        source.webViewWebContentProcessDidTerminate(views[1])
        XCTAssertEqual(source.state, .offline)
        XCTAssertNil(views[1].window)
        source.handlePlayerMessage(["type": "state", "state": "playing"], from: views[1])
        XCTAssertEqual(source.state, .offline)
    }

    @MainActor
    func test_healthyPrefetchIsReusedWithoutAutoplay() async {
        var views: [SilentWebView] = []
        let source = makeSource { views.append($0) }
        defer { source.dispose() }
        source.prefetch()
        source.handlePlayerMessage(["type": "apiReady"], from: views[0])
        source.handlePlayerMessage(["type": "ready"], from: views[0])
        XCTAssertEqual(source.state, .stopped)
        XCTAssertFalse(views[0].scripts.contains("window.CodeFMPlayer && window.CodeFMPlayer.play();"))
        source.play()
        XCTAssertEqual(views.count, 1)
        XCTAssertTrue(views[0].scripts.contains("window.CodeFMPlayer && window.CodeFMPlayer.play();"))
        XCTAssertEqual(source.state, .loading)
    }

    @MainActor
    private func makeSource(liveFallback: Bool = false,
                            resolver: @escaping (URL, @escaping (String?) -> Void) -> Void = { _, _ in XCTFail("Unexpected lookup") },
                            record: @escaping (SilentWebView) -> Void) -> YouTubeStreamSource {
        _ = NSApplication.shared
        return YouTubeStreamSource(videoId: "abcdefghijk", channelLiveUrl: URL(string: "https://example.com/live")!,
                                   liveFallback: liveFallback, resolveLiveVideo: resolver, makeWebView: { configuration in
            let view = SilentWebView(frame: .zero, configuration: configuration)
            record(view)
            return view
        })
    }
}

private final class SilentWebView: WKWebView {
    private(set) var stopLoadingCount = 0
    private(set) var scripts: [String] = []
    override func loadHTMLString(_ string: String, baseURL: URL?) -> WKNavigation? { nil }
    override func stopLoading() { stopLoadingCount += 1 }
    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: (@MainActor @Sendable (Any?, Error?) -> Void)? = nil) {
        scripts.append(javaScriptString)
        completionHandler?(nil, nil)
    }
}

private final class PlayerNavigationAction: WKNavigationAction {
    private let navigationURL: URL
    private let frame: WKFrameInfo?
    override var request: URLRequest { URLRequest(url: navigationURL) }
    override var targetFrame: WKFrameInfo? { frame }

    init(url: String, mainFrame: Bool?) {
        navigationURL = URL(string: url)!
        frame = mainFrame.map { PlayerFrameInfo(mainFrame: $0) }
        super.init()
    }
}

private final class PlayerFrameInfo: WKFrameInfo {
    private let targetsMainFrame: Bool
    override var isMainFrame: Bool { targetsMainFrame }

    init(mainFrame: Bool) {
        targetsMainFrame = mainFrame
        super.init()
    }
}
