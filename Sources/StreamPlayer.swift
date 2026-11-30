import AppKit
import Foundation

/// Coordinator that owns the currently-selected `Stream` and its concrete `StreamSource`.
/// All UI talks to `StreamPlayer`; switching streams disposes the old source and creates
/// the appropriate concrete one (YouTube vs direct audio).
final class StreamPlayer {
    var onStateChange: ((PlayerState) -> Void)?
    var onCurrentStreamChange: ((Stream) -> Void)?

    private(set) var currentStream: Stream
    private(set) var isPlaybackRequested = false
    /// The play request, unless the player paused itself since. A station that
    /// replaces or reloads the current one autoplays only when this is true.
    var wantsPlayback: Bool { isPlaybackRequested && currentSource?.isPausedByPlayer != true }
    private var currentSource: StreamSource?
    private let sourceFactory: (Stream) -> StreamSource
    private let notificationCenter: NotificationCenter
    private var connectivityObservers: [NSObjectProtocol] = []

    var volume: Float = 1.0 {
        didSet {
            let clamped = Settings.clampedVolume(volume)
            currentSource?.volume = clamped
            if volume != clamped { volume = clamped }
        }
    }

    var state: PlayerState { currentSource?.state ?? .stopped }

    init(initialStream: Stream, notificationCenter: NotificationCenter = .default,
         sourceFactory: @escaping (Stream) -> StreamSource = StreamPlayer.makeSource) {
        self.currentStream = initialStream
        self.sourceFactory = sourceFactory
        self.notificationCenter = notificationCenter
        rebuildSource(for: initialStream)
        connectivityObservers = [
            notificationCenter.addObserver(forName: .codeFMNetworkCameBack, object: nil, queue: nil) { [weak self] _ in
                guard let self, self.state == .offline, self.wantsPlayback else { return }
                self.currentSource?.play()
            },
            notificationCenter.addObserver(forName: .codeFMWillSleep, object: nil, queue: nil) { [weak self] _ in
                self?.stop()
            }
        ]
    }

    deinit {
        connectivityObservers.forEach { notificationCenter.removeObserver($0) }
    }

    /// Warm up the source so the first user click feels instant. Sources that have
    /// no meaningful work to do before `play()` default to a no-op.
    func prefetch() {
        currentSource?.prefetch()
    }

    func togglePlayback() {
        switch state {
        case .stopped, .offline:
            isPlaybackRequested = true
            currentSource?.play()
        case .loading, .playing:
            stop()
        }
    }

    func stop() {
        isPlaybackRequested = false
        currentSource?.stop()
    }

    /// Switch to a new stream. Disposes the old source. If the player was playing,
    /// starts the new source playing immediately.
    func load(stream: Stream, autoplay: Bool? = nil) {
        let wasPlaying = (state == .playing || state == .loading)
        let shouldAutoplay = autoplay ?? wasPlaying
        isPlaybackRequested = shouldAutoplay

        currentStream = stream
        rebuildSource(for: stream)
        onCurrentStreamChange?(stream)

        if shouldAutoplay { currentSource?.play() }
    }

    /// Apply a refreshed catalog entry for the loaded station. A new playback
    /// definition rebuilds the source and keeps the app's play request unless the
    /// player paused itself or the refresh disallows autoplay; other changes only replace details.
    func refresh(with stream: Stream, allowAutoplay: Bool = true) {
        guard stream.id == currentStream.id else { return }
        switch CatalogRefreshAction.decide(loaded: currentStream, refreshed: stream, isPlaybackRequested: wantsPlayback && allowAutoplay) {
        case .unchanged:
            break
        case .updateDetails:
            currentStream = stream
            onCurrentStreamChange?(stream)
        case let .reload(autoplay):
            load(stream: stream, autoplay: autoplay)
            if !autoplay { prefetch() }
        }
    }

    private func rebuildSource(for stream: Stream) {
        currentSource?.onStateChange = nil
        currentSource?.dispose()
        let source = sourceFactory(stream)
        source.volume = Settings.clampedVolume(volume)
        source.onStateChange = { [weak self] newState in
            self?.onStateChange?(newState)
        }
        currentSource = source
    }

    private static func makeSource(for stream: Stream) -> StreamSource {
        switch stream.type {
        case let .youtubeLive(videoId, channelLiveUrl, liveFallback):
            return YouTubeStreamSource(videoId: videoId, channelLiveUrl: channelLiveUrl, liveFallback: liveFallback)
        case let .directAudio(url):
            return DirectAudioStreamSource(url: url)
        }
    }
}

/// What a refreshed catalog entry for the loaded station means for the player.
/// `Stream ==` compares ids only, so the fields are compared here.
enum CatalogRefreshAction: Equatable {
    case unchanged, updateDetails
    case reload(autoplay: Bool)

    static func decide(loaded: Stream, refreshed: Stream, isPlaybackRequested: Bool) -> CatalogRefreshAction {
        if refreshed.type != loaded.type { return .reload(autoplay: isPlaybackRequested) }
        let sameDetails = refreshed.displayName == loaded.displayName
            && refreshed.subgenre == loaded.subgenre
            && refreshed.attribution == loaded.attribution
            && refreshed.description == loaded.description
            && refreshed.providerLabel == loaded.providerLabel
        return sameDetails ? .unchanged : .updateDetails
    }
}
