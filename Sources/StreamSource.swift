import Foundation

/// The cancellable network boundary used while resolving a playlist.
protocol StreamDataTask {
    func resume()
    func cancel()
}

extension URLSessionDataTask: StreamDataTask {}

/// Abstracts a single playable audio source. Implementations own all transport state
/// for one stream; `StreamPlayer` instantiates a new source whenever the user switches
/// stream and disposes the old one.
protocol StreamSource: AnyObject {
    var state: PlayerState { get }
    var onStateChange: ((PlayerState) -> Void)? { get set }
    var volume: Float { get set }
    func play()
    func stop()
    func dispose()
    /// Eagerly do work needed to make `play()` feel instant. Optional — default empty.
    func prefetch()
    /// True when the app asked to play but the player paused itself (a media
    /// key, say) and nothing has played since. Only the YouTube source can
    /// tell: a failed direct-audio item reports `.stopped` too. Default false.
    var isPausedByPlayer: Bool { get }
}

extension StreamSource {
    func prefetch() {}
    var isPausedByPlayer: Bool { false }
}
