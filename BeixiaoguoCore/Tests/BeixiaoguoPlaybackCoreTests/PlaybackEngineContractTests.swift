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

    func testEngineKindsRemainExplicitAndStable() {
        XCTAssertEqual(PlaybackEngineKind.avPlayer.rawValue, "avPlayer")
        XCTAssertEqual(PlaybackEngineKind.beixiaoguoPlaybackCore.rawValue, "beixiaoguoPlaybackCore")
    }
}
