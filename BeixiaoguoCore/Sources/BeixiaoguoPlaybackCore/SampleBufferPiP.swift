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
public final class SampleBufferPiPSession: NSObject, AVPictureInPictureControllerDelegate {
    public let delegate: SampleBufferPiPDelegate
    public let contentSource: AVPictureInPictureController.ContentSource
    public let controller: AVPictureInPictureController
    public var onActiveStateChanged: ((Bool) -> Void)?
    public var onAvailabilityChanged: ((Bool) -> Void)?
    public var onFailure: ((Error) -> Void)?
    private var possibleObservation: NSKeyValueObservation?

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
        super.init()
        controller.delegate = self
        // This app exposes an explicit manual PiP action; automatic inline
        // launch is a separate UX decision and remains disabled on iOS.
#if os(iOS)
        controller.canStartPictureInPictureAutomaticallyFromInline = false
#endif
        possibleObservation = controller.observe(
            \.isPictureInPicturePossible,
            options: [.initial, .new]
        ) { [weak self] observedController, _ in
            let possible = observedController.isPictureInPicturePossible
            DispatchQueue.main.async { [weak self] in
                self?.onAvailabilityChanged?(possible)
            }
        }
    }

    public var isPictureInPictureActive: Bool {
        controller.isPictureInPictureActive
    }

    public var isPictureInPicturePossible: Bool {
        controller.isPictureInPicturePossible
    }

    @discardableResult
    public func start() -> Bool {
        guard isPictureInPicturePossible else { return false }
        controller.startPictureInPicture()
        return true
    }

    public func stop() {
        guard isPictureInPictureActive else { return }
        controller.stopPictureInPicture()
    }

    /// Call after seek/play/pause changes so the system refreshes the delegate's
    /// paused state and playable time range from the shared media clock.
    public func invalidatePlaybackState() {
        controller.invalidatePlaybackState()
    }

    public func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        onActiveStateChanged?(true)
    }

    public func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        onActiveStateChanged?(false)
    }

    public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        onFailure?(error)
    }

    deinit {
        possibleObservation?.invalidate()
        controller.delegate = nil
    }
}

/// Drives SampleBuffer video output while PiP keeps the application active.
/// This serial timer remains independent of the foreground CADisplayLink.
public final class SampleBufferPiPDisplayPump {
    private let queue = DispatchQueue(
        label: "com.beixiaoguo.playback.sample-buffer-pip-display",
        qos: .userInitiated
    )
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?

    public init() {}

    public func start(
        interval: DispatchTimeInterval = .milliseconds(16),
        tick: @escaping () throws -> Void,
        onFailure: @escaping (Error) -> Void
    ) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            do {
                try tick()
            } catch {
                self?.stop()
                onFailure(error)
            }
        }
        lock.lock()
        self.timer = timer
        lock.unlock()
        timer.resume()
    }

    public func stop() {
        lock.lock()
        let current = timer
        timer = nil
        lock.unlock()
        current?.setEventHandler {}
        current?.cancel()
    }

    deinit {
        stop()
    }
}
