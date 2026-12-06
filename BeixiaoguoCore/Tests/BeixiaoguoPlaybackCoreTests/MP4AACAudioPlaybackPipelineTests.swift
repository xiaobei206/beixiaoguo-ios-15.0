import CoreMedia
import XCTest
@testable import BeixiaoguoPlaybackCore

final class MP4AACAudioPlaybackPipelineTests: XCTestCase {
    private func time(_ value: Int64, scale: Int32 = 1_000) -> CMTime {
        CMTime(value: value, timescale: scale)
    }

    private func indexedSample(
        index: Int,
        presentationTime: CMTime,
        isInPresentationRange: Bool
    ) -> MP4IndexedSample {
        MP4IndexedSample(
            index: index,
            offset: Int64(index * 4),
            size: 4,
            decodeTime: presentationTime,
            presentationTime: presentationTime,
            duration: time(1_024, scale: 48_000),
            isSyncSample: true,
            isInPresentationRange: isInPresentationRange
        )
    }

    func testAudioQueuePolicyLimitsSamplesToQuarterSecondLead() {
        let mediaTime = time(1_000)
        let lead = time(250)

        XCTAssertTrue(MP4AACAudioQueuePolicy.isWithinLead(
            samplePresentationTime: time(1_250),
            mediaTime: mediaTime,
            maximumLead: lead
        ))
        XCTAssertFalse(MP4AACAudioQueuePolicy.isWithinLead(
            samplePresentationTime: time(1_251),
            mediaTime: mediaTime,
            maximumLead: lead
        ))
        XCTAssertTrue(MP4AACAudioQueuePolicy.isWithinLead(
            samplePresentationTime: time(900),
            mediaTime: mediaTime,
            maximumLead: lead
        ))
    }

    func testAudioQueuePolicyRejectsInvalidTimesAndLead() {
        XCTAssertFalse(MP4AACAudioQueuePolicy.isWithinLead(
            samplePresentationTime: .invalid,
            mediaTime: time(0),
            maximumLead: time(250)
        ))
        XCTAssertFalse(MP4AACAudioQueuePolicy.isWithinLead(
            samplePresentationTime: time(1),
            mediaTime: .invalid,
            maximumLead: time(250)
        ))
        XCTAssertFalse(MP4AACAudioQueuePolicy.isWithinLead(
            samplePresentationTime: time(1),
            mediaTime: time(0),
            maximumLead: .zero
        ))
    }
    func testInitialAudioLeadScalesWithWallClockAndPlaybackRate() {
        for rate: Float in [0.5, 1.0, 2.0, 3.0, 4.0, 5.0] {
            let lead = MP4AACAudioQueuePolicy.mediaLead(
                wallClockSeconds: 0.5,
                playbackRate: rate
            )
            XCTAssertNotNil(lead)
            XCTAssertEqual(
                CMTimeGetSeconds(lead!),
                0.5 * Double(rate),
                accuracy: 0.0001
            )
        }
    }

    func testMediaLeadRejectsInvalidWallClockAndPlaybackRates() {
        XCTAssertNil(MP4AACAudioQueuePolicy.mediaLead(wallClockSeconds: 0, playbackRate: 1))
        XCTAssertNil(MP4AACAudioQueuePolicy.mediaLead(wallClockSeconds: .infinity, playbackRate: 1))
        XCTAssertNil(MP4AACAudioQueuePolicy.mediaLead(wallClockSeconds: 0.34, playbackRate: 0.49))
        XCTAssertNil(MP4AACAudioQueuePolicy.mediaLead(wallClockSeconds: 0.34, playbackRate: 5.01))
        XCTAssertNil(MP4AACAudioQueuePolicy.mediaLead(wallClockSeconds: .nan, playbackRate: 1))
    }

    func testStartupPrimeLeadIsCappedAtQuarterSecondEvenAtHighRates() {
        for rate: Float in [0.5, 1.0, 2.0, 3.0, 4.0, 5.0] {
            let rateScaledLead = MP4AACAudioQueuePolicy.mediaLead(
                wallClockSeconds: 0.5,
                playbackRate: rate
            )!
            let primeLead = MP4AACAudioQueuePolicy.initialPrimeLead(for: rateScaledLead)!
            XCTAssertLessThanOrEqual(CMTimeGetSeconds(primeLead), 0.25)
            XCTAssertEqual(CMTimeGetSeconds(primeLead), 0.25, accuracy: 0.0001)
        }
    }

    func testPausedRendererBackpressureReleasesPrimingOnlyAfterEarlierAudioWasSubmitted() {
        XCTAssertFalse(MP4AACAudioQueuePolicy.shouldReleaseStartupOnBackpressure(
            playbackRate: 0,
            submittedSampleCount: 0
        ))
        XCTAssertTrue(MP4AACAudioQueuePolicy.shouldReleaseStartupOnBackpressure(
            playbackRate: 0,
            submittedSampleCount: 44
        ))
        XCTAssertFalse(MP4AACAudioQueuePolicy.shouldReleaseStartupOnBackpressure(
            playbackRate: 3,
            submittedSampleCount: 44
        ))
    }

    func testRendererBackpressureCanReleaseStartupAfterAnySubmittedAACSample() {
        let origin = time(0)
        let lead = time(500)
        XCTAssertFalse(MP4AACAudioQueuePolicy.shouldMarkPrimed(
            sampleEnd: time(20),
            initialMediaTime: origin,
            primeLead: lead,
            submittedSampleCount: 1,
            rendererReadyForMoreAudioData: true
        ))
        XCTAssertTrue(MP4AACAudioQueuePolicy.shouldMarkPrimed(
            sampleEnd: time(20),
            initialMediaTime: origin,
            primeLead: lead,
            submittedSampleCount: 1,
            rendererReadyForMoreAudioData: false
        ))
        XCTAssertFalse(MP4AACAudioQueuePolicy.shouldMarkPrimed(
            sampleEnd: time(500),
            initialMediaTime: origin,
            primeLead: lead,
            submittedSampleCount: 0,
            rendererReadyForMoreAudioData: false
        ))
        XCTAssertTrue(MP4AACAudioQueuePolicy.shouldMarkPrimed(
            sampleEnd: time(500),
            initialMediaTime: origin,
            primeLead: lead,
            submittedSampleCount: 10,
            rendererReadyForMoreAudioData: true
        ))
    }

    func testInitialAudioTimeSkipsNegativeEditListPrerollSamples() throws {
        let samples = [
            indexedSample(index: 0, presentationTime: time(-1_000), isInPresentationRange: false),
            indexedSample(index: 1, presentationTime: time(-500), isInPresentationRange: false),
            indexedSample(index: 2, presentationTime: time(0), isInPresentationRange: true),
            indexedSample(index: 3, presentationTime: time(100), isInPresentationRange: true)
        ]
        let start = try XCTUnwrap(MP4AACAudioQueuePolicy.firstPresentablePresentationTime(in: samples, startingAt: 0))
        XCTAssertEqual(CMTimeCompare(start, time(0)), 0)
        let afterSeek = try XCTUnwrap(MP4AACAudioQueuePolicy.firstPresentablePresentationTime(in: samples, startingAt: 3))
        XCTAssertEqual(CMTimeCompare(afterSeek, time(100)), 0)
        XCTAssertNil(MP4AACAudioQueuePolicy.firstPresentablePresentationTime(in: samples, startingAt: 4))
    }

    func testPausedClockCanPrimeOnlyTheInitialBoundedAudioWindow() {
        let origin = time(10_000)
        let lead = time(1_020)
        XCTAssertTrue(MP4AACAudioQueuePolicy.canPrimeWhilePaused(
            samplePresentationTime: time(11_020),
            initialMediaTime: origin,
            maximumLead: lead,
            alreadyPrimed: false
        ))
        XCTAssertFalse(MP4AACAudioQueuePolicy.canPrimeWhilePaused(
            samplePresentationTime: time(11_021),
            initialMediaTime: origin,
            maximumLead: lead,
            alreadyPrimed: false
        ))
        XCTAssertFalse(MP4AACAudioQueuePolicy.canPrimeWhilePaused(
            samplePresentationTime: time(10_100),
            initialMediaTime: origin,
            maximumLead: lead,
            alreadyPrimed: true
        ))
    }

}
