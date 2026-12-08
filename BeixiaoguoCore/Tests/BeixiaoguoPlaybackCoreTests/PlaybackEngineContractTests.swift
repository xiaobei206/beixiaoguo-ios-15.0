import AVFoundation
import CoreMedia
import XCTest
@testable import BeixiaoguoPlaybackCore

final class PlaybackEngineContractTests: XCTestCase {
    func testAVPlayerEngineExposesItsOwnPlayerAndSharedMediaClock() {
        let player = AVPlayer()
        let engine = AVPlayerEngine(player: player)

        XCTAssertTrue(engine.player === player)
        XCTAssertEqual(engine.kind, .avPlayer)
        XCTAssertEqual(engine.mediaClock.rate, 0)
        XCTAssertTrue(engine.mediaClock.isPaused)
    }

    func testAVPlayerEngineRejectsOutOfRangePlaybackRates() {
        let engine = AVPlayerEngine(player: AVPlayer())

        XCTAssertThrowsError(try engine.setRate(0.25))
        XCTAssertThrowsError(try engine.setRate(5.5))
        XCTAssertThrowsError(try engine.setRate(.nan))
    }

    func testSampleBufferSynchronizerDoesNotDelayRequestedStartRate() {
        let clock = SampleBufferPlaybackClock()
        XCTAssertFalse(clock.synchronizer.delaysRateChangeUntilHasSufficientMediaData)
    }

    func testCustomMP4SeekOutcomeDistinguishesSupersededFromEngineFailure() {
        XCTAssertEqual(
            CustomMP4SeekOutcome.resolve(succeeded: true, isStopped: false, isLatest: true),
            .completed
        )
        XCTAssertEqual(
            CustomMP4SeekOutcome.resolve(succeeded: false, isStopped: false, isLatest: false),
            .superseded
        )
        XCTAssertEqual(
            CustomMP4SeekOutcome.resolve(succeeded: false, isStopped: false, isLatest: true),
            .failed
        )
        XCTAssertEqual(
            CustomMP4SeekOutcome.resolve(succeeded: false, isStopped: true, isLatest: false),
            .failed
        )
    }

    func testEngineKindsRemainExplicitAndStable() {
        XCTAssertEqual(PlaybackEngineKind.avPlayer.rawValue, "avPlayer")
        XCTAssertEqual(PlaybackEngineKind.beixiaoguoPlaybackCore.rawValue, "beixiaoguoPlaybackCore")
    }
}
