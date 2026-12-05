import XCTest
import Openhongguo
@testable import BeixiaoguoCore

final class CoreTests: XCTestCase {
    func testDecodeHexKey() throws {
        let key = try decodeHexKey("00112233445566778899aabbccddeeff")
        XCTAssertEqual(key.count, 16)
        XCTAssertEqual(key.first, 0x00)
        XCTAssertEqual(key.last, 0xff)
    }

    func testDecodeHexKeyRejectsMalformedInput() {
        XCTAssertThrowsError(try decodeHexKey("xyz"))
        XCTAssertThrowsError(try decodeHexKey("0011"))
    }

    func testSelectPreferredStreamChoosesBestProgressiveStream() {
        let low = Openhongguo.Stream(definition: "480p", bitrate: 500_000,
                                     url: "https://cdn.example/low.mp4")
        let high = Openhongguo.Stream(definition: "1080p", bitrate: 2_000_000,
                                      url: "https://cdn.example/high.mp4")
        let dash = Openhongguo.Stream(definition: "4K", bitrate: 8_000_000,
                                      url: "https://cdn.example/manifest.mpd", dash: true)
        XCTAssertEqual(selectPreferredStream([low, high, dash])?.definition, "1080p")
    }

    func testPreferredDefinitionIsHonoured() {
        let low = Openhongguo.Stream(definition: "480p", url: "https://cdn.example/low.mp4")
        let high = Openhongguo.Stream(definition: "1080p", url: "https://cdn.example/high.mp4")
        XCTAssertEqual(selectPreferredStream([low, high], preferredDefinition: "480p")?.definition, "480p")
    }
}

final class StreamCacheProgressTests: XCTestCase {
    func testCacheProgressDistinguishesPartialFromCompleteBody() {
        let partial = StreamCacheProgress(
            cachedBytes: 32 * 1024 * 1024,
            totalBytes: 80 * 1024 * 1024,
            targetBytes: 32 * 1024 * 1024
        )
        XCTAssertFalse(partial.isComplete)
        XCTAssertEqual(partial.fraction, 1.0, accuracy: 0.0001)

        let complete = StreamCacheProgress(
            cachedBytes: 12 * 1024 * 1024,
            totalBytes: 12 * 1024 * 1024,
            targetBytes: 32 * 1024 * 1024
        )
        XCTAssertTrue(complete.isComplete)
        XCTAssertEqual(complete.fraction, 1.0, accuracy: 0.0001)
    }

    func testCacheProgressClampsInvalidByteCounts() {
        let progress = StreamCacheProgress(cachedBytes: -1, totalBytes: 10, targetBytes: 20)
        XCTAssertEqual(progress.cachedBytes, 0)
        XCTAssertEqual(progress.targetBytes, 10)
        XCTAssertFalse(progress.isComplete)
    }
}

final class PlaybackLabConfigTests: XCTestCase {
    func testLegacyPlaybackLabSettingsDefaultBodyPrefetchToEnabled() throws {
        let json = """
        {
          "profile": "balanced",
          "prewarmEnabled": true,
          "delaySeconds": 3,
          "resourceDepth": 2,
          "ramLimitMiB": 128,
          "prefetchLimitMiB": 32
        }
        """
        let config = try JSONDecoder().decode(PlaybackLabConfig.self, from: Data(json.utf8))
        XCTAssertTrue(config.prewarmEnabled)
        XCTAssertTrue(config.mediaPrefetchEnabled)
        XCTAssertEqual(config.prefetchLimitMiB, 32)
    }

    func testBodyPrefetchSwitchRoundTrips() throws {
        var config = PlaybackLabConfig.preset(.balanced)
        config.mediaPrefetchEnabled = false
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(PlaybackLabConfig.self, from: data)
        XCTAssertFalse(decoded.mediaPrefetchEnabled)
    }
}

final class AnonymousSDKSmokeTests: XCTestCase {
    func testAnonymousDiscoveryAgainstRealServiceWhenEnabled() async throws {
        guard ProcessInfo.processInfo.environment["OPENHONGGUO_ONLINE_TESTS"] == "1" else {
            throw XCTSkip("Set OPENHONGGUO_ONLINE_TESTS=1 to call the real anonymous SDK service.")
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("beixiaoguo-sdk-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = try OpenhongguoClient.create(profile: folder.appendingPathComponent("anonymous.json"))
        let page = try await client.discover()
        XCTAssertFalse(page.items.isEmpty, "Anonymous SDK discovery returned no items.")
        // Anonymous deployments may legitimately omit either ranking or
        // search suggestions. The smoke test verifies the endpoint succeeds
        // and the SDK decodes its response; empty optional sections are valid.
        _ = try await client.hotSearch()
    }
}


final class PlayerManagerDoubleSpeedTests: XCTestCase {
    func testTemporaryHoldRestoresSelectedFiveTimesSpeed() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)
            manager.beginHold()
            XCTAssertEqual(manager.doubleSpeedState, .held)
            XCTAssertEqual(manager.speed, 2.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
            manager.endHold(direction: .none)
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
        }
    }
    func testUpLocksAndDownUnlocksWhilePreservingBaseSpeed() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)

            manager.beginHold()
            manager.endHold(direction: .down)
            XCTAssertEqual(manager.doubleSpeedState, .off, "Down must not lock an initially-unlocked hold.")
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)

            manager.beginHold()
            manager.endHold(direction: .up)
            XCTAssertEqual(manager.doubleSpeedState, .locked)
            XCTAssertEqual(manager.speed, 2.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)

            manager.beginHold()
            manager.endHold(direction: .none)
            XCTAssertEqual(manager.doubleSpeedState, .locked)
            manager.beginHold()
            manager.endHold(direction: .up)
            XCTAssertEqual(manager.doubleSpeedState, .locked)
            XCTAssertEqual(manager.speed, 2.0, accuracy: 0.001)

            manager.beginHold()
            manager.endHold(direction: .down)
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
        }
    }
    func testManualSpeedSelectionClearsLock() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)
            manager.beginHold()
            manager.endHold(direction: .up)
            manager.selectSpeed(3.0)
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 3.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 3.0, accuracy: 0.001)
        }
    }
    func testDismissRestoresBaseSpeedAndClearsLock() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)
            manager.beginHold()
            manager.endHold(direction: .up)
            manager.dismiss()
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
        }
    }
}
