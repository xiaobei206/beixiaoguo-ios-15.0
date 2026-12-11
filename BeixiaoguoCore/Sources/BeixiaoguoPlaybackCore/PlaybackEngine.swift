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

public enum CustomMP4SeekOutcome: Equatable {
    case completed
    case superseded
    case failed

    static func resolve(succeeded: Bool, isStopped: Bool, isLatest: Bool) -> Self {
        if succeeded && !isStopped && isLatest { return .completed }
        if !isStopped && !isLatest { return .superseded }
        return .failed
    }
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
    case startupWatchdogTimedOut(String)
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
        case let .startupWatchdogTimedOut(detail):
            return "The CustomMP4Engine startup did not reach its first-frame/audio-ready gates: \(detail)"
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
    public var hasEnqueuedFirstFrame: Bool { videoPipeline.hasEnqueuedFirstFrame }
    public var hasCommittedFirstFrame: Bool {
        lock.lock()
        defer { lock.unlock() }
        return firstFrameCommitted
    }

    public func markFirstFrameCommitted() {
        lock.lock()
        guard started, !stopped, !firstFrameCommitted else {
            lock.unlock()
            return
        }
        firstFrameCommitted = true
        lock.unlock()
    }
    public var isWaitingForData: Bool {
        videoPipeline.isWaitingForSourceData || (audioPipeline?.isWaitingForSourceData ?? false)
    }
    public var isUserPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return userPaused
    }
    public var requestedPlaybackRate: Float {
        lock.lock()
        defer { lock.unlock() }
        return requestedRate
    }

    /// True once the end-of-stream gate has accepted the final video/audio drain.
    /// PiP uses this to report an ended item as paused without tying its callback
    /// to an engine instance that may be replaced by the next episode.
    public var isAtEndOfStream: Bool {
        lock.lock()
        defer { lock.unlock() }
        return endOfStreamGate.didEmit
    }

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
        let committedFrame = hasCommittedFirstFrame
        return "engineStarted=\(isStarted), engineStopped=\(isStopped), userPaused=\(isUserPaused), seeking=\(isSeeking), requestedRate=\(requested), clockStarted=\(video.isClockStarted), firstFrameEnqueued=\(video.hasEnqueuedFirstFrame), firstFrameCommitted=\(committedFrame), audioPrimed=\(audio?.isPrimed ?? true), pendingCompressedSamples=\(video.pendingCompressedSamples), decodedQueue=\(video.bufferedDecodedFrames)"
    }

    private let lock = NSLock()
    private var started = false
    private var stopped = false
    private var userPaused = false
    private var seeking = false
    private struct PendingSeek {
        let time: CMTime
        let generation: Int
        let continuation: CheckedContinuation<CustomMP4SeekOutcome, Never>
    }
    private var latestSeekGeneration = 0
    private var pendingSeekRequest: PendingSeek?
    private var seekWorkerRunning = false
    private var audioRecoveryGeneration = 0
    private var controlGeneration = 0
    private var requestedRate: Float = 1.0
    private var firstFrameCommitted = false
    private var endOfStreamGate = PlaybackEndOfStreamGate()

    private let watchdogQueue = DispatchQueue(
        label: "com.beixiaoguo.playback.watchdog",
        qos: .userInitiated
    )
    private var watchdogTimer: DispatchSourceTimer?
    private var watchdogPhase: PlaybackWatchdogPhase = .stopped
    private var watchdogStartupValidated = false
    private var watchdogStartupElapsed: TimeInterval = 0
    private var watchdogLastTickHostTime: TimeInterval?
    private var watchdogStallBaselineHostTime: TimeInterval?
    private var watchdogStallBaselineMediaTime: Double?
    private var watchdogResumeGraceUntil: TimeInterval = 0
    private var watchdogBufferingStartTime: TimeInterval?
    private var configuredBufferingTimeout: TimeInterval = 18.0
    private var watchdogLastClockProgress = "unknown"
    private var diagnosticSessionID = 0
    private var diagnosticEpisodeID = "UNKNOWN"

    /// Diagnostic events are delivered off the media callback path.
    public var onDiagnostic: ((String) -> Void)?

    /// Continuous source-data wait timeout, independent from the 3-second clock stall guard.
    public var bufferingWatchdogTimeout: TimeInterval {
        get {
            lock.lock()
            defer { lock.unlock() }
            return configuredBufferingTimeout
        }
        set {
            guard newValue.isFinite, newValue >= 5, newValue <= 120 else { return }
            lock.lock()
            configuredBufferingTimeout = newValue
            lock.unlock()
        }
    }

    /// Host should keep AVPlayer active and restore it from the current episode
    /// and position when this callback fires.
    public var onFailure: ((Error) -> Void)?
    /// Fired once after video/AAC drain and the shared media clock reaches duration.
    public var onPlaybackEnded: (() -> Void)?

    public static func open(
        source: any MP4ByteSource,
        maximumQueuedFrames: Int = 12,
        audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain,
        playbackClock: SampleBufferPlaybackClock? = nil,
        videoRenderer: SampleBufferVideoRenderer? = nil
    ) async throws -> CustomMP4Engine {
        let windowedSource = MP4ByteSourceWindowCache(source: source)
        let demuxer = try await MP4SampleTableDemuxer.open(source: windowedSource)
        return try CustomMP4Engine(
            demuxer: demuxer,
            maximumQueuedFrames: maximumQueuedFrames,
            audioPitchAlgorithm: audioPitchAlgorithm,
            playbackClock: playbackClock,
            videoRenderer: videoRenderer
        )
    }

    public init(
        demuxer: MP4SampleTableDemuxer,
        maximumQueuedFrames: Int = 12,
        audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain,
        playbackClock existingPlaybackClock: SampleBufferPlaybackClock? = nil,
        videoRenderer existingVideoRenderer: SampleBufferVideoRenderer? = nil
    ) throws {
        guard let videoTrack = demuxer.videoTrack else {
            throw CustomMP4EngineError.missingVideoTrack
        }
        guard !videoTrack.samples.isEmpty else {
            throw CustomMP4EngineError.emptyVideoTrack
        }

        self.demuxer = demuxer
        let clock: SampleBufferPlaybackClock
        if let existingPlaybackClock, !existingPlaybackClock.audioRendererIsFailed {
            clock = existingPlaybackClock
            if clock.audioPitchAlgorithm != audioPitchAlgorithm {
                clock.pause()
                clock.audioPitchAlgorithm = audioPitchAlgorithm
            }
        } else {
            clock = SampleBufferPlaybackClock(audioPitchAlgorithm: audioPitchAlgorithm)
        }
        playbackClock = clock

        let reusableRenderer: SampleBufferVideoRenderer?
        if let existingVideoRenderer,
           existingVideoRenderer.synchronizer === clock.synchronizer,
           !existingVideoRenderer.isFailed {
            if existingVideoRenderer.requiresFlushToResumeDecoding {
                existingVideoRenderer.flush()
            }
            reusableRenderer = existingVideoRenderer
        } else {
            reusableRenderer = nil
        }

        let video = try VideoToolboxMP4PlaybackPipeline(
            demuxer: demuxer,
            videoTrack: videoTrack,
            maximumQueuedFrames: maximumQueuedFrames,
            playbackClock: clock,
            videoRenderer: reusableRenderer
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
        video.onDiagnostic = { [weak self] message in
            self?.onDiagnostic?(message)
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
        firstFrameCommitted = false
        controlGeneration += 1
        endOfStreamGate.reset()
        watchdogPhase = initiallyPaused ? .suspendedUserPause : .startup
        watchdogStartupValidated = false
        watchdogStartupElapsed = 0
        watchdogLastTickHostTime = ProcessInfo.processInfo.systemUptime
        watchdogStallBaselineHostTime = nil
        watchdogStallBaselineMediaTime = nil
        watchdogResumeGraceUntil = 0
        lock.unlock()

        do {
            try videoPipeline.start(rate: rate, initiallyPaused: true)
            try audioPipeline?.start(rate: rate)
            startWatchdog()
        } catch {
            stop()
            throw error
        }
    }

    public func setDiagnosticIdentity(sessionID: Int, episodeID: String) {
        lock.lock()
        diagnosticSessionID = sessionID
        diagnosticEpisodeID = episodeID
        lock.unlock()
    }

    public func pause() {
        lock.lock()
        userPaused = true
        controlGeneration += 1
        watchdogStallBaselineHostTime = nil
        watchdogStallBaselineMediaTime = nil
        let currentVideo = videoPipeline
        let isSeeking = seeking
        watchdogPhase = .suspendedUserPause
        if !isSeeking { currentVideo.pause() }
        lock.unlock()
        onDiagnostic?(watchdogEvent("WATCHDOG_SUSPENDED_USER_PAUSE", phase: .suspendedUserPause))
    }

    public func resume() throws {
        lock.lock()
        guard started, !stopped else {
            lock.unlock()
            throw CustomMP4EngineError.stopped
        }
        userPaused = false
        controlGeneration += 1
        watchdogStallBaselineHostTime = nil
        watchdogStallBaselineMediaTime = nil
        watchdogResumeGraceUntil = ProcessInfo.processInfo.systemUptime + 2.0
        watchdogPhase = watchdogStartupValidated ? .playback : .startup
        let currentVideo = videoPipeline
        let isSeeking = seeking
        do {
            if !isSeeking { try startPlaybackClockIfReadyLocked(currentVideo) }
        } catch {
            lock.unlock()
            handleFailure(error)
            throw error
        }
        lock.unlock()
        if !isSeeking {
            onDiagnostic?(watchdogEvent("WATCHDOG_RESUMED", phase: nil))
        }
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

        // Rate changes update decode-ahead and requested speed. While paused,
        // they must never restore the synchronizer rate.
        var resumeError: Error?
        lock.lock()
        let shouldReassertClock = started && !stopped && !userPaused && !seeking &&
            videoPipeline === currentVideo &&
            currentVideo.isClockStarted &&
            playbackClock.rate <= 0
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
        await seekWithOutcome(to: time) == .completed
    }

    public func seekWithOutcome(to time: CMTime) async -> CustomMP4SeekOutcome {
        guard time.isNumeric else { return .failed }
        return await withCheckedContinuation { (continuation: CheckedContinuation<CustomMP4SeekOutcome, Never>) in
            lock.lock()
            guard started, !stopped else {
                lock.unlock()
                continuation.resume(returning: .failed)
                return
            }
            latestSeekGeneration += 1
            let request = PendingSeek(
                time: time,
                generation: latestSeekGeneration,
                continuation: continuation
            )
            let superseded = pendingSeekRequest
            pendingSeekRequest = request
            let shouldStartWorker = !seekWorkerRunning
            if shouldStartWorker { seekWorkerRunning = true }
            lock.unlock()

            // A request not yet in flight is replaced immediately; this is an
            // expected latest-wins outcome, not a playback-engine failure.
            superseded?.continuation.resume(returning: .superseded)
            if shouldStartWorker {
                Task { [weak self] in await self?.drainLatestSeekRequests() }
            }
        }
    }

    private func drainLatestSeekRequests() async {
        while true {
            lock.lock()
            guard let request = pendingSeekRequest else {
                seekWorkerRunning = false
                lock.unlock()
                return
            }
            pendingSeekRequest = nil
            lock.unlock()

            let succeeded = await performSeek(to: request.time, generation: request.generation)
            lock.lock()
            let isStopped = stopped
            let isLatest = latestSeekGeneration == request.generation && pendingSeekRequest == nil
            lock.unlock()
            request.continuation.resume(returning: CustomMP4SeekOutcome.resolve(
                succeeded: succeeded,
                isStopped: isStopped,
                isLatest: isLatest
            ))
        }
    }

    private func performSeek(to requestedTime: CMTime, generation: Int) async -> Bool {
        guard requestedTime.isNumeric, let videoTrack = demuxer.videoTrack else { return false }
        let seekPlan: MP4SeekPlan
        do {
            seekPlan = try videoTrack.seekPlan(to: requestedTime)
        } catch {
            // Permit at most one track-timescale tick of positive rounding drift
            // past the presentation end. Larger requests remain invalid.
            guard let end = videoTrack.presentationEndTime else { return false }
            let scale = videoTrack.mediaTimescale
            guard end.isNumeric, scale > 0,
                  CMTimeCompare(requestedTime, end) > 0 else { return false }
            let oneTrackTick = CMTime(value: 1, timescale: scale)
            let permittedEnd = CMTimeAdd(end, oneTrackTick)
            guard permittedEnd.isNumeric,
                  CMTimeCompare(requestedTime, permittedEnd) <= 0 else { return false }
            do {
                seekPlan = try videoTrack.seekPlan(to: end)
            } catch {
                return false
            }
        }

        lock.lock()
        guard started, !stopped, !seeking, latestSeekGeneration == generation else {
            lock.unlock()
            return false
        }
        seeking = true
        controlGeneration += 1
        watchdogPhase = .suspendedSeek
        watchdogStallBaselineHostTime = nil
        watchdogStallBaselineMediaTime = nil
        watchdogResumeGraceUntil = ProcessInfo.processInfo.systemUptime + 2.0
        audioRecoveryGeneration += 1
        let oldVideo = videoPipeline
        let oldAudio = audioPipeline
        lock.unlock()
        onDiagnostic?(watchdogEvent("WATCHDOG_SUSPENDED_SEEK", phase: .suspendedSeek))
        defer {
            lock.lock()
            seeking = false
            controlGeneration += 1
            watchdogResumeGraceUntil = ProcessInfo.processInfo.systemUptime + 2.0
            watchdogStallBaselineHostTime = nil
            watchdogStallBaselineMediaTime = nil
            let shouldResumeWatchdog = !userPaused
            if shouldResumeWatchdog {
                watchdogPhase = watchdogStartupValidated ? .playback : .startup
            } else {
                watchdogPhase = .suspendedUserPause
            }
            let currentVideo = videoPipeline
            let shouldReevaluateClock = shouldResumeWatchdog && !stopped &&
                started && pendingSeekRequest == nil
            lock.unlock()
            if shouldReevaluateClock {
                startPlaybackClockIfReady(currentVideo)
            }
            if shouldResumeWatchdog {
                onDiagnostic?(watchdogEvent("WATCHDOG_RESUMED", phase: nil))
            }
        }

        await oldVideo.stopAndWait()
        guard isLatestSeekRequest(generation) else { return false }
        await oldAudio?.stopAndFlush(from: seekPlan.targetPresentationTime)
        guard isLatestSeekRequest(generation) else { return false }

        do {
            let nextVideo = try VideoToolboxMP4PlaybackPipeline(
                demuxer: demuxer,
                videoTrack: videoTrack,
                maximumQueuedFrames: oldVideo.maximumQueuedFrames,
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
            nextVideo.onDiagnostic = { [weak self] message in self?.onDiagnostic?(message) }
            nextAudio?.onFailure = { [weak self] error in self?.handleFailure(error) }

            lock.lock()
            guard !stopped, seeking, latestSeekGeneration == generation else {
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
            return isLatestSeekRequest(generation)
        } catch {
            handleFailure(error)
            return false
        }
    }

    private func isLatestSeekRequest(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !stopped && latestSeekGeneration == generation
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
        try displayTick(refreshRate: nil)
    }

    @discardableResult
    public func displayTick(refreshRate: Int32?) throws -> PlaybackVideoOutputTick {
        if let audioFailure = playbackClock.audioRendererFailure {
            handleFailure(audioFailure)
            throw audioFailure
        }

        let tick = try videoPipeline.displayTick(refreshRate: refreshRate)
        if let audioFailure = playbackClock.audioRendererFailure {
            handleFailure(audioFailure)
            throw audioFailure
        }

        startPlaybackClockIfReady(videoPipeline)
        if let audioFailure = playbackClock.audioRendererFailure {
            handleFailure(audioFailure)
            throw audioFailure
        }
        reportPlaybackEndIfReady()
        return tick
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
        do {
            try startPlaybackClockIfReadyLocked(video)
        } catch {
            lock.unlock()
            handleFailure(error)
            return
        }
        lock.unlock()
    }

    // Caller holds the engine state lock; serialize this with Pause.
    private func startPlaybackClockIfReadyLocked(_ video: VideoToolboxMP4PlaybackPipeline) throws {
        let audioReady = audioPipeline?.isPrimed ?? true
        let shouldResume = PlaybackClockResumePolicy.shouldResume(
            hasEnqueuedFirstFrame: video.hasEnqueuedFirstFrame,
            audioPrimed: audioReady,
            requestedRate: requestedRate,
            clockStarted: video.isClockStarted,
            synchronizerRate: playbackClock.rate,
            userPaused: userPaused,
            seeking: seeking,
            endOfFile: endOfStreamGate.didEmit
        ) && !stopped && started && !seeking &&
            pendingSeekRequest == nil && videoPipeline === video
        guard shouldResume else { return }
        try video.resume()
        let now = ProcessInfo.processInfo.systemUptime
        watchdogStallBaselineHostTime = now
        watchdogStallBaselineMediaTime = mediaClock.currentTime.seconds
        watchdogResumeGraceUntil = now + 2.0
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250), leeway: .milliseconds(40))
        timer.setEventHandler { [weak self] in self?.evaluateWatchdog() }
        lock.lock()
        guard !stopped, started else {
            lock.unlock()
            timer.cancel()
            return
        }
        watchdogTimer?.cancel()
        watchdogTimer = timer
        lock.unlock()
        timer.resume()
    }

    private func cancelWatchdogLocked() -> DispatchSourceTimer? {
        let timer = watchdogTimer
        watchdogTimer = nil
        watchdogPhase = .stopped
        return timer
    }

    private func watchdogEvent(_ name: String, phase: PlaybackWatchdogPhase?) -> String {
        lock.lock()
        let actualPhase = phase ?? watchdogPhase
        let paused = userPaused
        let seekingValue = seeking
        let rate = requestedRate
        let syncRate = playbackClock.rate
        let mediaTime = mediaClock.currentTime.seconds
        let lastProgress = watchdogLastClockProgress
        let session = diagnosticSessionID
        let episode = diagnosticEpisodeID
        let eof = endOfStreamGate.didEmit
        let elapsed = actualPhase == .startup
            ? watchdogStartupElapsed
            : max(0, ProcessInfo.processInfo.systemUptime - (watchdogStallBaselineHostTime ?? ProcessInfo.processInfo.systemUptime))
        lock.unlock()
        let buffering = isWaitingForData
        return "\(name) sessionID=\(session) episodeID=\(episode) engineID=\(String(describing: ObjectIdentifier(self))) " +
            "watchdogPhase=\(actualPhase.rawValue) userPaused=\(paused) seeking=\(seekingValue) " +
            "requestedRate=\(rate) synchronizerRate=\(syncRate) actualMediaTime=\(String(format: "%.3f", mediaTime)) " +
            "lastClockProgress=\(lastProgress) elapsedTime=\(String(format: "%.2f", elapsed)) " +
            "bufferingState=\(buffering) EOF=\(eof)"
    }

    private func evaluateWatchdog() {
        let now = ProcessInfo.processInfo.systemUptime
        let mediaSeconds = mediaClock.currentTime.seconds
        let firstFrameCommitted = hasCommittedFirstFrame
        let audioReady = audioPipeline?.isPrimed ?? true
        let buffering = isWaitingForData
        var event: String?
        var failure: Error?
        var failureGeneration: Int?
        var phaseForEvent: PlaybackWatchdogPhase?

        lock.lock()
        guard started, !stopped else {
            lock.unlock()
            return
        }
        let previousPhase = watchdogPhase
        let bufferingTimeout = configuredBufferingTimeout
        let previousTick = watchdogLastTickHostTime ?? now
        let delta = max(0, min(1, now - previousTick))
        watchdogLastTickHostTime = now
        let eof = endOfStreamGate.didEmit
        if !buffering || userPaused || seeking || eof {
            watchdogBufferingStartTime = nil
        }

        // Startup succeeds only after the UI reports the composite presentation
        // commit and AAC has primed. A later Range wait is a separate buffer state.
        if !watchdogStartupValidated && firstFrameCommitted && audioReady {
            watchdogStartupValidated = true
            event = "WATCHDOG_STARTUP_PASSED"
            watchdogStallBaselineHostTime = now
            watchdogStallBaselineMediaTime = mediaSeconds
            watchdogResumeGraceUntil = now + 2.0
        }

        if userPaused {
            watchdogBufferingStartTime = nil
            watchdogPhase = .suspendedUserPause
            watchdogStallBaselineHostTime = nil
            watchdogStallBaselineMediaTime = nil
            if previousPhase != .suspendedUserPause { event = "WATCHDOG_SUSPENDED_USER_PAUSE" }
        } else if seeking {
            watchdogBufferingStartTime = nil
            watchdogPhase = .suspendedSeek
            watchdogStallBaselineHostTime = nil
            watchdogStallBaselineMediaTime = nil
            if previousPhase != .suspendedSeek { event = "WATCHDOG_SUSPENDED_SEEK" }
        } else if eof {
            watchdogBufferingStartTime = nil
            watchdogPhase = .endOfFile
            watchdogStallBaselineHostTime = nil
            watchdogStallBaselineMediaTime = nil
        } else if requestedRate <= 0 {
            watchdogBufferingStartTime = nil
            watchdogStallBaselineHostTime = nil
            watchdogStallBaselineMediaTime = nil
        } else if buffering {
            watchdogPhase = .suspendedBuffering
            watchdogStallBaselineHostTime = nil
            watchdogStallBaselineMediaTime = nil
            if watchdogBufferingStartTime == nil { watchdogBufferingStartTime = now }
            let bufferingElapsed = max(0, now - (watchdogBufferingStartTime ?? now))
            if PlaybackBufferingWatchdogPolicy.shouldFailBuffering(
                elapsed: bufferingElapsed,
                timeout: bufferingTimeout,
                userPaused: userPaused,
                seeking: seeking,
                requestedRate: requestedRate,
                playbackExpected: true,
                endOfFile: eof
            ) {
                failure = CustomMP4EngineError.playbackClockStalled(
                    "Buffering watchdog timed out after \(String(format: "%.1f", bufferingElapsed))s (limit=\(bufferingTimeout)s)"
                )
                failureGeneration = controlGeneration
                event = "WATCHDOG_BUFFERING_TIMEOUT"
            } else if previousPhase != .suspendedBuffering && event == nil {
                event = "WATCHDOG_SUSPENDED_BUFFERING"
            }
        } else if !watchdogStartupValidated {
            watchdogPhase = .startup
            if previousPhase == .startup {
                watchdogStartupElapsed += delta
            } else if previousPhase == .suspendedUserPause ||
                      previousPhase == .suspendedSeek ||
                      previousPhase == .suspendedBuffering {
                watchdogResumeGraceUntil = now + 2.0
                if event == nil { event = "WATCHDOG_RESUMED" }
            }
            watchdogStallBaselineHostTime = nil
            watchdogStallBaselineMediaTime = nil
            if PlaybackStartupWatchdogPolicy.shouldFailStartup(
                elapsed: watchdogStartupElapsed,
                timeout: 15.0,
                userPaused: userPaused,
                seeking: seeking,
                requestedRate: requestedRate,
                playbackExpected: true,
                firstFrameCommitted: firstFrameCommitted,
                audioPrimed: audioReady
            ) && now >= watchdogResumeGraceUntil {
                let detail = "firstFrameCommitted=\(firstFrameCommitted), audioPrimed=\(audioReady), requestedRate=\(requestedRate), elapsed=\(watchdogStartupElapsed)"
                failure = CustomMP4EngineError.startupWatchdogTimedOut(detail)
                failureGeneration = controlGeneration
                event = "WATCHDOG_STARTUP_FAILED"
            }
        } else {
            if previousPhase == .suspendedUserPause ||
               previousPhase == .suspendedSeek ||
               previousPhase == .suspendedBuffering {
                watchdogResumeGraceUntil = now + 2.0
                watchdogStallBaselineHostTime = now
                watchdogStallBaselineMediaTime = mediaSeconds
                if event == nil { event = "WATCHDOG_RESUMED" }
            }
            watchdogPhase = .playback
            if now < watchdogResumeGraceUntil {
                watchdogStallBaselineHostTime = now
                watchdogStallBaselineMediaTime = mediaSeconds
            } else if let baseline = watchdogStallBaselineMediaTime,
                      let baselineHost = watchdogStallBaselineHostTime {
                if mediaSeconds.isFinite && mediaSeconds - baseline >= 0.05 {
                    watchdogLastClockProgress = "host=\(String(format: "%.3f", now)),media=\(String(format: "%.3f", mediaSeconds))"
                    watchdogStallBaselineHostTime = now
                    watchdogStallBaselineMediaTime = mediaSeconds
                } else if PlaybackStallWatchdogPolicy.shouldFailStalledPlayback(
                    elapsed: now - baselineHost,
                    timeout: 3.0,
                    userPaused: userPaused,
                    seeking: seeking,
                    requestedRate: requestedRate,
                    playbackExpected: true,
                    buffering: buffering,
                    endOfFile: eof,
                    mediaProgressed: false
                ) {
                    failure = CustomMP4EngineError.playbackClockStalled(
                        "mediaTime=\(String(format: "%.3f", mediaSeconds)), requestedRate=\(requestedRate), synchronizerRate=\(playbackClock.rate)"
                    )
                    failureGeneration = controlGeneration
                    event = "WATCHDOG_STALL_DETECTED"
                }
            } else {
                watchdogStallBaselineHostTime = now
                watchdogStallBaselineMediaTime = mediaSeconds
            }
        }
        phaseForEvent = watchdogPhase
        lock.unlock()

        if let event {
            onDiagnostic?(watchdogEvent(event, phase: phaseForEvent))
        }
        if let failure, let failureGeneration {
            onDiagnostic?(watchdogEvent("CUSTOM_ENGINE_FALLBACK", phase: phaseForEvent))
            handleFailure(failure, expectedControlGeneration: failureGeneration)
        }
    }

    public func stop() {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        controlGeneration += 1
        audioRecoveryGeneration += 1
        latestSeekGeneration += 1
        let abandonedSeek = pendingSeekRequest
        pendingSeekRequest = nil
        let timer = cancelWatchdogLocked()
        let audio = audioPipeline
        let video = videoPipeline
        onFailure = nil
        onPlaybackEnded = nil
        lock.unlock()
        abandonedSeek?.continuation.resume(returning: .failed)

        timer?.setEventHandler {}
        timer?.cancel()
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
            controlGeneration += 1
            audioRecoveryGeneration += 1
        }
        latestSeekGeneration += 1
        let abandonedSeek = pendingSeekRequest
        pendingSeekRequest = nil
        let timer = cancelWatchdogLocked()
        let audio = audioPipeline
        let video = videoPipeline
        onFailure = nil
        onPlaybackEnded = nil
        lock.unlock()
        abandonedSeek?.continuation.resume(returning: .failed)

        timer?.setEventHandler {}
        timer?.cancel()
        playbackClock.onAutomaticAudioFlush = nil
        audio?.onFailure = nil
        video.onFailure = nil
        playbackClock.pause()
        await audio?.stopAndFlush(from: mediaClock.currentTime)
        await video.stopAndWait()
    }

    private func handleFailure(_ error: Error, expectedControlGeneration: Int? = nil) {
        lock.lock()
        guard !stopped,
              expectedControlGeneration == nil || expectedControlGeneration == controlGeneration else {
            lock.unlock()
            return
        }
        stopped = true
        controlGeneration += 1
        audioRecoveryGeneration += 1
        latestSeekGeneration += 1
        let abandonedSeek = pendingSeekRequest
        pendingSeekRequest = nil
        let timer = cancelWatchdogLocked()
        let audio = audioPipeline
        let handler = onFailure
        lock.unlock()
        abandonedSeek?.continuation.resume(returning: .failed)

        timer?.setEventHandler {}
        timer?.cancel()
        playbackClock.pause()
        audio?.stop(flushFrom: mediaClock.currentTime)
        videoPipeline.stop()
        handler?(error)
    }
}
