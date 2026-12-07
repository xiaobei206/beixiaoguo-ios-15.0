import AVFoundation
import CoreMedia
import Foundation

/// Shared control surface used by PlayerManager for either playback engine.
/// Rendering and seeking are opt-in capabilities because AVPlayer and the
/// Sample Buffer engine have different display and seek lifecycles.
public protocol PlaybackEngine: AnyObject {
    var kind: PlaybackEngineKind { get }
    var mediaClock: any PlaybackMediaClock { get }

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
    case audioRendererFailed(String)
    case playbackClockStalled(String)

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
        case let .audioRendererFailed(detail):
            return "The CustomMP4Engine AAC renderer entered failed status: \(detail)"
        case let .playbackClockStalled(detail):
            return "The CustomMP4Engine media clock did not advance after startup: \(detail)"
        }
    }
}

/// AVPlayer implementation of the engine contract. PlayerManager may keep
/// direct access to player for existing AVPlayerItem/business integrations,
/// while shared UI/diagnostics consume this engine interface.
public final class AVPlayerEngine: PlaybackSeekableEngine {
    public let player: AVPlayer
    public let mediaClock: any PlaybackMediaClock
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

/// Progressive MP4 dual-renderer engine. Video and AAC audio share one
/// SampleBufferPlaybackClock / AVSampleBufferRenderSynchronizer. The host owns
/// the display layer attachment and calls displayTick() from display refresh.
/// Seek rebuilds the VT decoder from a preceding sync sample and reprerolls AAC.
public final class CustomMP4Engine: PlaybackSeekableEngine, DisplayTickPlaybackEngine {
    public let kind: PlaybackEngineKind = .beixiaoguoPlaybackCore
    public let demuxer: MP4SampleTableDemuxer
    public private(set) var videoPipeline: VideoToolboxMP4PlaybackPipeline
    public private(set) var audioPipeline: MP4AACAudioPlaybackPipeline?
    public let playbackClock: SampleBufferPlaybackClock

    public var mediaClock: any PlaybackMediaClock { playbackClock.mediaClock }
    public var videoDisplayLayer: AVSampleBufferDisplayLayer {
        videoPipeline.videoRenderer.displayLayer
    }
    public var videoPresentationSize: CGSize { videoPipeline.videoPresentationSize }
    /// Sample-table-derived presentation end; not a measured renderer timestamp.
    public var duration: CMTime { demuxer.videoTrack?.presentationEndTime ?? .invalid }
    public var synchronizer: AVSampleBufferRenderSynchronizer {
        playbackClock.synchronizer
    }

    public var videoCodecIdentifier: String { demuxer.videoTrack?.sampleDescription.format ?? "UNKNOWN" }
    public var audioCodecIdentifier: String? { demuxer.audioTrack?.sampleDescription.format }
    public var hardwareDiagnosticDescription: String { videoPipeline.hardwareDiagnosticDescription }
    public var audioPitchAlgorithm: AVAudioTimePitchAlgorithm { playbackClock.audioPitchAlgorithm }
    public var hardwareCodecSupported: Bool { videoPipeline.hardwareCodecSupported }
    public var hardwareAccelerationEnabled: Bool? { videoPipeline.hardwareAccelerationEnabled }
    public var submittedVideoSamples: Int { videoPipeline.submittedSamples }
    public var decodedVideoFrames: Int { videoPipeline.decodedFrames }
    public var pendingCompressedVideoSamples: Int { videoPipeline.pendingCompressedSamples }
    public var bufferedDecodedVideoFrames: Int { videoPipeline.bufferedDecodedFrames }
    /// Calculated queue capacity after reserving HEVC reorder and decoder in-flight slots.
    public var decodedVideoQueueCapacity: Int { videoPipeline.maximumQueuedFrames }
    public var peakBufferedDecodedVideoFrames: Int { videoPipeline.peakBufferedFrames }
    public var droppedDecodedVideoFrames: Int { videoPipeline.droppedDecodedFrames }
    public var submittedAudioSamples: Int { audioPipeline?.submittedSamples ?? 0 }
    public var latestEnqueuedVideoFrame: DecodedVideoFrame? { videoPipeline.latestEnqueuedFrame }
    public var audioRendererStatusDescription: String { playbackClock.audioRendererStatusDescription }
    public var audioRendererErrorDescription: String? { playbackClock.audioRendererErrorDescription }
    public var displayLayerStatusDescription: String {
        String(describing: videoPipeline.videoRenderer.displayLayer.status)
    }
    public var synchronizerTimeSeconds: Double { playbackClock.synchronizerTimeSeconds }

    public var playbackStateDiagnosticDescription: String {
        lock.lock()
        let isStarted = started
        let isStopped = stopped
        let isUserPaused = userPaused
        let isSeeking = seeking
        let requested = requestedRate
        let video = videoPipeline
        let audio = audioPipeline
        lock.unlock()
        return "engineStarted=\(isStarted), engineStopped=\(isStopped), userPaused=\(isUserPaused), seeking=\(isSeeking), requestedRate=\(requested), clockStarted=\(video.isClockStarted), firstFrameEnqueued=\(video.hasEnqueuedFirstFrame), audioPrimed=\(audio?.isPrimed ?? true), pendingCompressedSamples=\(video.pendingCompressedSamples), decodedQueue=\(video.bufferedDecodedFrames)"
    }

    private let lock = NSLock()
    private var started = false
    private var stopped = false
    private var userPaused = false
    private var seeking = false
    private var audioRecoveryGeneration = 0
    private var requestedRate: Float = 1.0
    private var endOfStreamGate = PlaybackEndOfStreamGate()
    private var clockProgressBaselineHostTime: TimeInterval?
    private var clockProgressBaselineMediaTime: Double?
    private var previousClockCheckHostTime: TimeInterval?

    /// Host should keep AVPlayer active and restore it from the current episode
    /// and position when this callback fires.
    public var onFailure: ((Error) -> Void)?
    /// Fired once after video/AAC drain and the shared media clock reaches duration.
    public var onPlaybackEnded: (() -> Void)?

    public static func open(
        source: any MP4ByteSource,
        maximumQueuedFrames: Int = 12,
        audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain
    ) async throws -> CustomMP4Engine {
        let windowedSource = MP4ByteSourceWindowCache(source: source)
        let demuxer = try await MP4SampleTableDemuxer.open(source: windowedSource)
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
        clock.onAutomaticAudioFlush = { [weak self] time in
            self?.scheduleAutomaticAudioRecovery(at: time)
        }
    }

    public func start(rate: Float = 1.0) throws {
        try start(rate: rate, initiallyPaused: false)
    }

    /// Starts sample submission at the requested rate, optionally holding the
    /// shared synchronizer at the first presentation timestamp for resume seeks.
    public func start(rate: Float, initiallyPaused: Bool) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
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
        requestedRate = rate
        userPaused = initiallyPaused
        clockProgressBaselineHostTime = nil
        clockProgressBaselineMediaTime = nil
        previousClockCheckHostTime = nil
        endOfStreamGate.reset()
        lock.unlock()

        do {
            // Hold the shared clock while both renderers reach their initial
            // bounded lead. The host resumes it only after video has accepted a
            // first frame and AAC has primed (or reached EOF).
            try videoPipeline.start(rate: rate, initiallyPaused: true)
            try audioPipeline?.start(rate: rate)
        } catch {
            stop()
            throw error
        }
    }

    public func pause() {
        lock.lock()
        userPaused = true
        clockProgressBaselineHostTime = nil
        clockProgressBaselineMediaTime = nil
        previousClockCheckHostTime = nil
        let currentVideo = videoPipeline
        let isSeeking = seeking
        lock.unlock()
        if !isSeeking { currentVideo.pause() }
    }

    public func resume() throws {
        lock.lock()
        guard started, !stopped else {
            lock.unlock()
            throw CustomMP4EngineError.stopped
        }
        userPaused = false
        clockProgressBaselineHostTime = nil
        clockProgressBaselineMediaTime = nil
        previousClockCheckHostTime = nil
        let currentVideo = videoPipeline
        let isSeeking = seeking
        lock.unlock()
        if !isSeeking { startPlaybackClockIfReady(currentVideo) }
    }

    public func setRate(_ rate: Float) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
        lock.lock()
        guard !stopped else {
            lock.unlock()
            throw CustomMP4EngineError.stopped
        }
        requestedRate = rate
        let currentVideo = videoPipeline
        let currentAudio = audioPipeline
        let isSeeking = seeking
        lock.unlock()
        guard !isSeeking else { return }

        try currentVideo.setRate(rate)
        try currentAudio?.setRate(rate)

        // AVSampleBufferRenderSynchronizer can still report a paused clock when
        // a rate change races with renderer recovery. If the player is known to
        // be running and its timeline has already started, reassert the requested
        // rate once. Never override an explicit pause, seek, or stopped engine.
        var resumeError: Error?
        lock.lock()
        let shouldReassertClock = started && !stopped && !userPaused && !seeking &&
            videoPipeline === currentVideo &&
            currentVideo.isClockStarted &&
            playbackClock.rate == 0
        if shouldReassertClock {
            do {
                try currentVideo.resume()
            } catch {
                resumeError = error
            }
        }
        lock.unlock()

        if let resumeError {
            handleFailure(resumeError)
            throw resumeError
        }
    }

    public func seek(to time: CMTime) async -> Bool {
        guard time.isNumeric, let videoTrack = demuxer.videoTrack else { return false }
        let seekPlan: MP4SeekPlan
        do {
            seekPlan = try videoTrack.seekPlan(to: time)
        } catch {
            return false
        }

        lock.lock()
        guard started, !stopped, !seeking else {
            lock.unlock()
            return false
        }
        seeking = true
        clockProgressBaselineHostTime = nil
        clockProgressBaselineMediaTime = nil
        previousClockCheckHostTime = nil
        audioRecoveryGeneration += 1
        let oldVideo = videoPipeline
        let oldAudio = audioPipeline
        lock.unlock()
        defer {
            lock.lock()
            seeking = false
            lock.unlock()
        }

        await oldVideo.stopAndWait()
        await oldAudio?.stopAndFlush(from: time)

        do {
            let nextVideo = try VideoToolboxMP4PlaybackPipeline(
                demuxer: demuxer,
                videoTrack: videoTrack,
                playbackClock: playbackClock,
                videoRenderer: oldVideo.videoRenderer,
                startSampleIndex: seekPlan.decodeStartSampleIndex,
                initialMediaTime: seekPlan.targetPresentationTime,
                discardDecodedFramesBefore: seekPlan.targetPresentationTime
            )
            var nextAudio: MP4AACAudioPlaybackPipeline?
            if let audioTrack = demuxer.audioTrack,
               let audioStart = audioTrack.samples.firstIndex(where: {
                   $0.isInPresentationRange &&
                   CMTimeCompare($0.presentationTime, seekPlan.targetPresentationTime) >= 0
               }) {
                nextAudio = try MP4AACAudioPlaybackPipeline(
                    demuxer: demuxer,
                    audioTrack: audioTrack,
                    playbackClock: playbackClock,
                    startSampleIndex: audioStart
                )
            }
            nextVideo.onFailure = { [weak self] error in self?.handleFailure(error) }
            nextAudio?.onFailure = { [weak self] error in self?.handleFailure(error) }

            lock.lock()
            guard !stopped else {
                lock.unlock()
                nextVideo.stop()
                nextAudio?.stop()
                return false
            }
            videoPipeline = nextVideo
            audioPipeline = nextAudio
            endOfStreamGate.reset()
            let rate = requestedRate
            lock.unlock()

            try nextVideo.start(rate: rate, initiallyPaused: true)
            try nextAudio?.start(rate: rate)
            startPlaybackClockIfReady(nextVideo)
            return true
        } catch {
            handleFailure(error)
            return false
        }
    }

    private func scheduleAutomaticAudioRecovery(at requestedTime: CMTime) {
        lock.lock()
        guard started, !stopped, !seeking else {
            lock.unlock()
            return
        }
        audioRecoveryGeneration += 1
        let recovery = audioRecoveryGeneration
        let oldAudio = audioPipeline
        let rate = requestedRate
        lock.unlock()

        Task { [weak self] in
            await self?.recoverAudioAfterAutomaticFlush(
                at: requestedTime,
                replacing: oldAudio,
                generation: recovery
            )
        }
    }

    private func recoverAudioAfterAutomaticFlush(
        at requestedTime: CMTime,
        replacing oldAudio: MP4AACAudioPlaybackPipeline?,
        generation recovery: Int
    ) async {
        guard let oldAudio else { return }
        let restartTime = requestedTime.isNumeric ? requestedTime : mediaClock.currentTime
        guard restartTime.isNumeric else { return }

        // Stop the prior cursor and fully clear its timeline before installing
        // the replacement reader. Renderer flush/enqueue are serialized by the
        // shared SampleBufferPlaybackClock.
        await oldAudio.stopAndFlush(from: restartTime)

        guard let audioTrack = demuxer.audioTrack else { return }
        let nextIndex = audioTrack.samples.firstIndex(where: {
            $0.isInPresentationRange && CMTimeCompare($0.presentationTime, restartTime) >= 0
        }) ?? audioTrack.samples.count

        guard nextIndex < audioTrack.samples.count else {
            lock.lock()
            if !stopped, !seeking, audioRecoveryGeneration == recovery {
                audioPipeline = nil
            }
            lock.unlock()
            return
        }

        do {
            let nextAudio = try MP4AACAudioPlaybackPipeline(
                demuxer: demuxer,
                audioTrack: audioTrack,
                playbackClock: playbackClock,
                startSampleIndex: nextIndex
            )
            nextAudio.onFailure = { [weak self] error in self?.handleFailure(error) }

            lock.lock()
            guard !stopped, !seeking, audioRecoveryGeneration == recovery else {
                lock.unlock()
                // This replacement has not started and has not enqueued audio.
                // Do not flush the shared renderer: a newer generation may
                // already be feeding it.
                return
            }
            audioPipeline = nextAudio
            let currentRate = requestedRate
            lock.unlock()

            try nextAudio.start(rate: currentRate)
        } catch {
            handleFailure(error)
        }
    }

    @discardableResult
    public func displayTick() throws -> PlaybackVideoOutputTick {
        if let audioFailure = playbackClock.audioRendererFailure {
            handleFailure(audioFailure)
            throw audioFailure
        }

        let tick = try videoPipeline.displayTick()
        if let audioFailure = playbackClock.audioRendererFailure {
            handleFailure(audioFailure)
            throw audioFailure
        }

        startPlaybackClockIfReady(videoPipeline)
        if let audioFailure = playbackClock.audioRendererFailure {
            handleFailure(audioFailure)
            throw audioFailure
        }
        if let stallFailure = playbackClockStallErrorIfNeeded() {
            handleFailure(stallFailure)
            throw stallFailure
        }
        reportPlaybackEndIfReady()
        return tick
    }

    /// Any non-user-paused, non-seeking timeline must advance media time by
    /// at least 50ms within three seconds, regardless of synchronizer rate.
    private func playbackClockStallErrorIfNeeded() -> Error? {
        let now = ProcessInfo.processInfo.systemUptime
        let mediaSeconds = mediaClock.currentTime.seconds
        let currentRate = playbackClock.rate
        let hasFirstFrame = videoPipeline.hasEnqueuedFirstFrame
        let audioIsPrimed = audioPipeline?.isPrimed ?? true
        let submittedVideo = videoPipeline.submittedSamples
        let decodedQueue = videoPipeline.bufferedDecodedFrames
        let submittedAAC = audioPipeline?.submittedSamples ?? 0
        let audioStatus = playbackClock.audioRendererStatusDescription
        let audioError = playbackClock.audioRendererErrorDescription ?? "none"
        let displayStatus = displayLayerStatusDescription
        let synchronizerSeconds = playbackClock.synchronizerTimeSeconds
        lock.lock()
        defer { lock.unlock() }

        guard started, !stopped, !userPaused, !seeking else {
            clockProgressBaselineHostTime = nil
            clockProgressBaselineMediaTime = nil
            previousClockCheckHostTime = nil
            return nil
        }

        guard mediaSeconds.isFinite, mediaSeconds >= 0 else {
            clockProgressBaselineHostTime = nil
            clockProgressBaselineMediaTime = nil
            previousClockCheckHostTime = now
            return nil
        }

        if let previous = previousClockCheckHostTime, now - previous > 0.5 {
            // A display-link/PiP scheduling gap is not evidence of a decode stall.
            clockProgressBaselineHostTime = now
            clockProgressBaselineMediaTime = mediaSeconds
            previousClockCheckHostTime = now
            return nil
        }
        previousClockCheckHostTime = now

        guard let baselineHost = clockProgressBaselineHostTime,
              let baselineMedia = clockProgressBaselineMediaTime else {
            clockProgressBaselineHostTime = now
            clockProgressBaselineMediaTime = mediaSeconds
            return nil
        }
        let mediaProgressed = mediaSeconds - baselineMedia >= 0.05
        if mediaProgressed {
            clockProgressBaselineHostTime = now
            clockProgressBaselineMediaTime = mediaSeconds
            return nil
        }
        guard PlaybackStartupWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: now - baselineHost,
            timeout: 3.0,
            userPaused: userPaused,
            seeking: seeking,
            mediaProgressed: false
        ) else { return nil }

        let detail = String(
            format: "mediaClock=%.3f sec, synchronizerTime=%.3f sec, synchronizerRate=%.2fx, hasEnqueuedFirstFrame=%@, audioIsPrimed=%@, submittedVideo=%d, decodedQueue=%d, submittedAAC=%d, audioRendererStatus=%@, audioRendererError=%@, displayLayerStatus=%@",
            mediaSeconds,
            synchronizerSeconds,
            Double(currentRate),
            String(hasFirstFrame),
            String(audioIsPrimed),
            submittedVideo,
            decodedQueue,
            submittedAAC,
            audioStatus,
            audioError,
            displayStatus
        )
        clockProgressBaselineHostTime = nil
        clockProgressBaselineMediaTime = nil
        previousClockCheckHostTime = nil
        return CustomMP4EngineError.playbackClockStalled(detail)
    }

    private func reportPlaybackEndIfReady() {
        guard duration.isNumeric else { return }
        let endTime = duration
        let currentTime = mediaClock.currentTime

        lock.lock()
        let readiness = PlaybackEndOfStreamReadiness(
            videoSamplesSubmitted: videoPipeline.hasSubmittedAllSamples,
            videoDecoderDrained: videoPipeline.hasDrainedDecoder,
            decodedVideoQueueDrained: videoPipeline.isPresentationQueueDrained,
            finalVideoFrameEnqueued: videoPipeline.hasEnqueuedFinalPresentationFrame,
            audioSamplesSubmitted: audioPipeline?.isFinished ?? true,
            mediaClockReachedEnd: currentTime.isNumeric && CMTimeCompare(currentTime, endTime) >= 0,
            playbackClockAdvancing: !stopped && !userPaused && !seeking && playbackClock.rate > 0
        )
        let shouldNotify = endOfStreamGate.shouldEmit(for: readiness)
        let callback = shouldNotify ? onPlaybackEnded : nil
        lock.unlock()

        guard shouldNotify else { return }
        // Freeze at the sample-table presentation boundary; don't let position grow forever.
        playbackClock.pause(at: endTime)
        callback?()
    }

    private func startPlaybackClockIfReady(_ video: VideoToolboxMP4PlaybackPipeline) {
        lock.lock()
        let mayStart = !stopped && !userPaused && !seeking
        let audioReady = audioPipeline?.isPrimed ?? true
        lock.unlock()
        guard mayStart, audioReady, video.hasEnqueuedFirstFrame, !video.isClockStarted else { return }
        do {
            try video.resume()
        } catch {
            handleFailure(error)
        }
    }

    public func stop() {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        audioRecoveryGeneration += 1
        let audio = audioPipeline
        let video = videoPipeline
        onFailure = nil
        onPlaybackEnded = nil
        lock.unlock()

        playbackClock.onAutomaticAudioFlush = nil
        audio?.onFailure = nil
        video.onFailure = nil
        playbackClock.pause()
        audio?.stop(flushFrom: mediaClock.currentTime)
        video.stop()
    }

    /// Waits for audio renderer flush and VideoToolbox invalidation before a
    /// replacement episode allocates its own decoder/render queues.
    public func stopAndWait() async {
        lock.lock()
        if !stopped {
            stopped = true
            audioRecoveryGeneration += 1
        }
        let audio = audioPipeline
        let video = videoPipeline
        onFailure = nil
        onPlaybackEnded = nil
        lock.unlock()

        playbackClock.onAutomaticAudioFlush = nil
        audio?.onFailure = nil
        video.onFailure = nil
        playbackClock.pause()
        await audio?.stopAndFlush(from: mediaClock.currentTime)
        await video.stopAndWait()
    }

    private func handleFailure(_ error: Error) {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        audioRecoveryGeneration += 1
        let audio = audioPipeline
        let handler = onFailure
        lock.unlock()

        playbackClock.pause()
        audio?.stop(flushFrom: mediaClock.currentTime)
        videoPipeline.stop()
        handler?(error)
    }
}
