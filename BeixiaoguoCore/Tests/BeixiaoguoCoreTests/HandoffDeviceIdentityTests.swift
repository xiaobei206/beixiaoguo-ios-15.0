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
}
