import AVFoundation
import CoreMedia
import Foundation

/// Shared read-only timeline surface consumed by synchronized overlays.
/// Both AVPlayer and the custom Sample Buffer engine implement this protocol,
/// so presentation features do not bind to AVPlayerItem or AVSynchronizedLayer.
public protocol PlaybackMediaClock: AnyObject {
    var currentTime: CMTime { get }
    var rate: Float { get }
    var isPaused: Bool { get }
}

/// AVPlayer fallback adapter.
public final class AVPlayerMediaClock: PlaybackMediaClock {
    private weak var player: AVPlayer?
    public init(player: AVPlayer) { self.player = player }
    public var currentTime: CMTime { player?.currentTime() ?? .invalid }
    public var rate: Float { player?.rate ?? 0 }
    public var isPaused: Bool { player?.rate == 0 }
}

/// Sample Buffer engine adapter backed by the synchronizer's actual timebase.
public final class RenderSynchronizerMediaClock: PlaybackMediaClock {
    private let synchronizer: AVSampleBufferRenderSynchronizer
    public init(synchronizer: AVSampleBufferRenderSynchronizer) { self.synchronizer = synchronizer }
    public var currentTime: CMTime {
        guard let timebase = synchronizer.timebase else { return .invalid }
        return CMTimebaseGetTime(timebase)
    }
    public var rate: Float { synchronizer.rate }
    public var isPaused: Bool { synchronizer.rate == 0 }
}
