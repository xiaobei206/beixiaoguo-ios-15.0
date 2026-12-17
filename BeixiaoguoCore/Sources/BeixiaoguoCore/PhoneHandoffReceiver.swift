import Foundation
import Network
import Combine

/// Foreground-only receiver for the shared protocol-v1 playback handoff.
@MainActor
public final class PhoneHandoffReceiver: ObservableObject {
    public var onPlay: ((String, Int, Int64) async -> (Bool, String))?
    public var onError: ((String) -> Void)?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "beixiaoguo.handoff.receiver")
    private let deviceID: String
    private let shortCode: String
    private var handledTransfers: [String: Date] = [:]
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private let maxConcurrentConnections = 8
    private let maxHandledTransfers = 128
    private let transferTTL: TimeInterval = 5 * 60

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
                Task { @MainActor [weak self] in
                    guard let self, self.listener != nil else {
                        connection.cancel()
                        return
                    }
                    guard self.activeConnections.count < self.maxConcurrentConnections else {
                        connection.cancel()
                        return
                    }
                    self.activeConnections[ObjectIdentifier(connection)] = connection
                    connection.start(queue: .main)
                    self.receive(connection)
                }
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

    public func stop() {
        listener?.cancel()
        listener = nil
        let connections = Array(activeConnections.values)
        activeConnections.removeAll()
        for connection in connections { connection.cancel() }
    }

    private func claimTransfer(_ transferID: String) -> Bool {
        let now = Date()
        handledTransfers = handledTransfers.filter { now.timeIntervalSince($0.value) <= transferTTL }
        if handledTransfers[transferID] != nil { return true }
        handledTransfers[transferID] = now
        if handledTransfers.count > maxHandledTransfers {
            let sorted = handledTransfers.sorted { $0.value < $1.value }
            for (key, _) in sorted.prefix(handledTransfers.count - maxHandledTransfers) {
                handledTransfers.removeValue(forKey: key)
            }
        }
        return false
    }

    private func receive(_ connection: NWConnection) {
        let connectionKey = ObjectIdentifier(connection)
        var buffer = Data()
        var finished = false
        var timeoutTask: Task<Void, Never>?

        func finishAndReply(transferID: String, accepted: Bool, message: String) {
            guard !finished else { return }
            finished = true
            timeoutTask?.cancel()
            activeConnections.removeValue(forKey: connectionKey)
            sendReply(connection, transferID: transferID, accepted: accepted, message: message)
        }

        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled, !finished else { return }
            finished = true
            self.activeConnections.removeValue(forKey: connectionKey)
            connection.cancel()
        }

        func readNext() {
            guard !finished else { return }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
                Task { @MainActor [weak self] in
                    guard let self, !finished else { return }
                    if let data { buffer.append(data) }
                    guard buffer.count <= 8192 else {
                        finishAndReply(transferID: "", accepted: false, message: "接力请求超过大小限制")
                        return
                    }
                    if let newline = buffer.firstIndex(of: 0x0A) {
                        let line = Data(buffer[..<newline])
                        guard let request = self.parse(line) else {
                            finishAndReply(transferID: "", accepted: false, message: "接力请求格式无效或协议不兼容")
                            return
                        }
                        let duplicate = self.claimTransfer(request.transferID)
                        if duplicate {
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: true,
                                message: "接力请求已接收（重复请求未重复启动）"
                            )
                            return
                        }
                        guard let handler = self.onPlay else {
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: false,
                                message: "本机接力接收端尚未就绪"
                            )
                            return
                        }
                        timeoutTask?.cancel()
                        timeoutTask = Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 25_000_000_000)
                            guard let self, !Task.isCancelled, !finished else { return }
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: false,
                                message: "本机加载接力剧集超时"
                            )
                        }
                        Task { @MainActor [weak self] in
                            let (accepted, message) = await handler(
                                request.seriesID,
                                request.episode,
                                request.positionMs
                            )
                            guard let self, !finished else { return }
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: accepted,
                                message: message
                            )
                        }
                        return
                    }
                    if error != nil || isComplete {
                        finished = true
                        timeoutTask?.cancel()
                        self.activeConnections.removeValue(forKey: connectionKey)
                        connection.cancel()
                    } else {
                        readNext()
                    }
                }
            }
        }
        readNext()
    }

    private func parse(_ data: Data) -> (transferID: String, seriesID: String, episode: Int, positionMs: Int64)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["protocol"] as? Int == 1, object["type"] as? String == "play",
              let transferID = object["transferId"] as? String, (1...80).contains(transferID.count),
              let target = object["targetDeviceId"] as? String, target == deviceID,
              let seriesID = object["seriesId"] as? String, !seriesID.isEmpty, seriesID.count <= 256,
              let episode = object["episode"] as? Int, (1...100_000).contains(episode),
              let positionNumber = object["positionMs"] as? NSNumber else { return nil }
        let position = positionNumber.int64Value
        guard (0...(7 * 24 * 60 * 60 * 1000)).contains(position) else { return nil }
        return (transferID, seriesID, episode, position)
    }

    private func sendReply(_ connection: NWConnection, transferID: String, accepted: Bool, message: String) {
        let value: [String: Any] = ["protocol": 1, "type": "play_ack", "transferId": transferID, "accepted": accepted,
                                    "message": message, "deviceId": deviceID]
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { connection.cancel(); return }
        var line = data
        line.append(0x0A)
        connection.send(content: line, completion: .contentProcessed { _ in connection.cancel() })
    }
}
