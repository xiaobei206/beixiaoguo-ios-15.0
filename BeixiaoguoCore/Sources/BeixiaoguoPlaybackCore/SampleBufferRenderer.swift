import AVFoundation
import CoreMedia
import Foundation

public enum SampleBufferPlaybackError: Error, Equatable {
    case invalidRate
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

    public func setRate(_ rate: Float) throws {
        guard rate.isFinite, (0.5...5.0).contains(rate) else {
            throw SampleBufferPlaybackError.invalidRate
        }
        synchronizer.setRate(rate, time: .invalid)
    }

    public func pause() {
        synchronizer.setRate(0, time: .invalid)
    }

    public func enqueueAudio(_ sampleBuffer: CMSampleBuffer) {
        audioRenderer.enqueue(sampleBuffer)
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
    }

    public var isReadyForMoreMediaData: Bool {
        if #available(iOS 17.0, macOS 14.0, *) {
            return displayLayer.sampleBufferRenderer.isReadyForMoreMediaData
        }
        return displayLayer.isReadyForMoreMediaData
    }

    public func enqueue(_ sampleBuffer: CMSampleBuffer) {
        guard isReadyForMoreMediaData else { return }
        if #available(iOS 17.0, macOS 14.0, *) {
            displayLayer.sampleBufferRenderer.enqueue(sampleBuffer)
        } else {
            displayLayer.enqueue(sampleBuffer)
        }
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
