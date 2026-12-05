import AVFoundation
import AVKit
import CoreMedia
import Foundation

public struct SampleBufferPiPCallbacks {
    public let isPaused: () -> Bool
    public let timeRange: () -> CMTimeRange
    public let setPlaying: (Bool) -> Void
    public let skip: (CMTime, @escaping () -> Void) -> Void
    public let renderSizeChanged: (CMVideoDimensions) -> Void

    public init(
        isPaused: @escaping () -> Bool,
        timeRange: @escaping () -> CMTimeRange,
        setPlaying: @escaping (Bool) -> Void,
        skip: @escaping (CMTime, @escaping () -> Void) -> Void,
        renderSizeChanged: @escaping (CMVideoDimensions) -> Void = { _ in }
    ) {
        self.isPaused = isPaused
        self.timeRange = timeRange
        self.setPlaying = setPlaying
        self.skip = skip
        self.renderSizeChanged = renderSizeChanged
    }
}

/// Implements the complete system Sample Buffer PiP delegate contract.
/// The time-range and skip callbacks must be backed by the same playback
/// coordinator / media clock used by the renderer. A skip completion is
/// forwarded only after the caller has finished seeking and reset its timebase.
public final class SampleBufferPiPDelegate: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate {
    private let callbacks: SampleBufferPiPCallbacks

    public init(callbacks: SampleBufferPiPCallbacks) {
        self.callbacks = callbacks
        super.init()
    }

    public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        callbacks.setPlaying(playing)
    }

    public func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        callbacks.timeRange()
    }

    public func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        callbacks.isPaused()
    }

    public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        callbacks.renderSizeChanged(newRenderSize)
    }

    public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        callbacks.skip(skipInterval, completionHandler)
    }

    public func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        false
    }
}

/// Owns the content source, controller and strongly retained delegate.
/// AVPictureInPictureController.ContentSource holds the delegate weakly, so
/// this owner must remain alive for the complete PiP session.
public final class SampleBufferPiPSession {
    public let delegate: SampleBufferPiPDelegate
    public let contentSource: AVPictureInPictureController.ContentSource
    public let controller: AVPictureInPictureController

    public static var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    public init?(
        displayLayer: AVSampleBufferDisplayLayer,
        callbacks: SampleBufferPiPCallbacks
    ) {
        guard Self.isSupported else { return nil }

        let delegate = SampleBufferPiPDelegate(callbacks: callbacks)
        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: delegate
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)

        self.delegate = delegate
        self.contentSource = contentSource
        self.controller = controller
    }

    public var isPictureInPictureActive: Bool {
        controller.isPictureInPictureActive
    }

    public var isPictureInPicturePossible: Bool {
        controller.isPictureInPicturePossible
    }

    public func start() {
        guard isPictureInPicturePossible else { return }
        controller.startPictureInPicture()
    }

    public func stop() {
        guard isPictureInPictureActive else { return }
        controller.stopPictureInPicture()
    }

    /// Call after seek/play/pause changes so the system refreshes the delegate's
    /// paused state and playable time range from the shared media clock.
    public func invalidatePlaybackState() {
        contentSource.invalidatePlaybackState()
    }
}
