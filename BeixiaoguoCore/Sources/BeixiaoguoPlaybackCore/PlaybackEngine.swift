import AVFoundation
import CoreMedia
import Foundation

public enum PlaybackEngineKind: String, Equatable {
    case avPlayer
    case customMP4
}

/// Shared control surface used by PlayerManager for either playback engine.
/// Rendering and seeking are opt-in capabilities because AVPlayer and the
/// Sample Buffer engine have different display and seek lifecycles.
public protocol PlaybackEngine: AnyObject {
    var kind: PlaybackEngineKind { get }
    var mediaClock: PlaybackMediaClock { get }

    func start(rate: Float) throws
    func pause()
    func resume() throws
    func setRate(_ rate: Float) throws
    func stop()
}

public protocol PlaybackSeekableEngine: PlaybackEngine {
    func seek(to time: CMTime) async -> Bool
}

public protocol DisplayTickPlaybackEngine: PlaybackEngine {
    var videoDisplayLayer: AVSampleBufferDisplayLayer { get }
    @discardableResult
    func displayTick() throws -> PlaybackVideoOutputTick
}

public enum CustomMP4EngineError: Error, Equatable, LocalizedError {
    case missingVideoTrack
    case emptyVideoTrack
    case alreadyStarted
    case stopped

    public var errorDescription: String? {
        switch self {
        case .missingVideoTrack:
            return "The progressive MP4 contains no supported video track."
        case .emptyVideoTrack:
            return "The progressive MP4 video track contains no samples."
        case .alreadyStarted:
            return "A CustomMP4Engine instance can only be started once."
        case .stopped:
            return "The CustomMP4Engine instance has been stopped."
        }
    }
}

/// AVPlayer implementation of the engine contract. PlayerManager may keep
/// direct access to player for existing AVPlayerItem/business integrations,
/// while shared UI/diagnostics consume this engine interface.
public final class AVPlayerEngine: PlaybackSeekableEngine {
    public let player: AVPlayer
    public let mediaClock: AVPlayerMediaClock
    public let kind: PlaybackEngineKind = .avPlayer

    private var requestedRate: Float = 1.0
    private var stopped = false

    public init(player: AVPlayer = AVPlayer()) {
        self.player = player
        mediaClock = AVPlayerMediaClock(player: player)
    }

    public func start(rate: Float = 1.0) throws {
        try Self.validate(rate)
        guard !stopped else { throw CustomMP4EngineError.stopped }
        requestedRate = rate
        player.playImmediately(atRate: rate)
    }

    public func pause() {
        player.pause()
    }

    public func resume() throws {
        guard !stopped else { throw CustomMP4EngineError.stopped }
        player.playImmediately(atRate: requestedRate)
    }

    public func setRate(_ rate: Float) throws {
        try Self.validate(rate)
        guard !stopped else { throw CustomMP4EngineError.stopped }
        requestedRate = rate
        if player.rate > 0 {
            player.rate = rate
        }
    }

    public func seek(to time: CMTime) async -> Bool {
        guard !stopped, time.isNumeric else { return false }
        return await withCheckedContinuation { continuation in
            player.seek(
                to: time,
                toleranceBefore: .zero,
                toleranceAfter: .zero
            ) { finished in
                continuation.resume(returning: finished)
            }
        }
    }

    /// Preserve the AVPlayerItem when stopping the engine; the owning manager
    /// decides whether an episode is replaced or playback simply pauses.
    public func stop() {
        stopped = true
        player.pause()
    }

    private static func validate(_ rate: Float) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
    }
}

/// Progressive MP4 dual-renderer engine. Video and AAC audio are connected to
/// one SampleBufferPlaybackClock / AVSampleBufferRenderSynchronizer. The host
/// must attach videoDisplayLayer to its view and drive displayTick() from a
/// display refresh callback. Seeking is deliberately not advertised until
/// decoder-generation rebuild and audio repreroll are integrated end to end.
public final class CustomMP4Engine: DisplayTickPlaybackEngine {
    public let kind: PlaybackEngineKind = .customMP4
    public let demuxer: MP4SampleTableDemuxer
    public let videoPipeline: VideoToolboxMP4PlaybackPipeline
    public let audioPipeline: MP4AACAudioPlaybackPipeline?
    public let playbackClock: SampleBufferPlaybackClock

    public var mediaClock: PlaybackMediaClock { playbackClock.mediaClock }
    public var videoDisplayLayer: AVSampleBufferDisplayLayer {
        videoPipeline.videoRenderer.displayLayer
    }
    public var synchronizer: AVSampleBufferRenderSynchronizer {
        playbackClock.synchronizer
    }

    private let lock = NSLock()
    private var started = false
    private var stopped = false

    /// Host should keep AVPlayer active and restore it from the current episode
    /// and position when this callback fires.
    public var onFailure: ((Error) -> Void)?

    public static func open(
        source: any MP4ByteSource,
        maximumQueuedFrames: Int = 12,
        audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain
    ) async throws -> CustomMP4Engine {
        let demuxer = try await MP4SampleTableDemuxer.open(source: source)
        return try CustomMP4Engine(
            demuxer: demuxer,
            maximumQueuedFrames: maximumQueuedFrames,
            audioPitchAlgorithm: audioPitchAlgorithm
        )
    }

    public init(
        demuxer: MP4SampleTableDemuxer,
        maximumQueuedFrames: Int = 12,
        audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain
    ) throws {
        guard let videoTrack = demuxer.videoTrack else {
            throw CustomMP4EngineError.missingVideoTrack
        }
        guard !videoTrack.samples.isEmpty else {
            throw CustomMP4EngineError.emptyVideoTrack
        }

        self.demuxer = demuxer
        let clock = SampleBufferPlaybackClock(audioPitchAlgorithm: audioPitchAlgorithm)
        playbackClock = clock
        let video = try VideoToolboxMP4PlaybackPipeline(
            demuxer: demuxer,
            videoTrack: videoTrack,
            maximumQueuedFrames: maximumQueuedFrames,
            playbackClock: clock
        )
        videoPipeline = video

        if let audioTrack = demuxer.audioTrack {
            audioPipeline = try MP4AACAudioPlaybackPipeline(
                demuxer: demuxer,
                audioTrack: audioTrack,
                playbackClock: clock
            )
        } else {
            audioPipeline = nil
        }

        video.onFailure = { [weak self] error in
            self?.handleFailure(error)
        }
        audioPipeline?.onFailure = { [weak self] error in
            self?.handleFailure(error)
        }
    }

    public func start(rate: Float = 1.0) throws {
        lock.lock()
        guard !started else {
            lock.unlock()
            throw CustomMP4EngineError.alreadyStarted
        }
        guard !stopped else {
            lock.unlock()
            throw CustomMP4EngineError.stopped
        }
        started = true
        lock.unlock()

        do {
            try videoPipeline.start(rate: rate)
            try audioPipeline?.start()
        } catch {
            stop()
            throw error
        }
    }

    public func pause() {
        playbackClock.pause()
    }

    public func resume() throws {
        lock.lock()
        guard started, !stopped else {
            lock.unlock()
            throw CustomMP4EngineError.stopped
        }
        lock.unlock()
        try videoPipeline.resume()
    }

    public func setRate(_ rate: Float) throws {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            throw CustomMP4EngineError.stopped
        }
        lock.unlock()
        try videoPipeline.setRate(rate)
    }

    @discardableResult
    public func displayTick() throws -> PlaybackVideoOutputTick {
        try videoPipeline.displayTick()
    }

    public func stop() {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        lock.unlock()

        playbackClock.pause()
        audioPipeline?.stop(flushFrom: mediaClock.currentTime)
        videoPipeline.stop()
    }

    private func handleFailure(_ error: Error) {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        let handler = onFailure
        lock.unlock()

        playbackClock.pause()
        audioPipeline?.stop(flushFrom: mediaClock.currentTime)
        videoPipeline.stop()
        handler?(error)
    }
}
