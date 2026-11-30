import AVFoundation
import Foundation
import os

final class DirectAudioStreamSource: NSObject, StreamSource {
    private static let logger = Logger(subsystem: "com.johncioni.codefm", category: "DirectAudio")
    private static let bufferingHangTimeout: TimeInterval = 15

    private let url: URL
    private let makePlayer: (AVPlayerItem) -> AVPlayer
    private let makeDataTask: (URLRequest, @escaping (Data?, URLResponse?, Error?) -> Void) -> StreamDataTask

    private var player: AVPlayer?
    private var playerItem: AVPlayerItem?
    private var timeControlObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?
    private var resolveTask: StreamDataTask?
    private var resolveGeneration = 0
    private(set) var bufferTimer: Timer?
    private var isDisposed = false

    var onStateChange: ((PlayerState) -> Void)?

    private(set) var state: PlayerState = .stopped {
        didSet { if oldValue != state { onStateChange?(state) } }
    }

    var volume: Float = 1.0 {
        didSet { player?.volume = Settings.clampedVolume(volume) }
    }

    init(url: URL, makePlayer: @escaping (AVPlayerItem) -> AVPlayer = { AVPlayer(playerItem: $0) },
         makeDataTask: @escaping (URLRequest, @escaping (Data?, URLResponse?, Error?) -> Void) -> StreamDataTask = {
             URLSession.shared.dataTask(with: $0, completionHandler: $1)
         }) {
        self.url = url
        self.makePlayer = makePlayer
        self.makeDataTask = makeDataTask
        super.init()
    }

    deinit { dispose() }

    func play() {
        guard !isDisposed else { return }
        endAttempt()
        state = .loading
        startBufferTimer()
        if PLSParser.requiresResolution(url) {
            resolveAndPlay()
        } else {
            startPlayback(with: url)
        }
    }

    func stop() {
        endAttempt()
        state = .stopped
    }

    func dispose() {
        isDisposed = true
        endAttempt()
    }

    private func goOffline() {
        endAttempt()
        state = .offline
    }

    private func endAttempt() {
        resolveGeneration += 1
        resolveTask?.cancel()
        resolveTask = nil
        timeControlObservation?.invalidate()
        statusObservation?.invalidate()
        timeControlObservation = nil
        statusObservation = nil
        cancelBufferTimer()
        let oldPlayer = player
        player = nil
        playerItem = nil
        oldPlayer?.pause()
        oldPlayer?.replaceCurrentItem(with: nil)
    }

    // MARK: - Playlist resolution

    private func resolveAndPlay() {
        resolveGeneration += 1
        let generation = resolveGeneration
        resolveTask?.cancel()
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let task = makeDataTask(request) { [weak self] data, _, error in
            guard let self else { return }

            if let error {
                if (error as? URLError)?.code == .cancelled { return }
                Self.logger.warning("Playlist fetch failed: \(error.localizedDescription, privacy: .public)")
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isDisposed, self.resolveGeneration == generation else { return }
                    self.resolveTask = nil
                    self.goOffline()
                }
                return
            }
            guard
                let data,
                let body = String(data: data, encoding: .utf8),
                let resolved = PLSParser.firstStreamURL(in: body)
            else {
                Self.logger.warning("Could not parse playlist from \(self.url, privacy: .public)")
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isDisposed, self.resolveGeneration == generation else { return }
                    self.resolveTask = nil
                    self.goOffline()
                }
                return
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isDisposed, self.resolveGeneration == generation else { return }
                self.resolveTask = nil
                self.startPlayback(with: resolved)
            }
        }
        self.resolveTask = task
        task.resume()
    }

    // MARK: - AVPlayer

    private func startPlayback(with url: URL) {
        // Belt-and-suspenders: if stop() ran while the resolve completion was
        // already dispatched to main, don't construct a new AVPlayer.
        guard !isDisposed, state == .loading else { return }
        let item = AVPlayerItem(url: url)
        let player = makePlayer(item)
        player.volume = Settings.clampedVolume(volume)
        self.player = player
        self.playerItem = item

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async { self?.handleTimeControlChange(player.timeControlStatus, from: player) }
        }
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                self?.handleItemStatusChange(item.status, from: item)
            }
        }

        player.play()
    }

    func handleItemStatusChange(_ status: AVPlayerItem.Status, from item: AVPlayerItem) {
        guard !isDisposed, playerItem === item else { return }
        if status == .failed { goOffline() }
    }

    func handleTimeControlChange(_ status: AVPlayer.TimeControlStatus, from player: AVPlayer) {
        guard !isDisposed, self.player === player else { return }
        switch status {
        case .playing:
            cancelBufferTimer()
            state = .playing
        case .waitingToPlayAtSpecifiedRate:
            startBufferTimer()
            state = .loading
        case .paused:
            cancelBufferTimer()
            if state != .stopped { state = .stopped }
        @unknown default: break
        }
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
        if state == .loading { goOffline() }
    }

    private func cancelBufferTimer() {
        bufferTimer?.invalidate()
        bufferTimer = nil
    }
}

enum PLSParser {
    static func requiresResolution(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return path.hasSuffix(".pls") || path.hasSuffix(".m3u")
    }

    /// Returns the first usable stream URL from a PLS or M3U playlist body.
    static func firstStreamURL(in body: String) -> URL? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        // CRLF is a single Character in Swift, so `split(separator: "\n")` would
        // never match HTTP-normative line endings. `components(separatedBy: .newlines)`
        // handles CR, LF, and CRLF uniformly.
        let lines = trimmed.components(separatedBy: .newlines)
        if trimmed.lowercased().contains("[playlist]") || trimmed.lowercased().contains("file1=") {
            for line in lines {
                let s = line.trimmingCharacters(in: .whitespaces)
                if let range = s.range(of: "^File\\d+=", options: .regularExpression) {
                    let urlString = String(s[range.upperBound...])
                    if let url = URL(string: urlString), url.scheme?.lowercased() == "https", url.host?.isEmpty == false {
                        return url
                    }
                }
            }
        }
        // Treat as M3U / plain list: first non-comment, non-empty line that parses as URL.
        for line in lines {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s.hasPrefix("#") { continue }
            if let url = URL(string: s), url.scheme?.lowercased() == "https", url.host?.isEmpty == false {
                return url
            }
        }
        return nil
    }
}
