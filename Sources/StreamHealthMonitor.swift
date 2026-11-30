import Foundation
import os

/// In-memory tracker of which streams are currently unavailable.
/// - Proactive: probes every stream at launch (and on demand) over URLSession.
/// - Reactive: callers report runtime failures via `markUnavailable(_:)` and
///   recoveries via `markAvailable(_:)`.
/// Posts `.codeFMStreamHealthChanged` whenever the set changes so the menu and
/// Settings library refresh and a provisional random launch can replace an offline
/// station. Random picks consult known availability, with a fallback if all are offline.
final class StreamHealthMonitor {
    static let shared = StreamHealthMonitor()

    private let logger = Logger(subsystem: "com.johncioni.codefm", category: "StreamHealth")
    private let queue = DispatchQueue(label: "com.johncioni.codefm.streamhealth", attributes: .concurrent)
    private var unavailable: Set<String> = []
    // Latest catalog definitions, used to reject probes of replaced stations.
    private var definitions: [String: StreamType] = [:]
    private var streams: [Stream] = []
    private var noAnswer: Set<String> = []
    // Only definite answers advance the ordering of applied health results.
    private var lastProbeResult: [String: Int] = [:]
    private let notificationCenter: NotificationCenter
    private var recoveryObservers: [NSObjectProtocol] = []
    // Numbers probe starts and player reports in one order, so a probe
    // that started before the player's latest report on its station is
    // known to be older.
    private var sequence = 0
    private var lastPlayerReport: [String: Int] = [:]

    /// User agent string used by all probes. Some YouTube edge servers serve a
    /// JS-less HTML body when the request looks like a bot, which trips our
    /// regex check; a real Safari UA avoids that.
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    typealias RequestCompletion = (Data?, URLResponse?, Error?) -> Void
    typealias RequestLoader = (URLRequest, @escaping RequestCompletion) -> Void
    private let loadRequest: RequestLoader
    private let loadDirectRequest: RequestLoader

    init(notificationCenter: NotificationCenter = .default, loadRequest: RequestLoader? = nil) {
        self.loadRequest = loadRequest ?? { request, completion in
            URLSession.shared.dataTask(with: request, completionHandler: completion).resume()
        }
        self.loadDirectRequest = loadRequest ?? { request, completion in
            BoundedAudioProbe.load(request, completion: completion)
        }
        self.notificationCenter = notificationCenter
        recoveryObservers = [.codeFMNetworkCameBack, .codeFMDidWake].map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.recheckAfterRecovery()
            }
        }
    }

    deinit {
        recoveryObservers.forEach { notificationCenter.removeObserver($0) }
    }

    var unavailableIds: Set<String> {
        queue.sync { unavailable }
    }

    /// Stations awaiting a definite probe answer, kept visible but skipped for
    /// automatic provisional replacements until a server answers.
    var noAnswerIds: Set<String> {
        queue.sync { noAnswer }
    }

    func isAvailable(_ stream: Stream) -> Bool {
        queue.sync { !unavailable.contains(stream.id) }
    }

    func available(in streams: [Stream]) -> [Stream] {
        let blocked = unavailableIds
        return streams.filter { !blocked.contains($0.id) }
    }

    /// The player's report that a station failed. It outranks any probe of
    /// the station that started before it.
    func markUnavailable(_ id: String) {
        let didChange: Bool = queue.sync(flags: .barrier) {
            recordPlayerReport(id)
            return unavailable.insert(id).inserted
        }
        if didChange { announce(id, available: false) }
    }

    /// The player's report that a station is playing. It outranks any probe
    /// of the station that started before it.
    func markAvailable(_ id: String) {
        let didChange: Bool = queue.sync(flags: .barrier) {
            recordPlayerReport(id)
            return unavailable.remove(id) != nil
        }
        if didChange { announce(id, available: true) }
    }

    /// Probe every stream in the catalog. Each probe runs independently; the
    /// change notification fires at most once per stream as results come in.
    /// Records each station's definition so a probe of an older one still in flight is ignored.
    func checkAll(catalog: StreamCatalog) {
        checkCatalog(catalog, onlyChanged: false)
    }

    /// A failed refresh returns the launch catalog, so it naturally schedules no probes.
    func checkUpdatedCatalog(_ catalog: StreamCatalog) {
        checkCatalog(catalog, onlyChanged: true)
    }

    private func checkCatalog(_ catalog: StreamCatalog, onlyChanged: Bool) {
        let toProbe: [Stream] = queue.sync(flags: .barrier) {
            let changed = catalog.streams.filter { !onlyChanged || definitions[$0.id] != $0.type }
            streams = catalog.streams
            for stream in streams {
                definitions[stream.id] = stream.type
            }
            return changed
        }
        toProbe.forEach(probe)
    }

    private func recheckAfterRecovery() {
        let toProbe = queue.sync {
            streams.filter { unavailable.contains($0.id) || noAnswer.contains($0.id) }
        }
        toProbe.forEach(probe)
    }

    /// Re-probe a single stream — used by the Settings "Refresh availability" button.
    func recheck(_ stream: Stream) {
        probe(stream)
    }

    private func probe(_ stream: Stream) {
        let startedAt: Int = queue.sync(flags: .barrier) {
            sequence += 1
            return sequence
        }
        switch stream.type {
        case let .youtubeLive(videoId, channelLiveUrl, liveFallback):
            probeYouTube(stream: stream, startedAt: startedAt, videoId: videoId, channelLiveUrl: channelLiveUrl, liveFallback: liveFallback)
        case let .directAudio(url):
            probeDirectAudio(stream: stream, startedAt: startedAt, url: url)
        }
    }

    /// True when a YouTube watch/live HTML body describes a currently-live,
    /// playable broadcast (`"status":"OK"`).
    ///
    /// `"isLive":true` is the authoritative "currently broadcasting" signal and
    /// wins outright. An explicit `"isLive":false` is an ended broadcast and is
    /// never live — even though YouTube keeps `"isLiveContent":true` on ended
    /// streams (it's a persistent classification, not a live flag). Without that
    /// guard a stale/rotated videoId reads as healthy and the channel-live
    /// fallback in `probeYouTube` never runs. Only when `isLive` is absent
    /// entirely do we fall back to `isLiveContent` — some edge responses omit
    /// `isLive` for an active broadcast.
    static func htmlIndicatesLive(_ html: String) -> Bool {
        guard html.contains(#""status":"OK""#) else { return false }
        if html.contains(#""isLive":true"#) { return true }
        if html.contains(#""isLive":false"#) { return false }
        return html.contains(#""isLiveContent":true"#)
    }

    /// A channel's /live page can serve a past stream or upload, where
    /// isLiveContent alone would incorrectly read as a current broadcast.
    static func htmlShowsLiveBroadcast(_ html: String) -> Bool {
        html.contains(#""status":"OK""#) && html.contains(#""isLive":true"#)
    }

    private func probeYouTube(stream: Stream, startedAt: Int, videoId: String, channelLiveUrl: URL, liveFallback: Bool) {
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(videoId)") else {
            if liveFallback {
                probeChannelLive(stream: stream, startedAt: startedAt, channelLiveUrl: channelLiveUrl, pinned: .noAnswer)
            } else {
                applyResult(stream, startedAt: startedAt, result: .noAnswer)
            }
            return
        }
        fetchIndicatesLive(url: url) { [weak self] result in
            guard let self else { return }
            if result != .live && liveFallback {
                // Either playable URL proves availability; both must definitely
                // fail before the station can be marked unavailable.
                self.probeChannelLive(stream: stream, startedAt: startedAt, channelLiveUrl: channelLiveUrl, pinned: result)
            } else {
                self.applyResult(stream, startedAt: startedAt, result: result)
            }
        }
    }

    private func probeChannelLive(stream: Stream, startedAt: Int, channelLiveUrl: URL, pinned: ProbeResult) {
        fetchIndicatesLive(url: channelLiveUrl, predicate: Self.htmlShowsLiveBroadcast) { [weak self] result in
            self?.applyResult(stream, startedAt: startedAt, result: pinned.combiningFallback(result))
        }
    }

    /// Fetch `url` with the Safari UA; distinguish an answer from a failed request.
    private func fetchIndicatesLive(url: URL, predicate: @escaping (String) -> Bool = StreamHealthMonitor.htmlIndicatesLive, completion: @escaping (ProbeResult) -> Void) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        loadRequest(request) { data, response, error in
            // Consent and bot-check pages can be HTTP 200 without any player data.
            if error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
               let data, let html = String(data: data, encoding: .utf8), Self.htmlHasNoStreamAnswer(html) {
                completion(.noAnswer)
                return
            }
            completion(ProbeResult.classify(data: data, response: response, error: error, predicate: predicate))
        }
    }

    private static func htmlHasNoStreamAnswer(_ html: String) -> Bool {
        let missingPlayerData = !html.contains("ytInitialPlayerResponse") && !html.contains("playabilityStatus")
        // A sign-in wall (including a bot check) does not establish stream health.
        let loginRequired = html.range(
            of: #""playabilityStatus"\s*:\s*\{[^}]*"status"\s*:\s*"LOGIN_REQUIRED""#,
            options: .regularExpression
        ) != nil
        return missingPlayerData || loginRequired
    }

    private func probeDirectAudio(stream: Stream, startedAt: Int, url: URL) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        loadDirectRequest(request) { [weak self] data, response, error in
            let result = ProbeResult.classifyDirectAudio(url: url, data: data, response: response, error: error)
            self?.applyResult(stream, startedAt: startedAt, result: result)
        }
    }

    private func applyResult(_ stream: Stream, startedAt: Int, result: ProbeResult) {
        let didChange: Bool? = queue.sync(flags: .barrier) {
            guard ProbeResultPolicy.shouldApply(probed: stream.type, current: definitions[stream.id]),
                  ProbeResultPolicy.startedAfterPlayerReport(startedAt: startedAt, lastPlayerReport: lastPlayerReport[stream.id]),
                  ProbeResultPolicy.isNewerResult(startedAt: startedAt, lastProbeResult: lastProbeResult[stream.id])
            else { return nil }
            if result == .noAnswer {
                noAnswer.insert(stream.id)
                return false
            }
            lastProbeResult[stream.id] = startedAt
            noAnswer.remove(stream.id)
            return result == .live ? unavailable.remove(stream.id) != nil : unavailable.insert(stream.id).inserted
        }
        guard let didChange else {
            logger.info("Ignored a stale probe: \(stream.id, privacy: .public)")
            return
        }
        if didChange { announce(stream.id, available: result == .live) }
    }

    /// Numbers a player report in the order probes start. Call only inside a
    /// barrier on `queue`.
    private func recordPlayerReport(_ id: String) {
        sequence += 1
        lastPlayerReport[id] = sequence
    }

    private func announce(_ id: String, available: Bool) {
        if available {
            logger.info("Recovered stream: \(id, privacy: .public)")
        } else {
            logger.info("Marked stream unavailable: \(id, privacy: .public)")
        }
        postChange()
    }

    private func postChange() {
        let center = notificationCenter
        DispatchQueue.main.async {
            center.post(name: .codeFMStreamHealthChanged, object: nil)
        }
    }
}

extension Notification.Name {
    static let codeFMStreamHealthChanged = Notification.Name("CodeFMStreamHealthChanged")
}

/// Whether a finished probe may change a station's health. Health is kept
/// by station id, so a probe of a definition the catalog has since replaced
/// (a re-pinned video, say) must not overwrite the current one's result.
/// A probe that started before the player's latest report on the station must
/// not override it either, because what the player saw is newer.
enum ProbeResultPolicy {
    static func shouldApply(probed: StreamType, current: StreamType?) -> Bool {
        current == nil || current == probed
    }

    static func isNewerResult(startedAt: Int, lastProbeResult: Int?) -> Bool {
        lastProbeResult.map { $0 < startedAt } ?? true
    }

    static func startedAfterPlayerReport(startedAt: Int, lastPlayerReport: Int?) -> Bool {
        lastPlayerReport.map { $0 < startedAt } ?? true
    }
}

/// Only a complete HTTP answer can establish availability.
enum ProbeResult: Equatable {
    case live, notLive, noAnswer

    static func classify(data: Data?, response: URLResponse?, error: Error?, predicate: (String) -> Bool) -> ProbeResult {
        guard error == nil, let http = response as? HTTPURLResponse else { return .noAnswer }
        if (400..<500).contains(http.statusCode), http.statusCode != 429 { return .notLive }
        guard http.statusCode == 200, let data, let body = String(data: data, encoding: .utf8) else {
            return .noAnswer
        }
        return predicate(body) ? .live : .notLive
    }

    func combiningFallback(_ fallback: ProbeResult) -> ProbeResult {
        if self == .live || fallback == .live { return .live }
        if self == .notLive && fallback == .notLive { return .notLive }
        return .noAnswer
    }
}

/// Reads only enough to establish health, even when the endpoint streams forever.
/// URLSession serializes delegate callbacks; invalidation releases its delegate.
final class BoundedAudioProbe: NSObject, URLSessionDataDelegate {
    private static let bodyLimit = 64 * 1024
    private let url: URL
    private var body = Data()
    private var response: URLResponse?
    private var completion: StreamHealthMonitor.RequestCompletion?

    private init(url: URL, completion: @escaping StreamHealthMonitor.RequestCompletion) {
        self.url = url
        self.completion = completion
    }

    static func load(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral,
                     completion: @escaping StreamHealthMonitor.RequestCompletion) {
        guard let url = request.url else {
            completion(nil, nil, URLError(.badURL))
            return
        }
        configuration.timeoutIntervalForResource = 5
        let delegate = BoundedAudioProbe(url: url, completion: completion)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        session.dataTask(with: request).resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        self.response = response
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              (PLSParser.requiresResolution(url) || !ProbeResult.hasAudioHeaders(http)) else {
            completionHandler(.cancel)
            finish(session)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard completion != nil else { return }
        body.append(data.prefix(Self.bodyLimit - body.count))
        if let text = String(data: body, encoding: .utf8), ProbeResult.hasPlaylistBody(text, url: url) {
            finish(session)
        } else if body.count == Self.bodyLimit {
            // Classification distinguishes text error pages from unknown binary data.
            finish(session, error: URLError(.dataLengthExceedsMaximum))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(session, error: error)
    }

    private func finish(_ session: URLSession, error: Error? = nil) {
        guard let done = completion else { return }
        completion = nil
        session.invalidateAndCancel()
        done(body, response, error)
    }
}

extension ProbeResult {
    static func hasAudioHeaders(_ response: HTTPURLResponse) -> Bool {
        let mime = response.mimeType?.lowercased() ?? ""
        // These audio/* types describe playlists, not an audio response.
        let playlists = ["audio/x-scpls", "audio/scpls", "audio/mpegurl", "audio/x-mpegurl"]
        return (mime.hasPrefix("audio/") && !playlists.contains(mime))
            || mime == "application/ogg"
            || response.allHeaderFields.keys.contains { String(describing: $0).lowercased().hasPrefix("icy-") }
    }

    static func hasPlaylistBody(_ body: String, url: URL) -> Bool {
        if PLSParser.requiresResolution(url) { return PLSParser.firstStreamURL(in: body) != nil }
        return body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U")
    }

    static func classifyDirectAudio(url: URL, data: Data?, response: URLResponse?, error: Error?) -> ProbeResult {
        if let http = response as? HTTPURLResponse, http.statusCode == 200 {
            if (error as? URLError)?.code == .dataLengthExceedsMaximum,
               http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/") == true { return .notLive }
            if error == nil, !PLSParser.requiresResolution(url), hasAudioHeaders(http) { return .live }
        }
        return classify(data: data, response: response, error: error) { hasPlaylistBody($0, url: url) }
    }
}
