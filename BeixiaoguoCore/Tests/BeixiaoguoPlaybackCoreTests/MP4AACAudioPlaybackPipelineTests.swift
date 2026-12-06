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
}
