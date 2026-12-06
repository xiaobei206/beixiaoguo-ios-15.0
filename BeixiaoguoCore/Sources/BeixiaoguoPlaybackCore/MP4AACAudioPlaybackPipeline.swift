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
    private let maximumLead: CMTime
    private let lock = NSLock()

    private var started = false
    private var stopped = false
    private var finished = false
    private var terminalError: Error?
    private var submittedSampleCount = 0
    private var skippedPrerollSampleCount = 0
    private var audioTask: Task<Void, Never>?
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
        self.startSampleIndex = startSampleIndex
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

    public var failureDescription: String? {
        lock.lock()
        defer { lock.unlock() }
        return terminalError?.localizedDescription
    }

    public func start() throws {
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

    /// Stops future enqueueing and optionally flushes audio at a new timeline.
    /// For ordinary pause/rate changes, control the shared playback clock.
    public func stop(flushFrom time: CMTime? = nil) {
        let task = markStoppedAndTakeTask()
        task?.cancel()
        if let time {
            let clock = playbackClock
            Task {
                await task?.value
                await clock.flushAudio(from: time)
            }
        }
    }

    public func stopAndFlush(from time: CMTime) async {
        let task = markStoppedAndTakeTask()
        task?.cancel()
        await task?.value
        await playbackClock.flushAudio(from: time)
    }

    private func markStoppedAndTakeTask() -> Task<Void, Never>? {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return nil }
        stopped = true
        let task = audioTask
        audioTask = nil
        return task
    }

    private func submitSamplesInDecodeOrder() async {
        for sample in audioTrack.samples.dropFirst(startSampleIndex) {
            if Task.isCancelled { return }
            if !sample.isInPresentationRange {
                incrementSkippedPrerollCount()
                continue
            }

            do {
                let payload = try await demuxer.readSample(sample)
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

                incrementSubmittedSampleCount()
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

    private func incrementSubmittedSampleCount() {
        lock.lock()
        submittedSampleCount += 1
        lock.unlock()
    }

    private func markFinishedIfRunning() {
        lock.lock()
        if !stopped {
            finished = true
        }
        lock.unlock()
    }

    private func waitUntilAudioClockCanAccept(_ presentationTime: CMTime) async -> Bool {
        while !Task.isCancelled {
            guard !pipelineIsStopped() else { return false }

            let mediaTime = playbackClock.mediaClock.currentTime
            if playbackClock.rate > 0,
               MP4AACAudioQueuePolicy.isWithinLead(
                    samplePresentationTime: presentationTime,
                    mediaTime: mediaTime,
                    maximumLead: maximumLead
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

            if playbackClock.enqueueAudio(sampleBuffer) {
                return true
            }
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
