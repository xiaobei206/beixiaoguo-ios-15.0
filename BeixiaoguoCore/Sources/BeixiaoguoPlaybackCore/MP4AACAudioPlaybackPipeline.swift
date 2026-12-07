import AVFoundation
import CoreMedia
import Foundation

public enum MP4AACAudioPipelineError: Error, Equatable, LocalizedError {
    case wrongTrackKind
    case emptyTrack
    case alreadyStarted
    case stopped
    case invalidLeadWindow
    case invalidStartSampleIndex

    public var errorDescription: String? {
        switch self {
        case .wrongTrackKind:
            return "The supplied MP4 track is not an AAC audio track."
        case .emptyTrack:
            return "The AAC track has no samples."
        case .alreadyStarted:
            return "The AAC sample pipeline can only be started once."
        case .stopped:
            return "The AAC sample pipeline has been stopped."
        case .invalidLeadWindow:
            return "The AAC decode-ahead window must be a positive numeric CMTime."
        case .invalidStartSampleIndex:
            return "The requested AAC start sample index is outside the track."
        }
    }
}

/// Small deterministic policy helper; AAC samples are queued only within a
/// bounded media-time lead, independent of wall-clock speed.
public enum MP4AACAudioQueuePolicy {
    public static func canPrimeWhilePaused(
        samplePresentationTime: CMTime,
        initialMediaTime: CMTime,
        maximumLead: CMTime,
        alreadyPrimed: Bool
    ) -> Bool {
        guard !alreadyPrimed else { return false }
        return isWithinLead(
            samplePresentationTime: samplePresentationTime,
            mediaTime: initialMediaTime,
            maximumLead: maximumLead
        )
    }

    /// Startup only needs a quarter-second lead, even when runtime queue lead
    /// is expanded by a high selected playback rate.
    public static func initialPrimeLead(
        for maximumLead: CMTime,
        maximumPausedLead: CMTime = CMTime(value: 1, timescale: 4)
    ) -> CMTime? {
        guard maximumLead.isNumeric, CMTimeCompare(maximumLead, .zero) > 0,
              maximumPausedLead.isNumeric, CMTimeCompare(maximumPausedLead, .zero) > 0 else {
            return nil
        }
        return CMTimeCompare(maximumLead, maximumPausedLead) <= 0
            ? maximumLead
            : maximumPausedLead
    }

    /// Mark the timeline ready once the bounded lead is committed, or release
    /// startup early if the renderer applies backpressure after accepting data.
    public static func shouldReleaseStartupOnBackpressure(
        playbackRate: Float,
        submittedSampleCount: Int
    ) -> Bool {
        playbackRate.isFinite && playbackRate == 0 && submittedSampleCount > 0
    }

    public static func shouldMarkPrimed(
        sampleEnd: CMTime,
        initialMediaTime: CMTime,
        primeLead: CMTime,
        submittedSampleCount: Int,
        rendererReadyForMoreAudioData: Bool
    ) -> Bool {
        guard submittedSampleCount > 0 else { return false }
        if !rendererReadyForMoreAudioData { return true }
        guard sampleEnd.isNumeric, initialMediaTime.isNumeric,
              primeLead.isNumeric, CMTimeCompare(primeLead, .zero) > 0 else {
            return false
        }
        return CMTimeCompare(sampleEnd, CMTimeAdd(initialMediaTime, primeLead)) >= 0
    }

    public static func firstPresentablePresentationTime(
        in samples: [MP4IndexedSample],
        startingAt startSampleIndex: Int
    ) -> CMTime? {
        guard startSampleIndex >= 0, startSampleIndex <= samples.count else { return nil }
        return samples.dropFirst(startSampleIndex)
            .first(where: { $0.isInPresentationRange })?
            .presentationTime
    }

    public static func mediaLead(wallClockSeconds: Double, playbackRate: Float) -> CMTime? {
        guard wallClockSeconds.isFinite, wallClockSeconds > 0,
              playbackRate.isFinite, (0.5...5.0).contains(playbackRate) else { return nil }
        return CMTime(
            seconds: wallClockSeconds * Double(playbackRate),
            preferredTimescale: 60_000
        )
    }

    public static func isWithinLead(
        samplePresentationTime: CMTime,
        mediaTime: CMTime,
        maximumLead: CMTime
    ) -> Bool {
        guard samplePresentationTime.isNumeric,
              mediaTime.isNumeric,
              maximumLead.isNumeric,
              CMTimeCompare(maximumLead, .zero) > 0 else {
            return false
        }
        return CMTimeCompare(
            samplePresentationTime,
            CMTimeAdd(mediaTime, maximumLead)
        ) <= 0
    }
}

/// Feeds MP4 AAC-LC compressed samples into the audio renderer attached to the
/// same AVSampleBufferRenderSynchronizer as video. It reads one sample at a
/// time, waits for the shared media clock, limits queued media to a bounded
/// lead window, and retains/retries a sample on renderer backpressure.
///
/// Construct it with the exact same SampleBufferPlaybackClock instance passed
/// to VideoToolboxMP4PlaybackPipeline. The video pipeline starts that clock
/// after its first accepted frame; AAC start may be called before or after
/// video start and waits until the shared clock is actually running.
public final class MP4AACAudioPlaybackPipeline {
    public let audioTrack: MP4SampleTableTrack
    public let playbackClock: SampleBufferPlaybackClock

    private let demuxer: MP4SampleTableDemuxer
    private let sampleFactory: MP4AACSampleBufferFactory
    private var maximumLead: CMTime
    private var primingTarget: CMTime = CMTime(value: 1, timescale: 4)
    private let initialBufferWallClockSeconds: Double = 0.5
    private let initialMediaTime: CMTime
    private let lock = NSLock()

    private var started = false
    private var stopped = false
    private var finished = false
    private var primed = false
    private var waitingForSourceData = false
    private var terminalError: Error?
    private var submittedSampleCount = 0
    private var skippedPrerollSampleCount = 0
    private var audioTask: Task<Void, Never>?
    private var stopFlushTask: Task<Void, Never>?
    private let startSampleIndex: Int

    /// Called once after a terminal range, sample, descriptor or renderer error.
    /// The host should stop the video pipeline and fall back to AVPlayer.
    public var onFailure: ((Error) -> Void)?

    public init(
        demuxer: MP4SampleTableDemuxer,
        audioTrack: MP4SampleTableTrack,
        playbackClock: SampleBufferPlaybackClock,
        maximumLead: CMTime = CMTime(value: 1, timescale: 4),
        startSampleIndex: Int = 0
    ) throws {
        guard audioTrack.kind == .audio, audioTrack.sampleDescription.isAAC else {
            throw MP4AACAudioPipelineError.wrongTrackKind
        }
        guard !audioTrack.samples.isEmpty else {
            throw MP4AACAudioPipelineError.emptyTrack
        }
        guard startSampleIndex >= 0, startSampleIndex <= audioTrack.samples.count else {
            throw MP4AACAudioPipelineError.invalidStartSampleIndex
        }
        guard maximumLead.isNumeric, CMTimeCompare(maximumLead, .zero) > 0 else {
            throw MP4AACAudioPipelineError.invalidLeadWindow
        }

        self.demuxer = demuxer
        self.audioTrack = audioTrack
        self.playbackClock = playbackClock
        self.maximumLead = maximumLead
        self.primingTarget = MP4AACAudioQueuePolicy.initialPrimeLead(for: maximumLead)
            ?? CMTime(value: 1, timescale: 4)
        self.startSampleIndex = startSampleIndex
        if let firstPresentationTime = MP4AACAudioQueuePolicy.firstPresentablePresentationTime(
            in: audioTrack.samples,
            startingAt: startSampleIndex
        ) {
            self.initialMediaTime = firstPresentationTime
            primed = false
        } else {
            // A trailing region containing only edit-list preroll needs no audio enqueue.
            self.initialMediaTime = .zero
            primed = true
        }
        sampleFactory = try MP4AACSampleBufferFactory(
            sampleDescription: audioTrack.sampleDescription
        )
    }

    public var submittedSamples: Int {
        lock.lock()
        defer { lock.unlock() }
        return submittedSampleCount
    }

    public var skippedPrerollSamples: Int {
        lock.lock()
        defer { lock.unlock() }
        return skippedPrerollSampleCount
    }

    public var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    /// True once a bounded initial audio lead has been committed to the renderer.
    public var isPrimed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return primed
    }

    /// True while an AAC sample is waiting on the byte source.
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

    public var leadWindow: CMTime {
        lock.lock()
        defer { lock.unlock() }
        return maximumLead
    }

    public var failureDescription: String? {
        lock.lock()
        defer { lock.unlock() }
        return terminalError?.localizedDescription
    }

    public func start(rate: Float = 1.0) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
        lock.lock()
        guard !started else {
            lock.unlock()
            throw MP4AACAudioPipelineError.alreadyStarted
        }
        guard !stopped else {
            lock.unlock()
            throw MP4AACAudioPipelineError.stopped
        }
        started = true
        maximumLead = MP4AACAudioQueuePolicy.mediaLead(
            wallClockSeconds: initialBufferWallClockSeconds,
            playbackRate: rate
        ) ?? maximumLead
        primingTarget = MP4AACAudioQueuePolicy.initialPrimeLead(for: maximumLead) ?? primingTarget
        lock.unlock()

        let task = Task { [weak self] in
            guard let self else { return }
            await self.submitSamplesInDecodeOrder()
        }

        lock.lock()
        if stopped {
            lock.unlock()
            task.cancel()
            throw MP4AACAudioPipelineError.stopped
        }
        audioTask = task
        lock.unlock()
    }

    /// Stops future enqueueing and completely clears the old audio timeline.
    /// Every concurrent stop/seek/recovery caller awaits the same flush task.
    public func stop(flushFrom _: CMTime? = nil) {
        _ = beginStopAndFlush()
    }

    public func stopAndFlush(from _: CMTime) async {
        await beginStopAndFlush().value
    }

    public func setRate(_ rate: Float) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
        lock.lock()
        guard !stopped else {
            lock.unlock()
            throw MP4AACAudioPipelineError.stopped
        }
        maximumLead = MP4AACAudioQueuePolicy.mediaLead(
            wallClockSeconds: initialBufferWallClockSeconds,
            playbackRate: rate
        ) ?? maximumLead
        lock.unlock()
    }

    private func beginStopAndFlush() -> Task<Void, Never> {
        lock.lock()
        if let existing = stopFlushTask {
            lock.unlock()
            return existing
        }

        stopped = true
        let worker = audioTask
        audioTask = nil
        let clock = playbackClock
        let completion = Task<Void, Never> {
            worker?.cancel()
            await worker?.value
            await clock.flushAudio()
        }
        stopFlushTask = completion
        lock.unlock()
        return completion
    }

    private func submitSamplesInDecodeOrder() async {
        for sample in audioTrack.samples.dropFirst(startSampleIndex) {
            if Task.isCancelled { return }
            if !sample.isInPresentationRange {
                incrementSkippedPrerollCount()
                continue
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
                let sampleBuffer = try sampleFactory.makeSampleBuffer(
                    payload: payload,
                    indexedSample: sample
                )

                guard await waitUntilAudioClockCanAccept(sample.presentationTime) else {
                    return
                }
                guard await enqueueWithBackpressure(sampleBuffer) else {
                    return
                }

                if let rendererFailure = playbackClock.audioRendererFailure {
                    fail(rendererFailure)
                    return
                }
                incrementSubmittedSampleCount(
                    sample: sample,
                    rendererReadyForMoreAudioData: playbackClock.isReadyForMoreAudioData
                )
            } catch {
                fail(error)
                return
            }
        }

        markFinishedIfRunning()
    }

    private func pipelineIsStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func incrementSkippedPrerollCount() {
        lock.lock()
        skippedPrerollSampleCount += 1
        lock.unlock()
    }

    private func incrementSubmittedSampleCount(
        sample: MP4IndexedSample,
        rendererReadyForMoreAudioData: Bool
    ) {
        lock.lock()
        submittedSampleCount += 1
        let sampleEnd = CMTimeAdd(sample.presentationTime, sample.duration)
        if MP4AACAudioQueuePolicy.shouldMarkPrimed(
            sampleEnd: sampleEnd,
            initialMediaTime: initialMediaTime,
            primeLead: primingTarget,
            submittedSampleCount: submittedSampleCount,
            rendererReadyForMoreAudioData: rendererReadyForMoreAudioData
        ) {
            primed = true
        }
        lock.unlock()
    }

    private func markFinishedIfRunning() {
        lock.lock()
        if !stopped {
            finished = true
            primed = true
        }
        lock.unlock()
    }

    private func waitUntilAudioClockCanAccept(_ presentationTime: CMTime) async -> Bool {
        while !Task.isCancelled {
            guard !pipelineIsStopped() else { return false }
            if let rendererFailure = playbackClock.audioRendererFailure {
                fail(rendererFailure)
                return false
            }

            let mediaTime = playbackClock.mediaClock.currentTime
            lock.lock()
            let currentLead = maximumLead
            let currentPrimingTarget = primingTarget
            let isPrimed = primed
            lock.unlock()

            if playbackClock.rate > 0,
               MP4AACAudioQueuePolicy.isWithinLead(
                    samplePresentationTime: presentationTime,
                    mediaTime: mediaTime,
                    maximumLead: currentLead
               ) {
                return true
            }

            // A paused synchronizer may only receive the fixed priming target.
            // Keep this separate from maximumLead, which scales with runtime rate.
            if playbackClock.rate == 0,
               MP4AACAudioQueuePolicy.canPrimeWhilePaused(
                    samplePresentationTime: presentationTime,
                    initialMediaTime: initialMediaTime,
                    maximumLead: currentPrimingTarget,
                    alreadyPrimed: isPrimed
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

    private func enqueueWithBackpressure(_ sampleBuffer: CMSampleBuffer) async -> Bool {
        while !Task.isCancelled {
            guard !pipelineIsStopped() else { return false }
            if let rendererFailure = playbackClock.audioRendererFailure {
                fail(rendererFailure)
                return false
            }

            if playbackClock.enqueueAudio(sampleBuffer) {
                return true
            }
            // If the paused renderer has filled after earlier successful AAC
            // packets, release priming now so video can start the shared clock.
            let currentRate = playbackClock.rate
            lock.lock()
            if MP4AACAudioQueuePolicy.shouldReleaseStartupOnBackpressure(
                playbackRate: currentRate,
                submittedSampleCount: submittedSampleCount
            ) {
                primed = true
            }
            lock.unlock()
            do {
                try await Task.sleep(nanoseconds: 2_000_000)
            } catch {
                return false
            }
        }
        return false
    }

    private func fail(_ error: Error) {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        terminalError = error
        let task = audioTask
        audioTask = nil
        let handler = onFailure
        lock.unlock()

        task?.cancel()
        playbackClock.pause()
        handler?(error)
    }
}
