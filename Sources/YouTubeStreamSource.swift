import AppKit
import Foundation
import WebKit

final class YouTubeStreamSource: NSObject, StreamSource, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private static let playerOrigin = "https://codefm.app"
    private static let playbackStartTimeout: TimeInterval = 25
    private static let bufferingHangTimeout: TimeInterval = 15
    private static let playerSize: CGFloat = 200

    private var videoId: String
    private let channelLiveUrl: URL
    private let liveFallback: Bool
    private let makeWebView: (WKWebViewConfiguration) -> WKWebView
    private let resolveLiveVideo: (URL, @escaping (String?) -> Void) -> Void

    private var webView: WKWebView?
    private var isInitialPlayerLoad = false
    private var playerWindow: NSWindow?
    private var isPlayerReady = false
    private var isIframeAPIReady = false
    private var isPlayRequested = false
    private var shouldPlayWhenReady = false
    private var loadFailed = false
    private var fallbackGate = LiveFallbackGate()
    private var didRebuildAfterProcessExit = false
    private(set) var isPausedByPlayer = false
    private(set) var playbackTimer: Timer?
    private var bufferTimer: Timer?
    private(set) var apiTimer: Timer?
    private var isDisposed = false

    var volume: Float = 1.0 {
        didSet { sendVolumeToPlayer() }
    }

    var onStateChange: ((PlayerState) -> Void)?

    private(set) var state: PlayerState = .stopped {
        didSet { if oldValue != state { onStateChange?(state) } }
    }

    init(videoId: String, channelLiveUrl: URL, liveFallback: Bool,
         resolveLiveVideo: @escaping (URL, @escaping (String?) -> Void) -> Void = YouTubeStreamSource.resolveCurrentLiveVideoId,
         makeWebView: @escaping (WKWebViewConfiguration) -> WKWebView = {
             WKWebView(frame: NSRect(x: 0, y: 0, width: playerSize, height: playerSize), configuration: $0)
         }) {
        self.videoId = videoId
        self.channelLiveUrl = channelLiveUrl
        self.liveFallback = liveFallback
        self.makeWebView = makeWebView
        self.resolveLiveVideo = resolveLiveVideo
        super.init()
    }

    deinit { teardownWebView() }

    func play() {
        guard !isDisposed else { return }
        fallbackGate.reset()
        didRebuildAfterProcessExit = false
        isPlayRequested = true
        cancelAPITimer()
        isPausedByPlayer = false
        if webView != nil && loadFailed { teardownWebView() }
        shouldPlayWhenReady = true
        state = .loading
        startPlaybackTimer()
        loadPlayerIfNeeded()
        if isPlayerReady { playLoadedPlayer() }
    }

    func stop() {
        isPlayRequested = false
        isPausedByPlayer = false
        shouldPlayWhenReady = false
        cancelPlaybackTimer()
        cancelBufferTimer()
        startAPITimer()
        evaluatePlayerScript("window.CodeFMPlayer && window.CodeFMPlayer.stop();")
        state = .stopped
    }

    func dispose() {
        isDisposed = true
        isPlayRequested = false
        shouldPlayWhenReady = false
        fallbackGate.reset()
        teardownWebView()
    }

    /// Warm up the WebKit + iframe-API + cueVideoById pipeline without auto-playing.
    /// Called at launch when playAtStart is false so the first click feels instant.
    func prefetch() {
        guard !isDisposed, webView == nil else { return }
        loadPlayerIfNeeded()
    }

    // MARK: - Internal player wiring (moved from old StreamPlayer.swift)

    private func playLoadedPlayer() {
        guard let webView else { return }
        shouldPlayWhenReady = false
        sendVolumeToPlayer()
        evaluatePlayerScript("window.CodeFMPlayer && window.CodeFMPlayer.play();") { [weak self] ok in
            guard let self, self.webView === webView, !ok else { return }
            self.loadFailed = true
            self.shouldPlayWhenReady = false
            self.cancelPlaybackTimer()
            self.cancelBufferTimer()
            guard self.state == .loading else { return }
            self.handleLoadFailure()
        }
    }

    private func loadPlayerIfNeeded() {
        guard webView == nil else { return }
        let contentController = WKUserContentController()
        contentController.add(WeakScriptMessageHandler(self), name: "codeFM")

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = makeWebView(configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        self.webView = webView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.playerSize, height: Self.playerSize),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.contentView = webView
        window.orderFront(nil)
        playerWindow = window

        isInitialPlayerLoad = true
        webView.loadHTMLString(playerHTML(), baseURL: URL(string: Self.playerOrigin))
        startAPITimer()
    }

    private func startAPITimer() {
        cancelAPITimer()
        guard !isPlayRequested, !isIframeAPIReady, !loadFailed, webView != nil else { return }
        apiTimer = Timer.scheduledTimer(withTimeInterval: Self.playbackStartTimeout, repeats: false) { [weak self] timer in
            guard self?.apiTimer === timer else { return }
            self?.iframeAPITimedOut()
        }
    }

    func iframeAPITimedOut() {
        // Playback has its own deadline, measured from the user's play request.
        guard !isPlayRequested else { return }
        handleIframeAPILoadFailure()
    }

    private func handleIframeAPILoadFailure() {
        cancelAPITimer()
        loadFailed = true
        if isPlayRequested && (state == .loading || state == .playing) { handleLoadFailure() }
    }

    private func goOffline() {
        shouldPlayWhenReady = false
        fallbackGate.reset()
        teardownWebView()
        state = .offline
    }

    private func handleLoadFailure() {
        guard liveFallback else {
            goOffline()
            return
        }
        switch fallbackGate.failure() {
        case .ignore:
            return
        case .goOffline:
            goOffline()
        case let .resolve(token):
            resolveLiveVideo(channelLiveUrl) { [weak self] newId in
                guard let self, self.fallbackGate.complete(token: token) else { return }
                switch LiveLookupAction.decide(resolvedId: newId, currentId: self.videoId, isPlayRequested: self.isPlayRequested, state: self.state) {
                case .ignore:
                    return
                case .goOffline:
                    self.goOffline()
                case let .reload(resolvedId, autoplay):
                    // Reload the iframe player with the resolved videoId so our
                    // CodeFMPlayer JS shim is still in place.
                    self.videoId = resolvedId
                    self.loadFailed = false
                    self.isPlayerReady = false
                    self.cancelPlaybackTimer()
                    self.cancelBufferTimer()
                    self.teardownWebView()
                    if autoplay {
                        self.shouldPlayWhenReady = true
                        self.state = .loading
                        self.startPlaybackTimer()
                    } else {
                        self.shouldPlayWhenReady = false
                        self.showStoppedAfterTeardown()
                        // A later failure of this silent view should look up
                        // the channel again instead of going offline.
                        self.fallbackGate.rearm()
                    }
                    self.loadPlayerIfNeeded()
                }
            }
        }
    }

    /// Fetch the channel/live page and extract the currently-broadcasting videoId.
    /// Lightweight regex over the HTML — avoids loading the watch page in WKWebView
    /// (which would lose our CodeFMPlayer JS shim).
    private static func resolveCurrentLiveVideoId(channelLiveUrl: URL, completion: @escaping (String?) -> Void) {
        var request = URLRequest(url: channelLiveUrl)
        request.timeoutInterval = 8
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let resolved: String? = {
                guard
                    let data,
                    let html = String(data: data, encoding: .utf8),
                    StreamHealthMonitor.htmlShowsLiveBroadcast(html)
                else { return nil }
                // The current live videoId appears as `"videoId":"XXXXXXXXXXX"` in
                // the YouTube watch player's initial data blob.
                let pattern = #""videoId":"([A-Za-z0-9_-]{11})""#
                guard
                    let regex = try? NSRegularExpression(pattern: pattern),
                    let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                    let range = Range(match.range(at: 1), in: html)
                else { return nil }
                return String(html[range])
            }()
            DispatchQueue.main.async { completion(resolved) }
        }.resume()
    }

    private func startPlaybackTimer() {
        cancelPlaybackTimer()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: Self.playbackStartTimeout, repeats: false) { [weak self] timer in
            guard self?.playbackTimer === timer else { return }
            self?.playbackTimedOut()
        }
    }

    func playbackTimedOut() {
        cancelPlaybackTimer()
        guard state == .loading else { return }
        if !isPlayerReady { loadFailed = true }
        shouldPlayWhenReady = false
        handleLoadFailure()
    }

    private func startBufferTimer() {
        cancelBufferTimer()
        bufferTimer = Timer.scheduledTimer(withTimeInterval: Self.bufferingHangTimeout, repeats: false) { [weak self] timer in
            guard self?.bufferTimer === timer else { return }
            self?.bufferingTimedOut()
        }
    }

    func bufferingTimedOut() {
        cancelBufferTimer()
        guard state == .playing else { return }
        loadFailed = true
        handleLoadFailure()
    }

    private func cancelBufferTimer() { bufferTimer?.invalidate(); bufferTimer = nil }
    private func cancelPlaybackTimer() { playbackTimer?.invalidate(); playbackTimer = nil }
    private func cancelAPITimer() { apiTimer?.invalidate(); apiTimer = nil }

    private func teardownWebView() {
        cancelPlaybackTimer()
        cancelBufferTimer()
        cancelAPITimer()
        evaluatePlayerScript("window.CodeFMPlayer && window.CodeFMPlayer.stop();")
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "codeFM")
        playerWindow?.orderOut(nil)
        playerWindow?.contentView = nil
        webView = nil
        isInitialPlayerLoad = false
        playerWindow = nil
        isPlayerReady = false
        isIframeAPIReady = false
        loadFailed = false
    }

    /// A dropped view cannot play: outside an active play attempt, show
    /// stopped instead of loading or playing. An offline station stays offline.
    private func showStoppedAfterTeardown() {
        if state == .loading || state == .playing { state = .stopped }
    }

    private func sendVolumeToPlayer() {
        guard webView != nil else { return }
        let percentage = Int((Settings.clampedVolume(volume) * 100).rounded())
        evaluatePlayerScript("window.CodeFMPlayer && window.CodeFMPlayer.setVolume(\(percentage));")
    }

    private func evaluatePlayerScript(_ script: String, completion: ((Bool) -> Void)? = nil) {
        webView?.evaluateJavaScript(script) { _, error in completion?(error == nil) }
    }

    func handlePlayerMessage(_ message: [String: Any], from webView: WKWebView) {
        guard !isDisposed, self.webView === webView else { return }
        guard let type = message["type"] as? String else { return }
        switch type {
        case "apiReady":
            isIframeAPIReady = true
            cancelAPITimer()
        case "apiLoadFailed":
            handleIframeAPILoadFailure()
        case "ready":
            guard state != .offline else { return }
            isIframeAPIReady = true
            cancelAPITimer()
            isPlayerReady = true
            loadFailed = false
            sendVolumeToPlayer()
            if shouldPlayWhenReady { playLoadedPlayer() }
        case "state":
            guard let stateName = message["state"] as? String else { return }
            // A cue or an earlier stop command can finish after a new play request.
            // Only a genuine player pause should end that request's active state.
            if stateName == "stopped", isPlayRequested,
               let reason = message["reason"] as? String, reason == "cued" || reason == "command" { return }
            updateState(named: stateName)
        case "error", "ended", "notLive":
            guard type != "notLive" || isPlayRequested else { return }
            isPlayerReady = false
            loadFailed = true
            handleLoadFailure()
        default: break
        }
    }

    private func updateState(named stateName: String) {
        switch stateName {
        case "playing":
            guard isPlayRequested else {
                evaluatePlayerScript("window.CodeFMPlayer && window.CodeFMPlayer.stop();")
                return
            }
            cancelPlaybackTimer()
            cancelBufferTimer()
            loadFailed = false
            fallbackGate.reset()
            didRebuildAfterProcessExit = false
            isPausedByPlayer = false
            state = .playing
        case "loading":
            if state == .playing { startBufferTimer() }
        case "stopped":
            cancelPlaybackTimer()
            cancelBufferTimer()
            if isPlayRequested { isPausedByPlayer = true }
            state = .stopped
        default: break
        }
    }

    private func playerHTML() -> String {
        let playerSize = Int(Self.playerSize)
        return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            html, body, #player {
              width: \(playerSize)px; height: \(playerSize)px;
              margin: 0; overflow: hidden; background: #000;
            }
          </style>
        </head>
        <body>
          <div id="player"></div>
          <script>
            const videoId = "\(videoId)";
            const origin = "\(Self.playerOrigin)";
            var player = null;
            var isReady = false;
            var isCued = false;
            var playWanted = false;
            var targetVolume = 100;

            function post(message) {
              try { window.webkit.messageHandlers.codeFM.postMessage(message); } catch (_) {}
            }

            function cuePlayer() {
              if (!isReady || !player || isCued) { return; }
              player.cueVideoById(videoId);
              isCued = true;
            }

            window.CodeFMPlayer = {
              play: function() {
                playWanted = true;
                post({ type: "state", state: "loading" });
                if (!isReady || !player) { return; }
                player.setVolume(targetVolume);
                if (!isCued) { player.cueVideoById(videoId); isCued = true; }
                player.playVideo();
              },
              stop: function() {
                playWanted = false;
                if (isReady && player) { player.stopVideo(); isCued = false; cuePlayer(); }
                post({ type: "state", state: "stopped", reason: "command" });
              },
              setVolume: function(percentage) {
                targetVolume = Math.max(0, Math.min(100, Math.round(percentage)));
                if (isReady && player) { player.setVolume(targetVolume); }
              }
            };

            window.onYouTubeIframeAPIReady = function() {
              post({ type: "apiReady" });
              player = new YT.Player("player", {
                width: \(playerSize), height: \(playerSize),
                videoId: videoId,
                playerVars: { autoplay: 0, controls: 0, disablekb: 1, fs: 0, playsinline: 1, rel: 0, origin: origin },
                events: {
                  onReady: function() {
                    isReady = true;
                    player.setVolume(targetVolume);
                    isCued = true;
                    post({ type: "ready" });
                    if (playWanted) { window.CodeFMPlayer.play(); }
                  },
                  onStateChange: function(event) {
                    switch (event.data) {
                    case YT.PlayerState.PLAYING:
                      let isNotLive = false;
                      try {
                        const videoData = player.getVideoData();
                        isNotLive = videoData && videoData.isLive === false &&
                          (videoData.video_id == null || videoData.video_id === videoId);
                      } catch (_) {} // Missing or changed metadata must not take stations offline.
                      if (isNotLive) {
                        window.CodeFMPlayer.stop();
                        post({ type: "notLive" });
                      } else { post({ type: "state", state: "playing" }); }
                      break;
                    case YT.PlayerState.BUFFERING: post({ type: "state", state: "loading" }); break;
                    case YT.PlayerState.ENDED: isCued = false; post({ type: "ended" }); break;
                    case YT.PlayerState.PAUSED:
                      playWanted = false;
                      isCued = true;
                      post({ type: "state", state: "stopped" });
                      break;
                    case YT.PlayerState.CUED:
                      isCued = true;
                      if (playWanted) { player.playVideo(); }
                      else { post({ type: "state", state: "stopped", reason: "cued" }); }
                      break;
                    }
                  },
                  onError: function(event) { isCued = false; post({ type: "error", code: event.data }); }
                }
              });
            };
          </script>
          <script src="https://www.youtube.com/iframe_api" onerror="post({ type: 'apiLoadFailed' })"></script>
        </body>
        </html>
        """
    }

    // MARK: - WKNavigationDelegate

    static func navigationPolicy(for url: URL?, isMainFrame: Bool, isInitialLoad: Bool) -> WKNavigationActionPolicy {
        guard let url else { return .cancel }
        if isMainFrame {
            // loadHTMLString uses the base URL for its initial document request.
            let origin = URL(string: playerOrigin)
            let isPlayerDocument = url.scheme?.lowercased() == origin?.scheme && url.host?.lowercased() == origin?.host
            return isInitialLoad && isPlayerDocument ? .allow : .cancel
        }
        // YouTube creates local empty frames before navigating to its embed.
        if url.absoluteString == "about:blank" || url.absoluteString == "about:srcdoc" { return .allow }
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return .cancel }
        // Only these domains and their subdomains may host player frames.
        let frameDomains = ["youtube.com", "youtube-nocookie.com", "googlevideo.com", "google.com", "doubleclick.net"]
        return frameDomains.contains { host == $0 || host.hasSuffix("." + $0) } ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationDecision(for: navigationAction.request.url,
                                           targetIsMainFrame: navigationAction.targetFrame?.isMainFrame, in: webView))
    }

    func navigationDecision(for url: URL?, targetIsMainFrame: Bool?, in webView: WKWebView) -> WKNavigationActionPolicy {
        // A nil target is a new-window request, never a player subframe.
        guard self.webView === webView, let targetIsMainFrame else { return .cancel }
        let policy = Self.navigationPolicy(for: url, isMainFrame: targetIsMainFrame, isInitialLoad: isInitialPlayerLoad)
        // Consume before allowing any script to execute, not at didFinish.
        if targetIsMainFrame { isInitialPlayerLoad = false }
        return policy
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard self.webView === webView else { return }
        loadFailed = true
        handleLoadFailure()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard self.webView === webView else { return }
        loadFailed = true
        handleLoadFailure()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard self.webView === webView else { return }
        switch ProcessExitAction.decide(isPlayRequested: isPlayRequested, state: state, didRebuild: didRebuildAfterProcessExit) {
        case .teardown:
            teardownWebView()
            showStoppedAfterTeardown()
        case .rebuild:
            didRebuildAfterProcessExit = true
            fallbackGate.reset()
            teardownWebView()
            shouldPlayWhenReady = true
            state = .loading
            startPlaybackTimer()
            loadPlayerIfNeeded()
        case .fail:
            loadFailed = true
            shouldPlayWhenReady = false
            cancelPlaybackTimer()
            cancelBufferTimer()
            handleLoadFailure()
        }
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "codeFM",
              message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any] else { return }
        guard let webView = message.webView else { return }
        handlePlayerMessage(body, from: webView)
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(ucc, didReceive: message)
    }
}

/// Bookkeeping for the one-shot channel-live fallback: at most one resolve in
/// flight, and a resolve's result is used only if nothing superseded it.
struct LiveFallbackGate {
    enum FailureAction: Equatable { case resolve(token: Int), ignore, goOffline }

    private var didUseFallback = false
    private var nextToken = 0
    private var inFlightToken: Int?

    mutating func failure() -> FailureAction {
        guard inFlightToken == nil else { return .ignore }
        guard !didUseFallback else { return .goOffline }
        didUseFallback = true
        nextToken += 1
        inFlightToken = nextToken
        return .resolve(token: nextToken)
    }

    mutating func complete(token: Int) -> Bool {
        guard inFlightToken == token else { return false }
        inFlightToken = nil
        return true
    }

    /// Called when playback reaches "playing" or a new play attempt starts:
    /// supersede any resolve in flight and make the fallback available again.
    mutating func reset() {
        inFlightToken = nil
        rearm()
    }

    mutating func rearm() {
        didUseFallback = false
    }
}

/// What a web content process exit means for the player. The exit says
/// nothing about the stream, so rebuild once while a play attempt is in
/// progress; outside one, drop the view so it cannot start playback later.
enum ProcessExitAction: Equatable {
    case teardown, rebuild, fail

    static func decide(isPlayRequested: Bool, state: PlayerState, didRebuild: Bool) -> ProcessExitAction {
        guard isPlayRequested, state == .loading || state == .playing else { return .teardown }
        return didRebuild ? .fail : .rebuild
    }
}

/// What a channel lookup's result means for the player. A new live video
/// plays only during an active play attempt (requested, and loading or
/// playing); otherwise the view reloads silently, as a prefetch does.
/// A missing or unchanged result ends only an active attempt.
enum LiveLookupAction: Equatable {
    case ignore, goOffline
    case reload(videoId: String, autoplay: Bool)

    static func decide(resolvedId: String?, currentId: String, isPlayRequested: Bool, state: PlayerState) -> LiveLookupAction {
        guard let resolvedId, resolvedId != currentId else {
            return isPlayRequested && (state == .loading || state == .playing) ? .goOffline : .ignore
        }
        return .reload(videoId: resolvedId, autoplay: isPlayRequested && (state == .loading || state == .playing))
    }
}
