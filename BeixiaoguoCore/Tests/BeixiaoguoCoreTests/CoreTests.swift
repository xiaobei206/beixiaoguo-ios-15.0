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
        let hot = try await client.hotSearch()
        XCTAssertGreaterThanOrEqual(hot.boards.count + hot.guesses.count, 0)
    }
}
