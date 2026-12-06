import AVFoundation
import CoreMedia
import Foundation

public enum SampleBufferPlaybackError: Error, Equatable {
    case invalidRate
    case formatDescriptionCreationFailed(OSStatus)
    case sampleBufferCreationFailed(OSStatus)
}

/// Shared audio/video media clock backed by AVSampleBufferRenderSynchronizer.
/// The audio renderer is attached first so the synchronizer can use its audio
/// clock as the timebase for the video display layer.
public final class SampleBufferPlaybackClock {
    public let synchronizer: AVSampleBufferRenderSynchronizer
    public let audioRenderer: AVSampleBufferAudioRenderer
    public lazy var mediaClock = RenderSynchronizerMediaClock(synchronizer: synchronizer)

    public init(audioPitchAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain) {
        synchronizer = AVSampleBufferRenderSynchronizer()
        audioRenderer = AVSampleBufferAudioRenderer()
        audioRenderer.audioTimePitchAlgorithm = audioPitchAlgorithm
        synchronizer.addRenderer(audioRenderer)
    }

    public var timebase: CMTimebase? { synchronizer.timebase }
    public var rate: Float { synchronizer.rate }
    public var audioPitchAlgorithm: AVAudioTimePitchAlgorithm {
        get { audioRenderer.audioTimePitchAlgorithm }
        set { audioRenderer.audioTimePitchAlgorithm = newValue }
    }
    public var isReadyForMoreAudioData: Bool {
        audioRenderer.isReadyForMoreMediaData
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

    /// Returns false under AVSampleBufferAudioRenderer backpressure. The
    /// caller must retain and retry the sample rather than silently dropping it.
    @discardableResult
    public func enqueueAudio(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard audioRenderer.isReadyForMoreMediaData else { return false }
        audioRenderer.enqueue(sampleBuffer)
        return true
    }

    public func flushAudio(from time: CMTime) async {
        await audioRenderer.flush(fromSourceTime: time)
    }
}

/// AVSampleBufferDisplayLayer is the rendering surface on every supported OS.
/// iOS 17 / macOS 14 and newer enqueue through sampleBufferRenderer; iOS 15/16
/// keep the original display-layer enqueue API behind the same adapter.
public final class SampleBufferVideoRenderer {
    public let displayLayer: AVSampleBufferDisplayLayer
    private let synchronizer: AVSampleBufferRenderSynchronizer

    public init(synchronizer: AVSampleBufferRenderSynchronizer) {
        self.synchronizer = synchronizer
        displayLayer = AVSampleBufferDisplayLayer()
        displayLayer.controlTimebase = synchronizer.timebase
        displayLayer.videoGravity = .resizeAspect
        // Register this layer with the shared clock, not just its timebase.
        synchronizer.addRenderer(displayLayer)
    }

    public var isReadyForMoreMediaData: Bool {
        if #available(iOS 17.0, macOS 14.0, *) {
            return displayLayer.sampleBufferRenderer.isReadyForMoreMediaData
        }
        return displayLayer.isReadyForMoreMediaData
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

    public func resynchronizeToClock() {
        displayLayer.controlTimebase = synchronizer.timebase
    }
}
