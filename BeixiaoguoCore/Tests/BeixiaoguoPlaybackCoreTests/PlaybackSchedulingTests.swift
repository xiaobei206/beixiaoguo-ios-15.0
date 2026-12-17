import AVFoundation
import CoreMedia
import CoreVideo
import XCTest
@testable import BeixiaoguoPlaybackCore

final class PlaybackSchedulingTests: XCTestCase {
    func testPausedHighRatePlaybackHoldsAfterFirstEnqueuedFrame() {
        XCTAssertTrue(PlaybackFrameAdvancePolicy.shouldHoldAfterFirstFrame(
            hasEnqueuedFirstFrame: true, isUserPaused: true, rate: 3.0
        ))
        XCTAssertTrue(PlaybackFrameAdvancePolicy.shouldHoldAfterFirstFrame(
            hasEnqueuedFirstFrame: true, isUserPaused: true, rate: 5.0
        ))
        XCTAssertTrue(PlaybackFrameAdvancePolicy.shouldHoldAfterFirstFrame(
            hasEnqueuedFirstFrame: true, isUserPaused: false, rate: 0.0
        ))
        XCTAssertFalse(PlaybackFrameAdvancePolicy.shouldHoldAfterFirstFrame(
            hasEnqueuedFirstFrame: false, isUserPaused: true, rate: 0.0
        ))
        XCTAssertFalse(PlaybackFrameAdvancePolicy.shouldHoldAfterFirstFrame(
            hasEnqueuedFirstFrame: true, isUserPaused: false, rate: 5.0
        ))
    }

    func testStandbyTransitionPolicyControlsAttachAndPrerenderSafely() {
        let foreground = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: true,
            isBackgrounded: false,
            isPiPActive: false
        )
        XCTAssertFalse(foreground.playWhenReady)
        XCTAssertTrue(foreground.attachStandbyLayer)
        XCTAssertTrue(foreground.prerenderFirstFrame)

        let noPrerender = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: false,
            isBackgrounded: false,
            isPiPActive: false
        )
        XCTAssertFalse(noPrerender.attachStandbyLayer)
        XCTAssertFalse(noPrerender.prerenderFirstFrame)

        let background = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: true,
            isBackgrounded: true,
            isPiPActive: false
        )
        XCTAssertFalse(background.attachStandbyLayer)
        XCTAssertFalse(background.prerenderFirstFrame)

        let pip = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: true,
            isBackgrounded: false,
            isPiPActive: true
        )
        XCTAssertFalse(pip.attachStandbyLayer)
        XCTAssertFalse(pip.prerenderFirstFrame)
    }

    func testDecodedImageBecomesTimedDisplaySampleBuffer() throws {
        var pixelBuffer: CVPixelBuffer?
        let pixelStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            16,
            16,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        XCTAssertEqual(pixelStatus, kCVReturnSuccess)
        let imageBuffer = try XCTUnwrap(pixelBuffer)
        let pts = CMTime(value: 42, timescale: 30)
        let duration = CMTime(value: 1, timescale: 30)
        let frame = DecodedVideoFrame(
            imageBuffer: imageBuffer,
            presentationTime: pts,
            duration: duration,
            generation: 7
        )

        let sampleBuffer = try SampleBufferVideoRenderer.makeDisplaySampleBuffer(from: frame)
        XCTAssertEqual(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), pts), 0)
        XCTAssertEqual(CMTimeCompare(CMSampleBufferGetDuration(sampleBuffer), duration), 0)
        XCTAssertTrue(CMSampleBufferDataIsReady(sampleBuffer))
    }


    private func time(_ value: Int64, scale: Int32 = 1_000) -> CMTime {
        CMTime(value: value, timescale: scale)
    }

    func testDecodeAheadLeadIsCappedByAvailableQueueSlots() {
        let frameInterval = CMTime(value: 1, timescale: 60)
        let sixtyFPS = PlaybackDecodeAheadPolicy.boundedMediaLead(
            wallClockSeconds: 0.34,
            playbackRate: 3.0,
            nominalFrameInterval: frameInterval,
            effectiveQueueCapacity: 64,
            reorderDepth: 2,
            decoderInFlightLimit: 4,
            safetyMargin: 2
        )
        XCTAssertNotNil(sixtyFPS)
        XCTAssertEqual(CMTimeGetSeconds(sixtyFPS!), 56.0 / 60.0, accuracy: 0.0001)

        let memoryLimited4K = PlaybackDecodeAheadPolicy.boundedMediaLead(
            wallClockSeconds: 0.34,
            playbackRate: 5.0,
            nominalFrameInterval: frameInterval,
            effectiveQueueCapacity: 32,
            reorderDepth: 2,
            decoderInFlightLimit: 4,
            safetyMargin: 2
        )
        XCTAssertNotNil(memoryLimited4K)
        XCTAssertEqual(CMTimeGetSeconds(memoryLimited4K!), 24.0 / 60.0, accuracy: 0.0001)
    }

    func testPreviouslyStartedClockMustResumeWhenSynchronizerRateIsZero() {
        for rate: Float in [1, 2, 3, 5] {
            XCTAssertTrue(PlaybackClockResumePolicy.shouldResume(
                hasEnqueuedFirstFrame: true, audioPrimed: true,
                requestedRate: rate,
                clockStarted: true, synchronizerRate: 0,
                userPaused: false, seeking: false, endOfFile: false
            ), "Resume must restart a clock that was already started at \(rate)x")
        }
        XCTAssertFalse(PlaybackClockResumePolicy.shouldResume(
            hasEnqueuedFirstFrame: true, audioPrimed: true,
            requestedRate: 1,
            clockStarted: true, synchronizerRate: 1,
            userPaused: false, seeking: false, endOfFile: false
        ))
        XCTAssertFalse(PlaybackClockResumePolicy.shouldResume(
            hasEnqueuedFirstFrame: true, audioPrimed: true,
            requestedRate: 1,
            clockStarted: true, synchronizerRate: 0,
            userPaused: true, seeking: false, endOfFile: false
        ))
        XCTAssertFalse(PlaybackClockResumePolicy.shouldResume(
            hasEnqueuedFirstFrame: false, audioPrimed: true,
            requestedRate: 1,
            clockStarted: false, synchronizerRate: 0,
            userPaused: false, seeking: false, endOfFile: false
        ))
        XCTAssertFalse(PlaybackClockResumePolicy.shouldResume(
            hasEnqueuedFirstFrame: true, audioPrimed: false,
            requestedRate: 1,
            clockStarted: false, synchronizerRate: 0,
            userPaused: false, seeking: false, endOfFile: false
        ))
    }

    func testStartupWatchdogSuspendsForPauseAndRequiresFirstFramePlusAudio() {
        XCTAssertFalse(PlaybackStartupWatchdogPolicy.shouldFailStartup(
            elapsed: 30, userPaused: true, seeking: false, requestedRate: 1,
            playbackExpected: true, firstFrameCommitted: false, audioPrimed: false
        ))
        XCTAssertFalse(PlaybackStartupWatchdogPolicy.shouldFailStartup(
            elapsed: 30, userPaused: false, seeking: false, requestedRate: 0,
            playbackExpected: true, firstFrameCommitted: false, audioPrimed: false
        ))
        XCTAssertFalse(PlaybackStartupWatchdogPolicy.shouldFailStartup(
            elapsed: 30, userPaused: false, seeking: false, requestedRate: 1,
            playbackExpected: true, firstFrameCommitted: true, audioPrimed: true
        ))
        XCTAssertTrue(PlaybackStartupWatchdogPolicy.shouldFailStartup(
            elapsed: 15.1, userPaused: false, seeking: false, requestedRate: 1,
            playbackExpected: true, firstFrameCommitted: false, audioPrimed: true
        ))
    }

    func testPlaybackStallWatchdogExcludesPauseSeekBufferingAndEOFButCatchesZeroClockDeadlock() {
        let check: (Bool, Bool, Float, Bool, Bool, Bool, Bool) -> Bool = {
            paused, seeking, rate, expected, buffering, eof, progressed in
            PlaybackStallWatchdogPolicy.shouldFailStalledPlayback(
                elapsed: 3.1, userPaused: paused, seeking: seeking,
                requestedRate: rate, playbackExpected: expected,
                buffering: buffering, endOfFile: eof, mediaProgressed: progressed
            )
        }
        XCTAssertFalse(PlaybackStallWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: 10.0, userPaused: true, seeking: false,
            requestedRate: 3, playbackExpected: true, buffering: false,
            endOfFile: false, mediaProgressed: false
        ), "A ten-second user pause must never trigger playback-stall fallback.")
        XCTAssertTrue(check(false, false, 1, true, false, false, false))
        XCTAssertTrue(check(false, false, 5, true, false, false, false))
        XCTAssertFalse(check(true, false, 1, true, false, false, false))
        XCTAssertFalse(check(false, true, 1, true, false, false, false))
        XCTAssertFalse(check(false, false, 1, true, true, false, false))
        XCTAssertFalse(check(false, false, 1, true, false, true, false))
        XCTAssertFalse(check(false, false, 0, true, false, false, false))
        XCTAssertFalse(check(false, false, 1, false, false, false, false))
        XCTAssertFalse(check(false, false, 1, true, false, false, true))
    }

    func testFirstFrameCommitRequiresEnqueueRenderingHealthyAttachedBoundsAndLayoutCommit() {
        XCTAssertTrue(PlaybackFirstFrameCommitReadiness(
            sampleEnqueued: true, displayLayerRendering: true,
            displayLayerHasError: false, viewAttached: true,
            boundsValid: true, layoutTransactionCommitted: true
        ).isCommitted)
        XCTAssertFalse(PlaybackFirstFrameCommitReadiness(
            sampleEnqueued: true, displayLayerRendering: false,
            displayLayerHasError: false, viewAttached: true,
            boundsValid: true, layoutTransactionCommitted: true
        ).isCommitted)
        XCTAssertFalse(PlaybackFirstFrameCommitReadiness(
            sampleEnqueued: true, displayLayerRendering: true,
            displayLayerHasError: true, viewAttached: true,
            boundsValid: true, layoutTransactionCommitted: true
        ).isCommitted)
        XCTAssertFalse(PlaybackFirstFrameCommitReadiness(
            sampleEnqueued: true, displayLayerRendering: true,
            displayLayerHasError: false, viewAttached: false,
            boundsValid: true, layoutTransactionCommitted: true
        ).isCommitted)
        XCTAssertFalse(PlaybackFirstFrameCommitReadiness(
            sampleEnqueued: true, displayLayerRendering: true,
            displayLayerHasError: false, viewAttached: true,
            boundsValid: false, layoutTransactionCommitted: true
        ).isCommitted)
        XCTAssertFalse(PlaybackFirstFrameCommitReadiness(
            sampleEnqueued: true, displayLayerRendering: true,
            displayLayerHasError: false, viewAttached: true,
            boundsValid: true, layoutTransactionCommitted: false
        ).isCommitted)
    }

    func testDanmakuGatePreservesCommitDuringLoadingButDoesNotOpenUntilLoadingEnds() {
        let loading = DanmakuOverlayGateConditions(
            enabled: true, firstFrameCommitted: true, viewAttached: true,
            boundsValid: true, layoutCommitted: true, loading: true, episodeTransitioning: false,
            sessionMatches: true, episodeMatches: true, generationMatches: true
        )
        XCTAssertEqual(DanmakuOverlayGatePolicy.evaluate(loading), .closed("loading"))
        let ready = DanmakuOverlayGateConditions(
            enabled: true, firstFrameCommitted: true, viewAttached: true,
            boundsValid: true, layoutCommitted: true, loading: false, episodeTransitioning: false,
            sessionMatches: true, episodeMatches: true, generationMatches: true
        )
        XCTAssertEqual(DanmakuOverlayGatePolicy.evaluate(ready), .open)
        XCTAssertEqual(DanmakuOverlayGatePolicy.evaluate(DanmakuOverlayGateConditions(
            enabled: true, firstFrameCommitted: false, viewAttached: true,
            boundsValid: true, layoutCommitted: true, loading: false, episodeTransitioning: false,
            sessionMatches: true, episodeMatches: true, generationMatches: true
        )), .closed("waiting-for-committed-frame"))
        XCTAssertEqual(DanmakuOverlayGatePolicy.evaluate(DanmakuOverlayGateConditions(
            enabled: true, firstFrameCommitted: true, viewAttached: true,
            boundsValid: true, layoutCommitted: true, loading: false, episodeTransitioning: false,
            sessionMatches: false, episodeMatches: true, generationMatches: true
        )), .closed("session-mismatch"))
    }

    func testStalledPlaybackWatchdogCatchesZeroRateAndNonzeroRateDeadlocks() {
        XCTAssertTrue(PlaybackStartupWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: 3.1,
            userPaused: false,
            seeking: false,
            mediaProgressed: false
        ))
        XCTAssertFalse(PlaybackStartupWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: 2.9,
            userPaused: false,
            seeking: false,
            mediaProgressed: false
        ))
        XCTAssertFalse(PlaybackStartupWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: 4,
            userPaused: true,
            seeking: false,
            mediaProgressed: false
        ))
        XCTAssertFalse(PlaybackStartupWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: 4,
            userPaused: false,
            seeking: true,
            mediaProgressed: false
        ))
        XCTAssertFalse(PlaybackStartupWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: 4,
            userPaused: false,
            seeking: false,
            mediaProgressed: true
        ))
    }
    func testPTSReorderBufferRestoresPresentationOrderWithoutChangingPayloads() throws {
        var buffer = PlaybackPTSReorderBuffer<String>(capacity: 8)
        try buffer.insert("P-frame", presentationTime: time(300))
        try buffer.insert("B-frame-1", presentationTime: time(100))
        try buffer.insert("B-frame-2", presentationTime: time(200))

        let ready = buffer.removeReady(through: time(200))
        XCTAssertEqual(ready.map(\.payload), ["B-frame-1", "B-frame-2"])
        XCTAssertEqual(ready.map(\.presentationTime.value), [100, 200])
        XCTAssertEqual(buffer.count, 1)
        XCTAssertEqual(buffer.removeReady(through: time(300)).map(\.payload), ["P-frame"])
    }

    func testEqualPTSValuesKeepCallbackArrivalOrder() throws {
        var buffer = PlaybackPTSReorderBuffer<String>(capacity: 4)
        try buffer.insert("first", presentationTime: time(100))
        try buffer.insert("second", presentationTime: time(100))
        try buffer.insert("third", presentationTime: time(100))

        XCTAssertEqual(buffer.removeReady(through: time(100)).map(\.payload), [
            "first", "second", "third"
        ])
    }

    func testQueueOverflowBackpressuresInsteadOfDroppingFrames() throws {
        var buffer = PlaybackPTSReorderBuffer<String>(capacity: 1)
        try buffer.insert("kept", presentationTime: time(100))

        XCTAssertThrowsError(try buffer.insert("not accepted", presentationTime: time(200))) {
            XCTAssertEqual(
                $0 as? PlaybackSchedulingError,
                .capacityExceeded(limit: 1)
            )
            XCTAssertTrue($0.localizedDescription.contains("limit=1"))
        }
        XCTAssertEqual(buffer.count, 1)
        XCTAssertEqual(buffer.removeReady(through: time(100)).map(\.payload), ["kept"])
    }

    func testRateSamplerNeverComparesAcrossPlaybackSessionsOrEpisodes() {
        var sampler = PlaybackRateSampler()
        let firstEpisode = PlaybackRateSampleIdentity(
            sessionID: 1,
            episodeID: "episode-1",
            engineID: "sample-buffer-1"
        )
        XCTAssertEqual(
            sampler.sample(identity: firstEpisode, wallTime: 10, mediaTime: 1.34),
            .firstSample
        )
        if case let .measured(_, _, rate) = sampler.sample(
            identity: firstEpisode,
            wallTime: 11,
            mediaTime: 4.34
        ) {
            XCTAssertEqual(rate, 3.0, accuracy: 0.0001)
        } else {
            XCTFail("Expected a 3x measurement within one playback timeline")
        }

        let nextEpisode = PlaybackRateSampleIdentity(
            sessionID: 2,
            episodeID: "episode-2",
            engineID: "sample-buffer-2"
        )
        XCTAssertEqual(
            sampler.sample(identity: nextEpisode, wallTime: 12, mediaTime: 1.77),
            .firstSample
        )
        if case let .measured(_, _, rate) = sampler.sample(
            identity: nextEpisode,
            wallTime: 13,
            mediaTime: 4.77
        ) {
            XCTAssertEqual(rate, 3.0, accuracy: 0.0001)
        } else {
            XCTFail("Expected a fresh 3x measurement after the episode switch")
        }
    }

    func testRateSamplerRecognizesTimelineRebuildAndStartsFreshBaseline() {
        var sampler = PlaybackRateSampler()
        let identity = PlaybackRateSampleIdentity(
            sessionID: 7,
            episodeID: "episode-7",
            engineID: "sample-buffer-7"
        )
        XCTAssertEqual(
            sampler.sample(identity: identity, wallTime: 20, mediaTime: 8.42),
            .firstSample
        )
        if case .timelineReset = sampler.sample(identity: identity, wallTime: 21, mediaTime: 1.34) {
            // A backwards jump is a timeline rebuild, not a negative playback rate.
        } else {
            XCTFail("Expected a timeline reset after a backward position jump")
        }
        if case let .measured(_, _, rate) = sampler.sample(
            identity: identity,
            wallTime: 22,
            mediaTime: 4.34
        ) {
            XCTAssertEqual(rate, 3.0, accuracy: 0.0001)
        } else {
            XCTFail("Expected sampling to resume from the reset baseline")
        }
    }

    func testInvalidPTSIsRejected() {
        var buffer = PlaybackPTSReorderBuffer<String>()
        XCTAssertThrowsError(try buffer.insert("invalid", presentationTime: .invalid)) {
            XCTAssertEqual($0 as? PlaybackSchedulingError, .invalidTimestamp)
        }
    }

    func testDisplaySchedulerSelectsLatestDueDecodedFrameAndDefersFutureFrames() throws {
        var buffer = PlaybackPTSReorderBuffer<String>(capacity: 8)
        try buffer.insert("frame-0", presentationTime: time(0, scale: 60_000))
        try buffer.insert("frame-1", presentationTime: time(500, scale: 60_000))
        try buffer.insert("frame-2", presentationTime: time(1_000, scale: 60_000))
        try buffer.insert("frame-3", presentationTime: time(1_500, scale: 60_000))

        let ordered = buffer.removeReady(through: time(1_500, scale: 60_000))
        let selection = PlaybackDisplayScheduler(refreshRate: 60).select(
            from: ordered,
            mediaClock: time(0, scale: 60_000)
        )

        XCTAssertEqual(selection.selected?.payload, "frame-2")
        XCTAssertEqual(selection.skippedDecodedFrameCount, 2)
        XCTAssertEqual(selection.deferredFrames.map(\.payload), ["frame-3"])
    }

    func testDisplaySchedulerUsesMeasuredRefreshRateInsteadOfMaximumRate() throws {
        var buffer = PlaybackPTSReorderBuffer<String>(capacity: 8)
        try buffer.insert("frame-1", presentationTime: time(1_000, scale: 60_000))
        try buffer.insert("frame-2", presentationTime: time(2_000, scale: 60_000))
        try buffer.insert("frame-3", presentationTime: time(3_000, scale: 60_000))
        let ordered = buffer.removeReady(through: time(3_000, scale: 60_000))
        let scheduler = PlaybackDisplayScheduler(refreshRate: 120)

        let measured60 = scheduler.select(
            from: ordered, mediaClock: time(0, scale: 60_000),
            playbackRate: 1.0, refreshRate: 60
        )
        XCTAssertEqual(measured60.selected?.payload, "frame-1")

        let measured120 = scheduler.select(
            from: ordered, mediaClock: time(0, scale: 60_000),
            playbackRate: 1.0, refreshRate: 120
        )
        XCTAssertNil(measured120.selected)
        XCTAssertEqual(measured120.deferredFrames.map(\.payload), ["frame-1", "frame-2", "frame-3"])
    }

    func testDisplaySchedulerDefersFramesBeyondCurrentVSyncWindow() throws {
        var buffer = PlaybackPTSReorderBuffer<String>(capacity: 4)
        try buffer.insert("future", presentationTime: time(2_000, scale: 60_000))
        let ordered = buffer.removeReady(through: time(2_000, scale: 60_000))

        let selection = PlaybackDisplayScheduler().select(
            from: ordered,
            mediaClock: time(0, scale: 60_000)
        )
        XCTAssertNil(selection.selected)
        XCTAssertEqual(selection.skippedDecodedFrameCount, 0)
        XCTAssertEqual(selection.deferredFrames.map(\.payload), ["future"])
    }

    func testBufferingWatchdogHasIndependentConfigurableTimeout() {
        XCTAssertFalse(PlaybackBufferingWatchdogPolicy.shouldFailBuffering(
            elapsed: 3.1, timeout: 18, userPaused: false, seeking: false,
            requestedRate: 1, playbackExpected: true, endOfFile: false
        ))
        XCTAssertTrue(PlaybackBufferingWatchdogPolicy.shouldFailBuffering(
            elapsed: 18, timeout: 18, userPaused: false, seeking: false,
            requestedRate: 1, playbackExpected: true, endOfFile: false
        ))
        XCTAssertFalse(PlaybackBufferingWatchdogPolicy.shouldFailBuffering(
            elapsed: 25, timeout: 18, userPaused: true, seeking: false,
            requestedRate: 1, playbackExpected: true, endOfFile: false
        ))
        XCTAssertFalse(PlaybackBufferingWatchdogPolicy.shouldFailBuffering(
            elapsed: 25, timeout: 18, userPaused: false, seeking: true,
            requestedRate: 1, playbackExpected: true, endOfFile: false
        ))
    }

    func testDisplaySchedulerScalesMediaHorizonWithPlaybackRate() throws {
        var buffer = PlaybackPTSReorderBuffer<String>(capacity: 8)
        try buffer.insert("half", presentationTime: time(500, scale: 60_000))
        try buffer.insert("one", presentationTime: time(1_000, scale: 60_000))
        try buffer.insert("three", presentationTime: time(3_000, scale: 60_000))
        try buffer.insert("five", presentationTime: time(5_000, scale: 60_000))
        try buffer.insert("future", presentationTime: time(6_000, scale: 60_000))
        let ordered = buffer.removeReady(through: time(6_000, scale: 60_000))
        let scheduler = PlaybackDisplayScheduler(refreshRate: 60)

        XCTAssertEqual(scheduler.select(from: ordered, mediaClock: time(0), playbackRate: 0.5).selected?.payload, "half")
        XCTAssertEqual(scheduler.select(from: ordered, mediaClock: time(0), playbackRate: 1.0).selected?.payload, "one")
        XCTAssertEqual(scheduler.select(from: ordered, mediaClock: time(0), playbackRate: 3.0).selected?.payload, "three")
        XCTAssertEqual(scheduler.select(from: ordered, mediaClock: time(0), playbackRate: 5.0).selected?.payload, "five")
    }

    func testAutomaticRoutingUsesCustomCoreOnlyForEligibleProgressiveMP4() {
        XCTAssertEqual(
            PlaybackEngineRouter.route(contentType: .progressiveMP4, customEngineEligible: true),
            PlaybackEngineRouteDecision(engine: .beixiaoguoPlaybackCore)
        )
        XCTAssertEqual(
            PlaybackEngineRouter.route(contentType: .hls),
            PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .hlsRequiresAVPlayer)
        )
        XCTAssertEqual(
            PlaybackEngineRouter.route(contentType: .airPlayVideo),
            PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .airPlayVideoRequiresAVPlayer)
        )
        XCTAssertEqual(
            PlaybackEngineRouter.route(contentType: .unsupported),
            PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .unsupportedContainer)
        )
    }

    func testAutomaticPolicyDefaultsToAVPlayerUntilCustomEngineIsReady() {
        XCTAssertEqual(
            PlaybackEngineRouter.route(contentType: .progressiveMP4),
            PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .customEngineUnavailable)
        )
    }

    func testAVPlayerOnlyPolicyOverridesProgressiveMP4Routing() {
        XCTAssertEqual(
            PlaybackEngineRouter.route(contentType: .progressiveMP4, policy: .avPlayerOnly),
            PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .userSelectedAVPlayer)
        )
    }

    func testCustomEngineFailureFallsBackToAVPlayerWithReason() {
        XCTAssertEqual(
            PlaybackEngineRouter.route(
                contentType: .progressiveMP4,
                failureReason: .customEngineInitializationFailed
            ),
            PlaybackEngineRouteDecision(
                engine: .avPlayer,
                fallbackReason: .customEngineInitializationFailed
            )
        )
    }

    func testPictureInPictureUsesAVPlayerCompatibilityFallback() {
        XCTAssertEqual(
            PlaybackEngineRouter.route(
                contentType: .progressiveMP4,
                customEngineEligible: true,
                failureReason: .pictureInPictureRequiresAVPlayer
            ),
            PlaybackEngineRouteDecision(
                engine: .avPlayer,
                fallbackReason: .pictureInPictureRequiresAVPlayer
            )
        )
    }

    func testCustomEngineEligibilityCanDeclineBeforeActivation() {
        XCTAssertEqual(
            PlaybackEngineRouter.route(contentType: .progressiveMP4, customEngineEligible: false),
            PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .customEngineUnavailable)
        )
    }

    func testAVPlayerAdapterProvidesSharedPlaybackClockState() {
        let player = AVPlayer()
        let clock = AVPlayerMediaClock(player: player)
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.rate, 0)
    }

    func testSampleBufferSynchronizerAdapterStartsPaused() {
        let synchronizer = AVSampleBufferRenderSynchronizer()
        let clock = RenderSynchronizerMediaClock(synchronizer: synchronizer)
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.rate, 0)
    }

    func testSampleBufferRenderersShareOneSynchronizer() {
        let clock = SampleBufferPlaybackClock()
        let video = SampleBufferVideoRenderer(synchronizer: clock.synchronizer)
        let attached = clock.synchronizer.renderers
        XCTAssertTrue(attached.contains { ($0 as AnyObject) === clock.audioRenderer })
        XCTAssertTrue(attached.contains { ($0 as AnyObject) === video.displayLayer })
        XCTAssertTrue(video.synchronizer === clock.synchronizer)
        XCTAssertNotNil(clock.timebase)
        // addRenderer registers the layer under synchronizer ownership; the
        // synchronizer need not expose a manually assigned layer controlTimebase.
    }

    private func eosReadiness(
        videoSamplesSubmitted: Bool = true,
        videoDecoderDrained: Bool = true,
        decodedVideoQueueDrained: Bool = true,
        finalVideoFrameEnqueued: Bool = true,
        audioSamplesSubmitted: Bool = true,
        mediaClockReachedEnd: Bool = true,
        playbackClockAdvancing: Bool = true
    ) -> PlaybackEndOfStreamReadiness {
        PlaybackEndOfStreamReadiness(
            videoSamplesSubmitted: videoSamplesSubmitted,
            videoDecoderDrained: videoDecoderDrained,
            decodedVideoQueueDrained: decodedVideoQueueDrained,
            finalVideoFrameEnqueued: finalVideoFrameEnqueued,
            audioSamplesSubmitted: audioSamplesSubmitted,
            mediaClockReachedEnd: mediaClockReachedEnd,
            playbackClockAdvancing: playbackClockAdvancing
        )
    }

    func testEndOfStreamRequiresEveryIndependentDrainAndClockCondition() {
        var gate = PlaybackEndOfStreamGate()
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(videoSamplesSubmitted: false)))
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(videoDecoderDrained: false)))
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(decodedVideoQueueDrained: false)))
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(finalVideoFrameEnqueued: false)))
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(audioSamplesSubmitted: false)))
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(mediaClockReachedEnd: false)))
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(playbackClockAdvancing: false)))
        XCTAssertTrue(gate.shouldEmit(for: eosReadiness()))
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness()), "EOS must be emitted only once per timeline")
        XCTAssertTrue(gate.didEmit)
    }

    func testEndOfStreamGateResetsAfterSeekAndWaitsForResumeAtPausedTail() {
        var gate = PlaybackEndOfStreamGate()
        XCTAssertFalse(gate.shouldEmit(for: eosReadiness(playbackClockAdvancing: false)))
        XCTAssertTrue(gate.shouldEmit(for: eosReadiness()))
        gate.reset()
        XCTAssertFalse(gate.didEmit)
        XCTAssertTrue(gate.shouldEmit(for: eosReadiness()))
    }

    func testPausedFirstFrameThenResumeStartsClockExactlyOnce() {
        var state = PlaybackClockStartState(initiallyPaused: true)
        XCTAssertEqual(state.firstFrameEnqueued(), .none)
        XCTAssertTrue(state.hasEnqueuedFirstFrame)
        XCTAssertFalse(state.isClockStarted)
        XCTAssertEqual(state.resume(), .start)
        state.markClockStarted()
        XCTAssertEqual(state.resume(), .resume)
        XCTAssertEqual(state.firstFrameEnqueued(), .none)
    }

    func testResumeBeforeFirstFrameWaitsForEnqueue() {
        var state = PlaybackClockStartState(initiallyPaused: true)
        XCTAssertEqual(state.resume(), .none)
        XCTAssertEqual(state.firstFrameEnqueued(), .start)
        state.markClockStarted()
        XCTAssertTrue(state.isClockStarted)
        XCTAssertFalse(state.isUserPaused)
    }

    func testNormalStartPauseResumeStateTransitions() {
        var state = PlaybackClockStartState()
        XCTAssertEqual(state.firstFrameEnqueued(), .start)
        state.markClockStarted()
        state.pause()
        XCTAssertEqual(state.resume(), .resume)
        XCTAssertTrue(state.isClockStarted)
    }

    func testDecodeAheadMedianIgnoresVFRShortOutlier() {
        let durations = [
            CMTime(value: 33, timescale: 1_000),
            CMTime(value: 33, timescale: 1_000),
            CMTime(value: 1, timescale: 1_000),
            CMTime(value: 34, timescale: 1_000),
            CMTime(value: 33, timescale: 1_000)
        ]
        let median = PlaybackDecodeAheadPolicy.medianPositiveFrameInterval(durations)
        XCTAssertEqual(median?.value, 33)
        XCTAssertEqual(median?.timescale, 1_000)
    }

    func testDecodeAheadWallClockTargetScalesAcrossSupportedRates() {
        for rate: Float in [0.5, 1.0, 2.0, 3.0, 4.0, 5.0] {
            let lead = PlaybackDecodeAheadPolicy.mediaLead(wallClockSeconds: 0.34, playbackRate: rate)
            XCTAssertNotNil(lead)
            XCTAssertEqual(CMTimeGetSeconds(lead!), 0.34 * Double(rate), accuracy: 0.0001)
        }
    }

    func testAdaptiveQueueCapacityHonorsReorderMemoryAndHardBounds() {
        let capacity = PlaybackDecodeAheadPolicy.recommendedQueueCapacity(
            requestedMinimum: 12,
            reorderDepth: 6,
            decoderInFlightLimit: 4,
            safetyMargin: 2,
            nominalFrameInterval: CMTime(value: 1, timescale: 30),
            targetWallClockSeconds: 0.34,
            maximumPlaybackRate: 5.0,
            bytesPerFrame: 3 * 1024 * 1024,
            memoryBudgetBytes: 256 * 1024 * 1024
        )
        XCTAssertEqual(capacity, 63)
        XCTAssertLessThanOrEqual(capacity ?? 65, 64)

        let tooSmallMemory = PlaybackDecodeAheadPolicy.recommendedQueueCapacity(
            requestedMinimum: 12,
            reorderDepth: 12,
            decoderInFlightLimit: 4,
            safetyMargin: 2,
            nominalFrameInterval: CMTime(value: 1, timescale: 30),
            targetWallClockSeconds: 0.34,
            maximumPlaybackRate: 5.0,
            bytesPerFrame: 8 * 1024 * 1024,
            memoryBudgetBytes: 32 * 1024 * 1024
        )
        XCTAssertNil(tooSmallMemory)
    }


    func testFullAudioFlushRunsOnSharedClock() async {
        let clock = SampleBufferPlaybackClock()
        await clock.flushAudio()
        XCTAssertEqual(clock.rate, 0)
        XCTAssertFalse(clock.audioRendererStatusDescription.isEmpty)
    }

    func testAutomaticAudioFlushNotificationFallsBackToSharedClockTime() {
        let clock = SampleBufferPlaybackClock()
        let expected = CMTime(value: 12_345, timescale: 1_000)
        clock.pause(at: expected)
        let expectation = expectation(description: "automatic audio flush fallback time")
        clock.onAutomaticAudioFlush = { actual in
            XCTAssertEqual(CMTimeCompare(actual, expected), 0)
            expectation.fulfill()
        }
        NotificationCenter.default.post(
            name: .AVSampleBufferAudioRendererWasFlushedAutomatically,
            object: clock.audioRenderer
        )
        wait(for: [expectation], timeout: 1.0)
    }

    func testAutomaticAudioFlushNotificationIsSerializedAndUsesItsFlushTime() {
        let clock = SampleBufferPlaybackClock()
        let expectation = expectation(description: "automatic audio flush callback")
        let expected = CMTime(value: 3_600, timescale: 1_000)
        clock.onAutomaticAudioFlush = { actual in
            XCTAssertEqual(CMTimeCompare(actual, expected), 0)
            expectation.fulfill()
        }
        NotificationCenter.default.post(
            name: .AVSampleBufferAudioRendererWasFlushedAutomatically,
            object: clock.audioRenderer,
            userInfo: [AVSampleBufferAudioRendererFlushTimeKey: NSValue(time: expected)]
        )
        wait(for: [expectation], timeout: 1.0)
    }


    func testStandbyTransitionPolicyNeverStartsPlaybackAndBlocksPiPBackgroundAndMemoryPressure() {
        let foreground = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: true,
            isBackgrounded: false,
            isPiPActive: false
        )
        XCTAssertFalse(foreground.playWhenReady)
        XCTAssertTrue(foreground.attachStandbyLayer)
        XCTAssertTrue(foreground.prerenderFirstFrame)

        let pip = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: true,
            isBackgrounded: false,
            isPiPActive: true
        )
        XCTAssertFalse(pip.playWhenReady)
        XCTAssertFalse(pip.attachStandbyLayer)
        XCTAssertFalse(pip.prerenderFirstFrame)

        let background = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: true,
            isBackgrounded: true,
            isPiPActive: false
        )
        XCTAssertFalse(background.attachStandbyLayer)
        XCTAssertFalse(background.prerenderFirstFrame)

        let memoryPressure = StandbyTransitionPolicy.plan(
            prerenderFirstFrame: true,
            isBackgrounded: false,
            isPiPActive: false,
            isMemoryWarning: true
        )
        XCTAssertFalse(memoryPressure.attachStandbyLayer)
        XCTAssertFalse(memoryPressure.prerenderFirstFrame)
    }
}
