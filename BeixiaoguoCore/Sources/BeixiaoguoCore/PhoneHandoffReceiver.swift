import Foundation
import Network
import Combine

/// Foreground-only receiver for the shared protocol-v1 playback handoff.
@MainActor
public final class PhoneHandoffReceiver: ObservableObject {
    public var onPlay: ((String, Int, Int64) -> Void)?
    public var onError: ((String) -> Void)?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "beixiaoguo.handoff.receiver")
    private let deviceID: String
    private let shortCode: String

    public init() {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: "beixiaoguo.handoff.deviceID"), !stored.isEmpty {
            deviceID = stored
        } else {
            let value = UUID().uuidString.lowercased()
            defaults.set(value, forKey: "beixiaoguo.handoff.deviceID")
            deviceID = value
        }
        if let stored = defaults.string(forKey: "beixiaoguo.handoff.shortCode"), stored.count == 4 {
            shortCode = stored
        } else {
            let value = String(Int.random(in: 1000...9999))
            defaults.set(value, forKey: "beixiaoguo.handoff.shortCode")
            shortCode = value
        }
    }

    public func start() {
        guard listener == nil else { return }
        do {
            let newListener = try NWListener(using: .tcp)
            let deviceModel = HandoffDeviceIdentity.currentModelName
            var txt = NWTXTRecord()
            txt["deviceid"] = deviceID
            txt["label"] = deviceModel
            txt["manufacturer"] = "Apple"
            txt["model"] = deviceModel
            txt["code"] = shortCode
            txt["protocol"] = "1"
            newListener.service = NWListener.Service(
                name: "Beixiaoguo-\(shortCode)",
                type: "_kaixinguo-handoff._tcp",
                domain: nil,
                txtRecord: txt
            )
            newListener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                Task { @MainActor in self?.receive(connection) }
            }
            newListener.stateUpdateHandler = { [weak self] state in
                if case .failed(let error) = state {
                    Task { @MainActor in
                        self?.listener?.cancel()
                        self?.listener = nil
                        self?.onError?(error.localizedDescription)
                    }
                }
            }
            listener = newListener
            newListener.start(queue: queue)
        } catch {
            onError?(error.localizedDescription)
        }
    }

    public func stop() { listener?.cancel(); listener = nil }

    private func receive(_ connection: NWConnection) {
        var buffer = Data()
        func readNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
                if let data { buffer.append(data) }
                guard buffer.count <= 8192 else {
                    self?.sendReply(connection, transferID: "", accepted: false, message: "接力请求超过大小限制")
                    return
                }
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newline])
                    Task { @MainActor in
                        guard let self, let request = self.parse(line) else {
                            self?.sendReply(connection, transferID: "", accepted: false, message: "接力请求格式无效或协议不兼容")
                            return
                        }
                        self.sendReply(connection, transferID: request.transferID, accepted: true, message: "已接收，正在加载剧集")
                        self.onPlay?(request.seriesID, request.episode, request.positionMs)
                    }
                    return
                }
                if error != nil || isComplete { connection.cancel() } else { readNext() }
            }
        }
        readNext()
    }

    private func parse(_ data: Data) -> (transferID: String, seriesID: String, episode: Int, positionMs: Int64)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["protocol"] as? Int == 1, object["type"] as? String == "play",
              let transferID = object["transferId"] as? String, (1...64).contains(transferID.count),
              let target = object["targetDeviceId"] as? String, target == deviceID,
              let seriesID = object["seriesId"] as? String, !seriesID.isEmpty, seriesID.count <= 256,
              let episode = object["episode"] as? Int, (1...100_000).contains(episode),
              let positionNumber = object["positionMs"] as? NSNumber else { return nil }
        let position = positionNumber.int64Value
        guard (0...86_400_000).contains(position) else { return nil }
        return (transferID, seriesID, episode, position)
    }

    private func sendReply(_ connection: NWConnection, transferID: String, accepted: Bool, message: String) {
        let value: [String: Any] = ["protocol": 1, "transferId": transferID, "accepted": accepted,
                                    "message": message, "deviceId": deviceID]
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { connection.cancel(); return }
        var line = data
        line.append(0x0A)
        connection.send(content: line, completion: .contentProcessed { _ in connection.cancel() })
    }
}
