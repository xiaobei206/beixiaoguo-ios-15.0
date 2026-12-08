import AVFoundation
import CoreMedia
import Foundation

public enum SampleBufferPlaybackError: Error, Equatable, LocalizedError {
    case invalidRate
    case formatDescriptionCreationFailed(OSStatus)
    case sampleBufferCreationFailed(OSStatus)
    case audioRendererFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRate:
            return "The Sample Buffer playback rate is invalid."
        case let .formatDescriptionCreationFailed(status):
            return "Could not create the Sample Buffer format description (OSStatus \(status))."
        case let .sampleBufferCreationFailed(status):
            return "Could not create the Sample Buffer (OSStatus \(status))."
        case let .audioRendererFailed(reason):
            return "The AAC audio renderer failed: \(reason)"
        }
    }
}

/// Shared audio/video media clock backed by AVSampleBufferRenderSynchronizer.
/// The audio renderer is attached first so the synchronizer can use its audio
/// clock as the timebase for the video display layer.
public final class SampleBufferPlaybackClock {
    private enum PendingAudioOperation {
        case fullFlush(CheckedContinuation<Void, Never>)
        case partialFlush(CMTime, CheckedContinuation<Bool, Never>)
        case automaticFlush(CMTime)
    }

    public let synchronizer: AVSampleBufferRenderSynchronizer
    public let audioRenderer: AVSampleBufferAudioRenderer
    public lazy var mediaClock = RenderSynchronizerMediaClock(synchronizer: synchronizer)

    private let audioSerializationQueue = DispatchQueue(
        label: "com.beixiaoguo.playback.audio-renderer-serialization",
        qos: .userInitiated
    )
    private var partialFlushInProgress = false
    private var pendingAudioOperations: [PendingAudioOperation] = []
    private var automaticFlushObserver: NSObjectProtocol?
    private var automaticAudioFlushHandler: ((CMTime) -> Void)?

    /// Synchronized external access; the renderer callback reads the backing
    /// handler directly because it already runs on audioSerializationQueue.
    public var onAutomaticAudioFlush: ((CMTime) -> Void)? {
        get { audioSerializationQueue.sync { automaticAudioFlushHandler } }
        set { audioSerializationQueue.sync { automaticAudioFlushHandler = newValue } }
    }

    public init(audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain) {
        synchronizer = AVSampleBufferRenderSynchronizer()
        // The engine has its own bounded pre-roll policy. Do not let the
        // synchronizer's sufficient-data heuristic indefinitely delay startup.
        synchronizer.delaysRateChangeUntilHasSufficientMediaData = false
        audioRenderer = AVSampleBufferAudioRenderer()
        audioRenderer.audioTimePitchAlgorithm = audioPitchAlgorithm
        synchronizer.addRenderer(audioRenderer)

        automaticFlushObserver = NotificationCenter.default.addObserver(
            forName: .AVSampleBufferAudioRendererWasFlushedAutomatically,
            object: audioRenderer,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            self.audioSerializationQueue.async {
                // The notification arrives on an arbitrary thread. Preserve its
                // recovery point, then serialize the full flush with enqueue and
                // any in-flight partial flush before notifying the engine.
                let suppliedTime = (notification.userInfo?[AVSampleBufferAudioRendererFlushTimeKey] as? NSValue)?.timeValue
                let restartTime: CMTime
                if let suppliedTime, suppliedTime.isNumeric {
                    restartTime = suppliedTime
                } else {
                    restartTime = self.mediaClock.currentTime
                }

                if self.partialFlushInProgress {
                    self.pendingAudioOperations.append(.automaticFlush(restartTime))
                } else {
                    self.audioRenderer.flush()
                    self.automaticAudioFlushHandler?(restartTime)
                }
            }
        }
    }

    deinit {
        if let automaticFlushObserver {
            NotificationCenter.default.removeObserver(automaticFlushObserver)
        }
    }

    public var timebase: CMTimebase? { synchronizer.timebase }
    public var rate: Float { synchronizer.rate }
    public var synchronizerTimeSeconds: Double {
        guard let timebase else { return .nan }
        return CMTimebaseGetTime(timebase).seconds
    }
    public var audioRendererIsFailed: Bool { audioRenderer.status == .failed }
    public var audioRendererFailure: Error? {
        guard audioRendererIsFailed else { return nil }
        return SampleBufferPlaybackError.audioRendererFailed(
            audioRendererErrorDescription ?? "The renderer entered failed status without an NSError."
        )
    }
    public var audioPitchAlgorithm: AVAudioTimePitchAlgorithm {
        get { audioRenderer.audioTimePitchAlgorithm }
        set { audioRenderer.audioTimePitchAlgorithm = newValue }
    }
    public var isReadyForMoreAudioData: Bool {
        audioSerializationQueue.sync {
            !partialFlushInProgress && audioRenderer.isReadyForMoreMediaData
        }
    }
    public var audioRendererErrorDescription: String? {
        audioRenderer.error?.localizedDescription
    }
    public var audioRendererStatusDescription: String {
        String(describing: audioRenderer.status)
    }

    public func setRate(_ rate: Float) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
        synchronizer.setRate(rate, time: .invalid)
    }

    public func pause() {
        synchronizer.setRate(0, time: .invalid)
    }

    /// Pins a newly created playback clock to the first presentation timestamp
    /// while remaining paused, so decode/renderer priming cannot advance time.
    public func pause(at time: CMTime) {
        synchronizer.setRate(0, time: time)
    }

    /// Returns false under renderer backpressure or a serialized flush.
    @discardableResult
    public func enqueueAudio(_ sampleBuffer: CMSampleBuffer) -> Bool {
        audioSerializationQueue.sync {
            guard !partialFlushInProgress,
                  audioRenderer.isReadyForMoreMediaData else { return false }
            audioRenderer.enqueue(sampleBuffer)
            return true
        }
    }

    /// Completely discards the audio timeline. Used by seek, stop and renderer
    /// replacement. The operation completes before a later enqueue can proceed.
    public func flushAudio() async {
        await withCheckedContinuation { continuation in
            audioSerializationQueue.async {
                if self.partialFlushInProgress {
                    self.pendingAudioOperations.append(.fullFlush(continuation))
                } else {
                    self.audioRenderer.flush()
                    continuation.resume()
                }
            }
        }
    }

    /// Partial flush is only for replacing future samples while deliberately
    /// preserving queued samples before the supplied source time.
    @discardableResult
    public func flushAudio(from time: CMTime) async -> Bool {
        await withCheckedContinuation { continuation in
            audioSerializationQueue.async {
                guard time.isNumeric else {
                    continuation.resume(returning: false)
                    return
                }
                if self.partialFlushInProgress {
                    self.pendingAudioOperations.append(.partialFlush(time, continuation))
                } else {
                    self.beginPartialFlush(from: time, continuation: continuation)
                }
            }
        }
    }

    // All calls to this helper are made on audioSerializationQueue.
    private func beginPartialFlush(
        from time: CMTime,
        continuation: CheckedContinuation<Bool, Never>
    ) {
        partialFlushInProgress = true
        Task { [weak self] in
            guard let self else {
                continuation.resume(returning: false)
                return
            }
            let succeeded = await self.audioRenderer.flush(fromSourceTime: time)
            self.audioSerializationQueue.async {
                self.partialFlushInProgress = false
                continuation.resume(returning: succeeded)
                self.drainPendingAudioOperations()
            }
        }
    }

    // Drain deferred flushes in arrival order, stopping when another partial
    // flush suspends. This prevents full/partial flush overlap as well as
    // enqueue/flush overlap.
    private func drainPendingAudioOperations() {
        while !partialFlushInProgress, !pendingAudioOperations.isEmpty {
            let operation = pendingAudioOperations.removeFirst()
            switch operation {
            case .fullFlush(let continuation):
                audioRenderer.flush()
                continuation.resume()
            case .automaticFlush(let restartTime):
                audioRenderer.flush()
                automaticAudioFlushHandler?(restartTime)
            case .partialFlush(let time, let continuation):
                beginPartialFlush(from: time, continuation: continuation)
                return
            }
        }
    }
}

/// AVSampleBufferDisplayLayer is the rendering surface on every supported OS.
/// iOS 17 / macOS 14 and newer enqueue through sampleBufferRenderer; iOS 15/16
/// keep the original display-layer enqueue API behind the same adapter.
public final class SampleBufferVideoRenderer {
    public let displayLayer: AVSampleBufferDisplayLayer
    public let synchronizer: AVSampleBufferRenderSynchronizer

    public init(synchronizer: AVSampleBufferRenderSynchronizer) {
        self.synchronizer = synchronizer
        displayLayer = AVSampleBufferDisplayLayer()
        displayLayer.videoGravity = .resizeAspect
        // The synchronizer owns this renderer's timeline after attachment.
        synchronizer.addRenderer(displayLayer)
    }

    public var isReadyForMoreMediaData: Bool {
        if #available(iOS 17.0, macOS 14.0, *) {
            return displayLayer.sampleBufferRenderer.isReadyForMoreMediaData
        }
        return displayLayer.isReadyForMoreMediaData
    }

    /// A renderer that entered the system's decoder-resource failure state must
    /// be flushed before use. The owning engine then rebuilds its decoder and
    /// prerolls a new SampleBuffer timeline.
    public var requiresFlushToResumeDecoding: Bool {
        if #available(iOS 17.0, macOS 14.0, *) {
            return displayLayer.sampleBufferRenderer.requiresFlushToResumeDecoding
        }
        return displayLayer.requiresFlushToResumeDecoding
    }

    public var isFailed: Bool {
        if #available(iOS 17.0, macOS 14.0, *) {
            return displayLayer.sampleBufferRenderer.status == .failed
        }
        return displayLayer.status == .failed
    }

    public var failureDescription: String? {
        if #available(iOS 17.0, macOS 14.0, *) {
            return displayLayer.sampleBufferRenderer.error?.localizedDescription
        }
        return displayLayer.error?.localizedDescription
    }

    /// False indicates renderer backpressure. The caller decides whether to
    /// retry or drop the decoded frame at the next display tick.
    @discardableResult
    public func enqueue(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard isReadyForMoreMediaData else { return false }
        if #available(iOS 17.0, macOS 14.0, *) {
            displayLayer.sampleBufferRenderer.enqueue(sampleBuffer)
        } else {
            displayLayer.enqueue(sampleBuffer)
        }
        return true
    }

    @discardableResult
    public func enqueueDecodedFrame(_ frame: DecodedVideoFrame) throws -> Bool {
        try enqueue(Self.makeDisplaySampleBuffer(from: frame))
    }

    /// Wrap a VideoToolbox output image buffer with its original PTS/duration.
    public static func makeDisplaySampleBuffer(from frame: DecodedVideoFrame) throws -> CMSampleBuffer {
        var formatDescription: CMVideoFormatDescription?
        let formatStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: frame.imageBuffer,
            formatDescriptionOut: &formatDescription
        )
        guard formatStatus == noErr, let formatDescription else {
            throw SampleBufferPlaybackError.formatDescriptionCreationFailed(formatStatus)
        }

        var timing = CMSampleTimingInfo(
            duration: frame.duration,
            presentationTimeStamp: frame.presentationTime,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = withUnsafePointer(to: &timing) { timingPointer in
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: frame.imageBuffer,
                formatDescription: formatDescription,
                sampleTiming: timingPointer,
                sampleBufferOut: &sampleBuffer
            )
        }
        guard sampleStatus == noErr, let sampleBuffer else {
            throw SampleBufferPlaybackError.sampleBufferCreationFailed(sampleStatus)
        }
        return sampleBuffer
    }

    public func flush() {
        if #available(iOS 17.0, macOS 14.0, *) {
            displayLayer.sampleBufferRenderer.flush()
        } else {
            displayLayer.flush()
        }
    }

}
