import CoreMedia
import XCTest
@testable import BeixiaoguoPlaybackCore

final class MP4AACAudioPlaybackPipelineTests: XCTestCase {
    private func time(_ value: Int64, scale: Int32 = 1_000) -> CMTime {
        CMTime(value: value, timescale: scale)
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
                wallClockSeconds: 0.34,
                playbackRate: rate
            )
            XCTAssertNotNil(lead)
            XCTAssertEqual(
                CMTimeGetSeconds(lead!),
                0.34 * Double(rate),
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
