import AVFoundation
import CoreMedia
import Foundation
import VideoToolbox
#if canImport(UIKit)
import UIKit
#endif

public enum VideoToolboxMP4PipelineError: Error, Equatable, LocalizedError {
    case missingVideoTrack
    case emptyVideoTrack
    case alreadyStarted
    case stopped
    case invalidQueueCapacity(Int)
    case reorderDepthExceedsQueue(required: Int, capacity: Int)
    case noPresentationSamples
    case invalidStartSampleIndex
    case seekStartIsNotSyncSample
    case rendererSynchronizerMismatch
    case rendererRequiresFlush
    case rendererFailed(String)
    case unsupportedTrackRotation(Int)
    case unmatchedDecoderOutput

    public var errorDescription: String? {
        switch self {
        case .missingVideoTrack:
            return "The progressive MP4 has no supported video track."
        case .emptyVideoTrack:
            return "The progressive MP4 video track contains no samples."
        case .alreadyStarted:
            return "The VideoToolbox MP4 pipeline can only be started once."
        case .stopped:
            return "The VideoToolbox MP4 pipeline has been stopped."
        case let .invalidQueueCapacity(value):
            return "The decoded-frame capacity \(value) is outside the supported range 2...64."
        case let .reorderDepthExceedsQueue(required, capacity):
            return "The decoded-frame queue requires at least \(required) slots for this track's reorder depth; configured capacity is \(capacity)."
        case .noPresentationSamples:
            return "The progressive MP4 video track has no sample inside its presentation edit."
        case .invalidStartSampleIndex:
            return "The requested decode start sample index is outside the video track."
        case .seekStartIsNotSyncSample:
            return "The requested decode start sample is not a sync sample."
        case .rendererSynchronizerMismatch:
            return "A reused video renderer belongs to a different synchronizer."
        case .rendererRequiresFlush:
            return "The SampleBuffer display renderer requires a flush before it can decode again."
        case let .rendererFailed(reason):
            return "The SampleBuffer display renderer failed: \(reason)"
        case let .unsupportedTrackRotation(degrees):
            return "The custom SampleBuffer renderer does not support a \(degrees)-degree MP4 track rotation."
        case .unmatchedDecoderOutput:
            return "VideoToolbox returned a PTS that does not match an outstanding MP4 sample."
        }
    }
}

public struct PlaybackVideoOutputTick: Equatable {
    public let enqueuedFrame: Bool
    public let waitingForRenderer: Bool
    public let droppedDecodedFrameCount: Int
    public let bufferedFrameCount: Int
}

/// Serializes decoded frames by PTS, applies the 60 Hz display policy, and
/// retries renderer backpressure without discarding the selected frame.
public final class PlaybackVideoOutputPump {
    public typealias EnqueueHandler = (DecodedVideoFrame) throws -> Bool

    private let lock = NSLock()
    private var reorderBuffer: PlaybackPTSReorderBuffer<DecodedVideoFrame>
    private var pendingEnqueue: DecodedVideoFrame?
    private var mostRecentlyEnqueuedFrame: DecodedVideoFrame?
    private let scheduler: PlaybackDisplayScheduler
    private let enqueueHandler: EnqueueHandler
    private let onFrameSlotReleased: () -> Void
    private var droppedFrameCount = 0
    private var peakBufferedFrameCountStorage = 0

    public init(
        capacity: Int = 12,
        refreshRate: Int32 = 60,
        enqueue: @escaping EnqueueHandler,
        onFrameSlotReleased: @escaping () -> Void = {}
    ) {
        reorderBuffer = PlaybackPTSReorderBuffer(capacity: capacity)
        scheduler = PlaybackDisplayScheduler(refreshRate: refreshRate)
        enqueueHandler = enqueue
        self.onFrameSlotReleased = onFrameSlotReleased
    }

    public var bufferedFrameCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return reorderBuffer.count + (pendingEnqueue == nil ? 0 : 1)
    }

    public var droppedDecodedFrameCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return droppedFrameCount
    }

    /// Highest observed number of decoded frame references waiting in the
    /// presentation reorder queue or renderer-backpressure slot.
    public var peakBufferedFrameCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return peakBufferedFrameCountStorage
    }

    private func updatePeakBufferedFrameCountLocked() {
        peakBufferedFrameCountStorage = max(
            peakBufferedFrameCountStorage,
            reorderBuffer.count + (pendingEnqueue == nil ? 0 : 1)
        )
    }

    /// One bounded CVImageBuffer reference for an episode-transition preview.
    public var lastEnqueuedFrame: DecodedVideoFrame? {
        lock.lock()
        defer { lock.unlock() }
        return mostRecentlyEnqueuedFrame
    }

    /// Accepts one asynchronous VideoToolbox output. Capacity exhaustion is
    /// explicit; callers must apply decode backpressure or fail over.
    public func receive(_ frame: DecodedVideoFrame) throws {
        lock.lock()
        defer { lock.unlock() }
        try reorderBuffer.insert(frame, presentationTime: frame.presentationTime)
        updatePeakBufferedFrameCountLocked()
    }

    /// Must be called from the display refresh callback. safeBefore is an
    /// exclusive watermark: a frame is releasable only when every compressed
    /// sample with a smaller or equal PTS has completed decoding.
    @discardableResult
    public func displayTick(
        mediaTime: CMTime,
        safeBefore: CMTime,
        playbackRate: Double = 1.0,
        refreshRate: Int32? = nil,
        allowFirstFrameOutsideVSync: Bool = false
    ) throws -> PlaybackVideoOutputTick {
        lock.lock()
        defer { lock.unlock() }

        if let pendingEnqueue {
            let accepted = try enqueueHandler(pendingEnqueue)
            if accepted {
                self.pendingEnqueue = nil
                mostRecentlyEnqueuedFrame = pendingEnqueue
                onFrameSlotReleased()
                return PlaybackVideoOutputTick(
                    enqueuedFrame: true,
                    waitingForRenderer: false,
                    droppedDecodedFrameCount: 0,
                    bufferedFrameCount: reorderBuffer.count
                )
            }
            return PlaybackVideoOutputTick(
                enqueuedFrame: false,
                waitingForRenderer: true,
                droppedDecodedFrameCount: 0,
                bufferedFrameCount: reorderBuffer.count + 1
            )
        }

        let ready = reorderBuffer.removeReady(before: safeBefore)
        guard !ready.isEmpty else {
            return PlaybackVideoOutputTick(
                enqueuedFrame: false,
                waitingForRenderer: false,
                droppedDecodedFrameCount: 0,
                bufferedFrameCount: reorderBuffer.count
            )
        }

        let scheduledSelection = scheduler.select(
            from: ready,
            mediaClock: mediaTime,
            playbackRate: playbackRate,
            refreshRate: refreshRate
        )
        let selection: PlaybackDisplaySelection<DecodedVideoFrame>
        if scheduledSelection.selected == nil,
           allowFirstFrameOutsideVSync,
           let firstReadyFrame = ready.first {
            // A startup frame outside the normal display window must be allowed
            // to start the shared clock, or resumeAt timestamps can deadlock it.
            selection = PlaybackDisplaySelection(
                selected: firstReadyFrame,
                skippedDecodedFrameCount: 0,
                deferredFrames: Array(ready.dropFirst())
            )
        } else {
            selection = scheduledSelection
        }
        for deferred in selection.deferredFrames {
            try reorderBuffer.insert(
                deferred.payload,
                presentationTime: deferred.presentationTime
            )
        }

        let dropped = selection.skippedDecodedFrameCount
        if dropped > 0 {
            droppedFrameCount += dropped
            for _ in 0..<dropped {
                onFrameSlotReleased()
            }
        }

        guard let selected = selection.selected else {
            return PlaybackVideoOutputTick(
                enqueuedFrame: false,
                waitingForRenderer: false,
                droppedDecodedFrameCount: dropped,
                bufferedFrameCount: reorderBuffer.count
            )
        }

        pendingEnqueue = selected.payload
        let accepted = try enqueueHandler(selected.payload)
        if accepted {
            pendingEnqueue = nil
            mostRecentlyEnqueuedFrame = selected.payload
            onFrameSlotReleased()
        }

        return PlaybackVideoOutputTick(
            enqueuedFrame: accepted,
            waitingForRenderer: !accepted,
            droppedDecodedFrameCount: dropped,
            bufferedFrameCount: reorderBuffer.count + (pendingEnqueue == nil ? 0 : 1)
        )
    }

    /// Releases every decoded-frame permit during teardown or timeline reset.
    /// The caller must invalidate the associated decoder before reusing a pump.
    public func flush() {
        lock.lock()
        let discarded = reorderBuffer.count + (pendingEnqueue == nil ? 0 : 1)
        reorderBuffer.removeAll()
        pendingEnqueue = nil
        mostRecentlyEnqueuedFrame = nil
        lock.unlock()

        for _ in 0..<discarded {
            onFrameSlotReleased()
        }
    }
}

actor PlaybackFramePermitGate {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var stopped = false

    init(limit: Int) {
        available = max(1, limit)
    }

    func acquire() async -> Bool {
        guard !stopped else { return false }
        if available > 0 {
            available -= 1
            return true
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
        return !stopped
    }

    func release() {
        guard !stopped else { return }
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        } else {
            available += 1
        }
    }

    var waitingCount: Int { waiters.count }
    var availableCount: Int { available }

    func cancel() {
        stopped = true
        let waiting = waiters
        waiters.removeAll()
        for continuation in waiting {
            continuation.resume()
        }
    }
}

enum VideoToolboxDroppedFrameAccounting {
    @discardableResult
    static func removePendingSample(
        _ pendingSamples: inout [MP4IndexedSample],
        presentationTime: CMTime
    ) -> MP4IndexedSample? {
        guard presentationTime.isNumeric,
              let index = pendingSamples.firstIndex(where: {
                  CMTimeCompare($0.presentationTime, presentationTime) == 0
              }) else { return nil }
        return pendingSamples.remove(at: index)
    }

    static func releasePermits(
        framePermitGate: PlaybackFramePermitGate,
        outputFrameSlotGate: PlaybackFramePermitGate
    ) async {
        await framePermitGate.release()
        await outputFrameSlotGate.release()
    }
}

enum VideoToolboxPipelineTeardown {
    static func makeTask(
        decodeTask: Task<Void, Never>?,
        cancelGates: @escaping () async -> Void,
        flush: @escaping () -> Void,
        invalidateDecoder: @escaping () async -> Void
    ) -> Task<Void, Never> {
        Task {
            await cancelGates()
            await decodeTask?.value
            flush()
            await invalidateDecoder()
        }
    }

    static func wait(for task: Task<Void, Never>?) async {
        await task?.value
    }
}

private final class VideoToolboxMP4OutputRelay {
    private let lock = NSLock()
    private var handler: ((Result<DecodedVideoFrame, VideoToolboxDecoderError>) -> Void)?

    func setHandler(_ handler: @escaping (Result<DecodedVideoFrame, VideoToolboxDecoderError>) -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    func deliver(_ result: Result<DecodedVideoFrame, VideoToolboxDecoderError>) {
        lock.lock()
        let currentHandler = handler
        lock.unlock()
        currentHandler?(result)
    }
}

/// Progressive MP4 video path from exact RAM sample reads through VideoToolbox
/// and the shared-clock SampleBuffer display renderer.
///
/// Every input sample is submitted in MP4 decode order (DTS order). The
/// pipeline calculates an exact conservative output watermark from the
/// minimum PTS among all not-yet-submitted and in-flight samples. This avoids
/// guessing codec reorder depth and prevents an early callback from releasing
/// a frame while a lower-PTS B-frame is still pending.
///
/// displayTick() is driven by the host's display refresh callback. Concurrent
/// VT submissions are limited separately from the bounded decoded-image PTS
/// queue, avoiding a B-frame reorder deadlock while retaining a hard memory
/// ceiling. This is a video-only pipeline; audio, seeking and PlayerManager
/// engine selection remain separate integration work.
public final class VideoToolboxMP4PlaybackPipeline {
    public let demuxer: MP4SampleTableDemuxer
    public let videoTrack: MP4SampleTableTrack
    public let playbackClock: SampleBufferPlaybackClock
    public let videoRenderer: SampleBufferVideoRenderer
    public let outputPump: PlaybackVideoOutputPump
    public let maximumQueuedFrames: Int

    private let sampleFactory: MP4VideoSampleBufferFactory
    private let decoder: VideoToolboxDecoder
    private let outputRelay: VideoToolboxMP4OutputRelay
    private let framePermitGate: PlaybackFramePermitGate
    private let outputFrameSlotGate: PlaybackFramePermitGate
    private let decodeWindowPlan: PlaybackDecodeOrderWindowPlan
    private let nominalFrameInterval: CMTime
    private let decodeReorderDepth: Int
    private let decoderInFlightLimit: Int
    private let maximumDecodeAheadWallClockSeconds = 0.34
    private var maximumDecodeAhead: CMTime
    private let firstPresentationTime: CMTime
    private let initialSampleIndex: Int
    private let discardDecodedFramesBefore: CMTime?
    private let lastPresentationFrameTime: CMTime
    private let lock = NSLock()
    private let decoderLifecycleQueue = DispatchQueue(
        label: "com.beixiaoguo.playback.videotoolbox-lifecycle",
        qos: .userInitiated
    )

    private var pendingSamples: [MP4IndexedSample] = []
    private var nextSampleOrdinal = 0
    private var submittedSampleCount = 0
    private var decodedFrameCount = 0
    private var droppedVideoToolboxFrameCount = 0
    private var didSubmitAllSamples = false
    private var hasFinishedSubmitting = false
    private var started = false
    private var waitingForSourceData = false
    private var clockStartState = PlaybackClockStartState()
    private var requestedRate: Float = 1.0
    private var stopped = false
    private var terminalError: Error?
    private var decodeTask: Task<Void, Never>?
    private var teardownTask: Task<Void, Never>?

    /// Called once for a terminal parser, range, sample, or VideoToolbox error.
    /// The app should switch to AVPlayer while preserving its current episode.
    public var onFailure: ((Error) -> Void)?
    public var onDiagnostic: ((String) -> Void)?

    public static func open(
        source: any MP4ByteSource,
        maximumQueuedFrames: Int = 12,
        audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain
    ) async throws -> VideoToolboxMP4PlaybackPipeline {
        let demuxer = try await MP4SampleTableDemuxer.open(source: source)
        guard let videoTrack = demuxer.videoTrack else {
            throw VideoToolboxMP4PipelineError.missingVideoTrack
        }
        return try VideoToolboxMP4PlaybackPipeline(
            demuxer: demuxer,
            videoTrack: videoTrack,
            maximumQueuedFrames: maximumQueuedFrames,
            audioPitchAlgorithm: audioPitchAlgorithm
        )
    }

    public init(
        demuxer: MP4SampleTableDemuxer,
        videoTrack: MP4SampleTableTrack,
        maximumQueuedFrames: Int = 12,
        audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain,
        playbackClock: SampleBufferPlaybackClock? = nil,
        videoRenderer existingVideoRenderer: SampleBufferVideoRenderer? = nil,
        startSampleIndex: Int = 0,
        /// Legacy target hint retained for caller validation. The actual shared-clock
        /// origin is the first frame that survives discardDecodedFramesBefore, so
        /// seeking cannot start the clock before a displayable frame is enqueued.
        initialMediaTime: CMTime? = nil,
        discardDecodedFramesBefore: CMTime? = nil
    ) throws {
        guard (2...64).contains(maximumQueuedFrames) else {
            throw VideoToolboxMP4PipelineError.invalidQueueCapacity(maximumQueuedFrames)
        }
        guard !videoTrack.samples.isEmpty else {
            throw VideoToolboxMP4PipelineError.emptyVideoTrack
        }
        guard videoTrack.rotationDegrees == 0 else {
            throw VideoToolboxMP4PipelineError.unsupportedTrackRotation(videoTrack.rotationDegrees)
        }
        guard startSampleIndex >= 0, startSampleIndex < videoTrack.samples.count else {
            throw VideoToolboxMP4PipelineError.invalidStartSampleIndex
        }
        guard videoTrack.samples[startSampleIndex].isSyncSample else {
            throw VideoToolboxMP4PipelineError.seekStartIsNotSyncSample
        }
        guard discardDecodedFramesBefore?.isNumeric ?? true,
              initialMediaTime?.isNumeric ?? true else {
            throw VideoToolboxMP4PipelineError.noPresentationSamples
        }
        let decodeSamples = Array(videoTrack.samples.dropFirst(startSampleIndex))
        let presentationSamples = decodeSamples.filter { sample in
            guard sample.isInPresentationRange else { return false }
            guard let discardDecodedFramesBefore else { return true }
            return CMTimeCompare(sample.presentationTime, discardDecodedFramesBefore) >= 0
        }
        guard let firstDisplaySample = presentationSamples.min(by: {
            CMTimeCompare($0.presentationTime, $1.presentationTime) < 0
        }), let finalDisplaySample = presentationSamples.max(by: {
            CMTimeCompare($0.presentationTime, $1.presentationTime) < 0
        }) else {
            throw VideoToolboxMP4PipelineError.noPresentationSamples
        }

        let decodePlan = try PlaybackDecodeOrderWindowPlan(
            presentationTimes: decodeSamples.map(\.presentationTime)
        )
        let decoderInFlightLimit = min(4, maximumQueuedFrames)
        let factory = try MP4VideoSampleBufferFactory(sampleDescription: videoTrack.sampleDescription)
        let dimensions = CMVideoFormatDescriptionGetDimensions(factory.formatDescription)
        let pixelCount = Int64(max(1, dimensions.width)) * Int64(max(1, dimensions.height))
        let bytesPerFrame = max(1, pixelCount * 3 / 2)
        let nominalFrameInterval = PlaybackDecodeAheadPolicy.medianPositiveFrameInterval(
            decodeSamples.map(\.duration)
        ) ?? CMTime(value: 1, timescale: 30)
        let minimumQueueCapacity = decodePlan.maximumRequiredReorderFrames + decoderInFlightLimit + 2
        guard let effectiveQueueCapacity = PlaybackDecodeAheadPolicy.recommendedQueueCapacity(
            requestedMinimum: maximumQueuedFrames,
            reorderDepth: decodePlan.maximumRequiredReorderFrames,
            decoderInFlightLimit: decoderInFlightLimit,
            safetyMargin: 2,
            nominalFrameInterval: nominalFrameInterval,
            targetWallClockSeconds: 0.34,
            maximumPlaybackRate: 5.0,
            bytesPerFrame: bytesPerFrame,
            memoryBudgetBytes: 256 * 1024 * 1024,
            hardLimit: 64
        ), effectiveQueueCapacity >= minimumQueueCapacity else {
            throw VideoToolboxMP4PipelineError.reorderDepthExceedsQueue(
                required: minimumQueueCapacity,
                capacity: maximumQueuedFrames
            )
        }

        self.demuxer = demuxer
        self.videoTrack = videoTrack
        initialSampleIndex = startSampleIndex
        self.discardDecodedFramesBefore = discardDecodedFramesBefore
        lastPresentationFrameTime = finalDisplaySample.presentationTime
        decodeWindowPlan = decodePlan
        self.maximumQueuedFrames = effectiveQueueCapacity
        self.nominalFrameInterval = nominalFrameInterval
        self.decodeReorderDepth = decodePlan.maximumRequiredReorderFrames
        self.decoderInFlightLimit = decoderInFlightLimit
        maximumDecodeAhead = PlaybackDecodeAheadPolicy.boundedMediaLead(
            wallClockSeconds: 0.34,
            playbackRate: 1.0,
            nominalFrameInterval: nominalFrameInterval,
            effectiveQueueCapacity: effectiveQueueCapacity,
            reorderDepth: decodePlan.maximumRequiredReorderFrames,
            decoderInFlightLimit: decoderInFlightLimit,
            safetyMargin: 2
        ) ?? CMTime(value: 34, timescale: 100)
        // Always pin the synchronizer to the first in-range frame PTS. Seek callers
        // pass targetPresentationTime, which is this sample's exact timestamp.
        firstPresentationTime = firstDisplaySample.presentationTime
        sampleFactory = factory
        self.playbackClock = playbackClock ?? SampleBufferPlaybackClock(
            audioPitchAlgorithm: audioPitchAlgorithm
        )
        let synchronizer = self.playbackClock.synchronizer
        let renderer = existingVideoRenderer ?? SampleBufferVideoRenderer(synchronizer: synchronizer)
        guard renderer.synchronizer === synchronizer else {
            throw VideoToolboxMP4PipelineError.rendererSynchronizerMismatch
        }
        videoRenderer = renderer

        // Bound VT work in flight independently from the bounded decoded-frame
        // queue. A combined permit can deadlock when later PTS outputs wait for
        // an earlier B-frame that has not yet been submitted.
        // Keep decoder in-flight work separate from decoded-frame lifetime.
        // A slot is reserved before submitting each sample and held until its
        // output is enqueued/dropped, so a full PTS queue backpressures decoding
        // instead of turning normal high-rate pressure into a terminal overflow.
        let gate = PlaybackFramePermitGate(limit: decoderInFlightLimit)
        framePermitGate = gate
        let outputGate = PlaybackFramePermitGate(limit: effectiveQueueCapacity)
        outputFrameSlotGate = outputGate
        let displayRefreshRate: Int32
#if canImport(UIKit)
        displayRefreshRate = Int32(UIScreen.main.maximumFramesPerSecond)
#else
        displayRefreshRate = 60
#endif
        outputPump = PlaybackVideoOutputPump(
            capacity: effectiveQueueCapacity,
            refreshRate: displayRefreshRate,
            enqueue: { [weak renderer] frame in
                guard let renderer else { return false }
                return try renderer.enqueueDecodedFrame(frame)
            },
            onFrameSlotReleased: {
                Task { await outputGate.release() }
            }
        )

        let relay = VideoToolboxMP4OutputRelay()
        outputRelay = relay
        decoder = try VideoToolboxDecoder(
            formatDescription: factory.formatDescription
        ) { [weak relay] result in
            relay?.deliver(result)
        }
        relay.setHandler { [weak self] result in
            self?.receiveDecoderOutput(result)
        }
        decoder.onDiagnostic = { [weak self] message in
            self?.onDiagnostic?(message)
        }
        decoder.onFrameDropped = { [weak self] presentationTime, flags, generation in
            self?.receiveDroppedDecoderFrame(
                presentationTime: presentationTime,
                flags: flags,
                generation: generation
            )
        }
    }

    public var submittedSamples: Int {
        lock.lock()
        defer { lock.unlock() }
        return submittedSampleCount
    }

    public var decodedFrames: Int {
        lock.lock()
        defer { lock.unlock() }
        return decodedFrameCount
    }

    public var pendingCompressedSamples: Int {
        lock.lock()
        defer { lock.unlock() }
        return pendingSamples.count
    }

    /// True when the first decoded video frame has been accepted by the display renderer.
    public var hasEnqueuedFirstFrame: Bool {
        lock.lock()
        defer { lock.unlock() }
        return clockStartState.hasEnqueuedFirstFrame
    }

    /// True only after the shared synchronizer has been started for this timeline.
    public var isClockStarted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return clockStartState.isClockStarted
    }

    /// True only while this pipeline is awaiting a compressed sample read.
    public var isWaitingForSourceData: Bool {
        lock.lock()
        defer { lock.unlock() }
        return waitingForSourceData
    }

    private func setWaitingForSourceData(_ value: Bool) {
        lock.lock()
        waitingForSourceData = value
        lock.unlock()
    }

    /// All in-range compressed video samples have been accepted by VT.
    /// This does not imply asynchronous VideoToolbox output has drained.
    public var hasSubmittedAllSamples: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didSubmitAllSamples
    }

    /// True only after FinishDelayedFrames/WaitForAsynchronousFrames returned
    /// and every submitted sample has produced its callback.
    public var hasDrainedDecoder: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasFinishedSubmitting && pendingSamples.isEmpty
    }

    public var isPresentationQueueDrained: Bool {
        outputPump.bufferedFrameCount == 0
    }

    /// This is an enqueue fact, not a claim about physical display presentation.
    public var hasEnqueuedFinalPresentationFrame: Bool {
        guard let frame = outputPump.lastEnqueuedFrame else { return false }
        return CMTimeCompare(frame.presentationTime, lastPresentationFrameTime) >= 0
    }

    public var isFinishedSubmitting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasFinishedSubmitting
    }

    public var failureDescription: String? {
        lock.lock()
        defer { lock.unlock() }
        return terminalError?.localizedDescription
    }

    /// Runtime state is reported by the decoder session, not inferred from codec capability.
    public var hardwareDiagnosticDescription: String { decoder.hardwareDiagnosticDescription }
    public var hardwareCodecSupported: Bool { decoder.hardwareCodecSupported }
    public var hardwareAccelerationEnabled: Bool? { decoder.isHardwareAccelerated }
    public var bufferedDecodedFrames: Int { outputPump.bufferedFrameCount }
    public var droppedDecodedFrames: Int { outputPump.droppedDecodedFrameCount }
    public var peakBufferedFrames: Int { outputPump.peakBufferedFrameCount }
    /// Latest frame accepted by the renderer, not a physical-present counter.
    public var latestEnqueuedFrame: DecodedVideoFrame? { outputPump.lastEnqueuedFrame }

    /// Presentation dimensions include pixel aspect ratio and clean aperture,
    /// matching the resizeAspect rectangle used by the SampleBuffer renderer.
    public var videoPresentationSize: CGSize {
        CMVideoFormatDescriptionGetPresentationDimensions(
            sampleFactory.formatDescription,
            usePixelAspectRatio: true,
            useCleanAperture: true
        )
    }

    /// Starts DTS-ordered sample submission. The shared clock starts at the
    /// requested rate; callers should invoke displayTick on every display tick.
    public func start(rate: Float = 1.0, initiallyPaused: Bool = false) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }

        lock.lock()
        guard !started else {
            lock.unlock()
            throw VideoToolboxMP4PipelineError.alreadyStarted
        }
        guard !stopped else {
            lock.unlock()
            throw VideoToolboxMP4PipelineError.stopped
        }
        started = true
        requestedRate = rate
        maximumDecodeAhead = PlaybackDecodeAheadPolicy.boundedMediaLead(
            wallClockSeconds: maximumDecodeAheadWallClockSeconds,
            playbackRate: rate,
            nominalFrameInterval: nominalFrameInterval,
            effectiveQueueCapacity: maximumQueuedFrames,
            reorderDepth: decodeReorderDepth,
            decoderInFlightLimit: decoderInFlightLimit,
            safetyMargin: 2
        ) ?? maximumDecodeAhead
        clockStartState = PlaybackClockStartState(initiallyPaused: initiallyPaused)
        playbackClock.pause(at: firstPresentationTime)
        lock.unlock()

        let task = Task { [weak self] in
            guard let self else { return }
            await self.submitSamplesInDecodeOrder()
        }
        lock.lock()
        if stopped {
            lock.unlock()
            task.cancel()
            throw VideoToolboxMP4PipelineError.stopped
        }
        decodeTask = task
        lock.unlock()
    }

    public func setRate(_ rate: Float) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { throw VideoToolboxMP4PipelineError.stopped }
        requestedRate = rate
        maximumDecodeAhead = PlaybackDecodeAheadPolicy.boundedMediaLead(
            wallClockSeconds: maximumDecodeAheadWallClockSeconds,
            playbackRate: rate,
            nominalFrameInterval: nominalFrameInterval,
            effectiveQueueCapacity: maximumQueuedFrames,
            reorderDepth: decodeReorderDepth,
            decoderInFlightLimit: decoderInFlightLimit,
            safetyMargin: 2
        ) ?? maximumDecodeAhead
        if clockStartState.isClockStarted && !clockStartState.isUserPaused {
            try playbackClock.setRate(rate)
        }
    }

    public func pause() {
        lock.lock()
        clockStartState.pause()
        playbackClock.pause()
        lock.unlock()
    }

    public func resume() throws {
        lock.lock()
        defer { lock.unlock() }
        guard started, !stopped else { throw VideoToolboxMP4PipelineError.stopped }
        switch clockStartState.resume() {
        case .none:
            break // The first decoded/enqueued frame will start the shared clock.
        case .start, .resume:
            try playbackClock.setRate(requestedRate)
            clockStartState.markClockStarted()
        }
    }

    /// Called at the display refresh rate. A frame is released only after all
    /// samples with PTS <= that frame have completed VideoToolbox output.
    @discardableResult
    public func displayTick(refreshRate: Int32? = nil) throws -> PlaybackVideoOutputTick {
        if videoRenderer.requiresFlushToResumeDecoding {
            throw VideoToolboxMP4PipelineError.rendererRequiresFlush
        }
        if videoRenderer.isFailed {
            throw VideoToolboxMP4PipelineError.rendererFailed(
                videoRenderer.failureDescription ?? "renderer status is failed"
            )
        }
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else {
            return PlaybackVideoOutputTick(
                enqueuedFrame: false,
                waitingForRenderer: false,
                droppedDecodedFrameCount: 0,
                bufferedFrameCount: outputPump.bufferedFrameCount
            )
        }
        if PlaybackFrameAdvancePolicy.shouldHoldAfterFirstFrame(
            hasEnqueuedFirstFrame: clockStartState.hasEnqueuedFirstFrame,
            isUserPaused: clockStartState.isUserPaused,
            rate: Double(playbackClock.rate)
        ) {
            return PlaybackVideoOutputTick(
                enqueuedFrame: false,
                waitingForRenderer: false,
                droppedDecodedFrameCount: 0,
                bufferedFrameCount: outputPump.bufferedFrameCount
            )
        }
        let watermark = currentSafePTSBoundaryLocked()
        let tick = try outputPump.displayTick(
            mediaTime: playbackClock.mediaClock.currentTime,
            safeBefore: watermark,
            playbackRate: Double(requestedRate),
            refreshRate: refreshRate,
            allowFirstFrameOutsideVSync: !clockStartState.hasEnqueuedFirstFrame
        )
        if tick.enqueuedFrame, !clockStartState.hasEnqueuedFirstFrame,
           let firstEnqueuedPTS = outputPump.lastEnqueuedFrame?.presentationTime {
            // A forced first frame becomes the exact clock origin before playback begins.
            playbackClock.pause(at: firstEnqueuedPTS)
        }
        if tick.enqueuedFrame,
           clockStartState.firstFrameEnqueued() == .start {
            try playbackClock.setRate(requestedRate)
            clockStartState.markClockStarted()
        }
        return tick
    }

    /// Called with the pipeline lock held. Stop and failure share this retained
    /// task, ensuring stopAndWait cannot return before decode and VT teardown end.
    @discardableResult
    private func beginTeardownLocked() -> Task<Void, Never> {
        if let teardownTask { return teardownTask }
        stopped = true
        let task = decodeTask
        decodeTask = nil
        task?.cancel()

        let frameGate = framePermitGate
        let outputGate = outputFrameSlotGate
        let lifecycleQueue = decoderLifecycleQueue
        let decoder = decoder
        let clock = playbackClock
        let renderer = videoRenderer
        let pump = outputPump
        let teardown = VideoToolboxPipelineTeardown.makeTask(
            decodeTask: task,
            cancelGates: {
                await frameGate.cancel()
                await outputGate.cancel()
            },
            flush: {
                clock.pause()
                renderer.flush()
                pump.flush()
            },
            invalidateDecoder: {
                await withCheckedContinuation { continuation in
                    lifecycleQueue.async {
                        decoder.invalidate()
                        continuation.resume()
                    }
                }
            }
        )
        teardownTask = teardown
        return teardown
    }

    public func stop() {
        lock.lock()
        _ = beginTeardownLocked()
        lock.unlock()
    }

    public func stopAndWait() async {
        stop()
        lock.lock()
        let task = teardownTask
        lock.unlock()
        await VideoToolboxPipelineTeardown.wait(for: task)
    }

    private func submitSamplesInDecodeOrder() async {
        for (ordinal, sample) in videoTrack.samples.dropFirst(initialSampleIndex).enumerated() {
            if Task.isCancelled { return }
            guard await waitForDecodeWindow(at: ordinal) else { return }

            // Reserve decoded-image budget before reading/submitting the sample.
            // The slot is returned only when its output leaves the PTS queue, or
            // immediately for preroll/failed output. This bounds queued + in-flight
            // decoded frames and allows the decode task to wait rather than overflow.
            guard await outputFrameSlotGate.acquire() else { return }
            guard await framePermitGate.acquire() else {
                await outputFrameSlotGate.release()
                return
            }
            if Task.isCancelled {
                await framePermitGate.release()
                await outputFrameSlotGate.release()
                return
            }

            do {
                setWaitingForSourceData(true)
                let payload: Data
                do {
                    payload = try await demuxer.readSample(sample)
                    setWaitingForSourceData(false)
                } catch {
                    setWaitingForSourceData(false)
                    throw error
                }
                let compressedSample = try sampleFactory.makeSampleBuffer(
                    payload: payload,
                    indexedSample: sample
                )

                let acceptedForSubmission = registerPendingSample(sample, ordinal: ordinal)
                guard acceptedForSubmission else {
                    await framePermitGate.release()
                    await outputFrameSlotGate.release()
                    return
                }

                do {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        decoderLifecycleQueue.async { [decoder] in
                            do {
                                try decoder.decode(compressedSample)
                                continuation.resume(returning: ())
                            } catch {
                                continuation.resume(throwing: error)
                            }
                        }
                    }
                } catch {
                    removePendingSample(withIndex: sample.index)
                    await framePermitGate.release()
                    await outputFrameSlotGate.release()
                    fail(error)
                    return
                }
            } catch {
                await framePermitGate.release()
                await outputFrameSlotGate.release()
                fail(error)
                return
            }
        }

        guard !Task.isCancelled else { return }
        guard canFinishSubmitting() else { return }
        markAllSamplesSubmitted()
        // Input EOF is not decoder drain: wait for every asynchronous VT callback.
        await withCheckedContinuation { continuation in
            decoderLifecycleQueue.async { [decoder] in
                decoder.finishAndWait()
                continuation.resume()
            }
        }
        markFinishedSubmitting()
    }

    private func waitForDecodeWindow(at ordinal: Int) async -> Bool {
        while !Task.isCancelled {
            let snapshot = decodeWindowSnapshot()
            guard !snapshot.isStopped else { return false }
            let mediaTime = snapshot.mediaTime
            if decodeWindowPlan.canSubmit(
                nextDecodeOrderIndex: ordinal,
                mediaTime: mediaTime,
                maximumAhead: snapshot.maximumAhead
            ) {
                return true
            }

            do {
                try await Task.sleep(nanoseconds: 5_000_000)
            } catch {
                return false
            }
        }
        return false
    }

    private func decodeWindowSnapshot() -> (
        isStopped: Bool,
        mediaTime: CMTime,
        maximumAhead: CMTime
    ) {
        lock.lock()
        defer { lock.unlock() }
        return (stopped, playbackClock.mediaClock.currentTime, maximumDecodeAhead)
    }

    private func registerPendingSample(_ sample: MP4IndexedSample, ordinal: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return false }
        pendingSamples.append(sample)
        nextSampleOrdinal = ordinal + 1
        submittedSampleCount += 1
        return true
    }

    private func removePendingSample(withIndex sampleIndex: Int) {
        lock.lock()
        if let index = pendingSamples.firstIndex(where: { $0.index == sampleIndex }) {
            pendingSamples.remove(at: index)
        }
        lock.unlock()
    }

    private func canFinishSubmitting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !stopped
    }

    private func markAllSamplesSubmitted() {
        lock.lock()
        if !stopped { didSubmitAllSamples = true }
        lock.unlock()
    }

    private func markFinishedSubmitting() {
        lock.lock()
        if !stopped { hasFinishedSubmitting = true }
        lock.unlock()
    }

    private func releaseFramePermits(releaseOutputSlot: Bool) {
        let decoderGate = framePermitGate
        let outputGate = outputFrameSlotGate
        Task {
            await decoderGate.release()
            if releaseOutputSlot {
                await outputGate.release()
            }
        }
    }

    private func receiveDroppedDecoderFrame(
        presentationTime: CMTime,
        flags: VTDecodeInfoFlags,
        generation: UInt64
    ) {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            releaseFramePermits(releaseOutputSlot: true)
            return
        }
        let sample = VideoToolboxDroppedFrameAccounting.removePendingSample(
            &pendingSamples,
            presentationTime: presentationTime
        )
        guard let sample else {
            lock.unlock()
            releaseFramePermits(releaseOutputSlot: true)
            fail(VideoToolboxMP4PipelineError.unmatchedDecoderOutput)
            return
        }
        droppedVideoToolboxFrameCount += 1
        let count = droppedVideoToolboxFrameCount
        lock.unlock()

        onDiagnostic?(
            "VT_FRAME_DROPPED sampleIndex=\(sample.index) pts=\(CMTimeGetSeconds(presentationTime)) " +
            "flags=0x\(String(flags.rawValue, radix: 16)) generation=\(generation) total=\(count); " +
            "pending sample retired and both frame permits released"
        )
        let decoderGate = framePermitGate
        let outputGate = outputFrameSlotGate
        Task {
            await VideoToolboxDroppedFrameAccounting.releasePermits(
                framePermitGate: decoderGate,
                outputFrameSlotGate: outputGate
            )
        }
    }

    private func receiveDecoderOutput(
        _ result: Result<DecodedVideoFrame, VideoToolboxDecoderError>
    ) {
        switch result {
        case .failure(let error):
            releaseFramePermits(releaseOutputSlot: true)
            fail(error)

        case .success(let frame):
            lock.lock()
            guard !stopped else {
                lock.unlock()
                releaseFramePermits(releaseOutputSlot: true)
                return
            }

            guard let pendingIndex = pendingSamples.firstIndex(where: {
                CMTimeCompare($0.presentationTime, frame.presentationTime) == 0
            }) else {
                lock.unlock()
                releaseFramePermits(releaseOutputSlot: true)
                fail(VideoToolboxMP4PipelineError.unmatchedDecoderOutput)
                return
            }

            let completedSample = pendingSamples[pendingIndex]
            let meetsSeekTarget = discardDecodedFramesBefore.map {
                CMTimeCompare(frame.presentationTime, $0) >= 0
            } ?? true
            let shouldQueueFrame = completedSample.isInPresentationRange && meetsSeekTarget
            if shouldQueueFrame {
                do {
                    try outputPump.receive(frame)
                } catch {
                    lock.unlock()
                    releaseFramePermits(releaseOutputSlot: true)
                    fail(error)
                    return
                }
            }
            pendingSamples.remove(at: pendingIndex)
            decodedFrameCount += 1
            lock.unlock()

            // The decoder permit is released when VT completes. The output
            // slot stays reserved until displayTick enqueues/drops this frame.
            // Preroll frames never enter the queue and return both permits now.
            releaseFramePermits(releaseOutputSlot: !shouldQueueFrame)
        }
    }

    /// Exclusive minimum PTS among all samples which have not completed output.
    /// The suffix covers not-yet-submitted samples; pendingSamples covers VT
    /// submissions whose asynchronous callback has not yet arrived.
    private func currentSafePTSBoundaryLocked() -> CMTime {
        var boundary = decodeWindowPlan.minimumRemainingPresentationTime(
            fromDecodeOrderIndex: nextSampleOrdinal
        )
        for sample in pendingSamples where CMTimeCompare(sample.presentationTime, boundary) < 0 {
            boundary = sample.presentationTime
        }
        return boundary
    }

    private func fail(_ error: Error) {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        terminalError = error
        let handler = onFailure
        _ = beginTeardownLocked()
        lock.unlock()
        handler?(error)
    }

}
