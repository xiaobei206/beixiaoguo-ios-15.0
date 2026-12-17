import XCTest
@testable import BeixiaoguoCore

final class HandoffDeviceIdentityTests: XCTestCase {
    func testMapsCommonAppleHardwareIdentifiers() {
        XCTAssertEqual(HandoffDeviceIdentity.modelName(for: "iPhone12,1"), "iPhone 11")
        XCTAssertEqual(HandoffDeviceIdentity.modelName(for: "iPhone14,3"), "iPhone 13 Pro Max")
        XCTAssertEqual(HandoffDeviceIdentity.modelName(for: "iPhone18,2"), "iPhone 17 Pro Max")
    }

    func testMapsLegacyRedmiCodesAndKeepsTheExistingShortCode() {
        XCTAssertEqual(
            HandoffDeviceIdentity.relayDisplayName(label: "开心果 Android", manufacturer: "Xiaomi", model: "22041211AC", isPhone: true, serviceName: "legacy"),
            "Redmi K50"
        )
        XCTAssertEqual(
            HandoffDeviceIdentity.relayDisplayName(label: "贝小果 Android", manufacturer: "Xiaomi", model: "24127RK2CC", isPhone: true, serviceName: "legacy"),
            "REDMI K80 Pro ALSC"
        )
        XCTAssertEqual(
            HandoffDeviceIdentity.relayDetail(displayName: "Redmi K50", manufacturer: "Xiaomi", model: "Redmi K50", shortCode: "a21521", isPhone: true),
            "编号 a21521"
        )
    }

    func testUnifiedHandoffV1DeviceInfoAndPlaybackAcknowledgements() throws {
        let probe = try XCTUnwrap(HandoffProtocolV1.encodeLine([
            "protocol": 1, "type": "device_info", "transferId": "probe-1"
        ]))
        XCTAssertEqual(HandoffProtocolV1.parseDeviceInfoRequest(Data(probe.dropLast())), "probe-1")

        let infoLine = try XCTUnwrap(HandoffProtocolV1.encodeDeviceInfoAck(
            transferID: "probe-1",
            deviceID: "ios-uuid-1",
            shortCode: "1234",
            displayName: "iPhone 13 Pro",
            manufacturer: "Apple",
            model: "iPhone14,2",
            deviceType: "phone",
            appVersion: "1.0.76"
        ))
        let infoObject = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(infoLine.dropLast())) as? [String: Any])
        let info = try XCTUnwrap(HandoffProtocolV1.parseDeviceInfoAck(infoObject, expectedTransferID: "probe-1"))
        XCTAssertEqual(info.deviceID, "ios-uuid-1")
        XCTAssertEqual(info.displayName, "iPhone 13 Pro")
        XCTAssertEqual(info.model, "iPhone14,2")
        XCTAssertTrue(info.capabilities.contains("play_ack_v2"))

        let play = try XCTUnwrap(HandoffProtocolV1.encodeLine([
            "protocol": 1,
            "type": "play",
            "transferId": "transfer-1",
            "targetDeviceId": "ios-uuid-1",
            "seriesId": "series-1",
            "seriesTitle": "测试短剧",
            "episode": 3,
            "positionMs": 83_000,
            "senderName": "客厅电视",
            "senderDeviceId": "tv-1",
            "senderDeviceType": "tv",
            "senderPlatform": "android"
        ]))
        let parsed = try XCTUnwrap(HandoffProtocolV1.parsePlayRequest(Data(play.dropLast()), expectedDeviceID: "ios-uuid-1"))
        XCTAssertEqual(parsed.seriesTitle, "测试短剧")
        XCTAssertEqual(parsed.senderName, "客厅电视")
        XCTAssertEqual(parsed.senderDeviceID, "tv-1")
        XCTAssertEqual(parsed.senderDeviceType, "tv")
        XCTAssertEqual(parsed.positionMs, 83_000)

        let badPosition = HandoffProtocolV1.encodeLine([
            "protocol": 1, "type": "play", "transferId": "transfer-2",
            "targetDeviceId": "ios-uuid-1", "seriesId": "series-1",
            "episode": 3, "positionMs": HandoffProtocolV1.maxPositionMs + 1
        ])!
        XCTAssertNil(HandoffProtocolV1.parsePlayRequest(Data(badPosition.dropLast()), expectedDeviceID: "ios-uuid-1"))
        let duplicate = [
            "protocol": 1, "type": "play_ack", "transferId": "transfer-1",
            "accepted": true, "state": "duplicate", "deviceId": "tv-1"
        ] as [String: Any]
        XCTAssertFalse(try XCTUnwrap(HandoffProtocolV1.parsePlayAck(duplicate, expectedTransferID: "transfer-1", expectedDeviceID: "tv-1")).accepted)
    }

}
