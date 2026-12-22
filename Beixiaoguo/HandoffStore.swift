import Combine
import Foundation
import BeixiaoguoCore

@MainActor
final class HandoffStore: ObservableObject {
    static let receiveEnabledKey = "beixiaoguo.handoff.receiveEnabled"

    @Published private(set) var receiveEnabled: Bool
    let receiver: PhoneHandoffReceiver

    init() {
        receiveEnabled = UserDefaults.standard.bool(forKey: Self.receiveEnabledKey)
        receiver = PhoneHandoffReceiver()
    }

    func setReceiveEnabled(_ enabled: Bool, source: String) {
        guard receiveEnabled != enabled else { return }
        UserDefaults.standard.set(enabled, forKey: Self.receiveEnabledKey)
        receiveEnabled = enabled
        receiver.recordToggleSet(enabled: enabled, source: source)
    }
}
