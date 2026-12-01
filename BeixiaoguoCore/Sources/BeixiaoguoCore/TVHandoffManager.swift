import Foundation
import Network
import Combine

public struct TVDevice: Identifiable {
    public let id: String
    public let deviceID: String
    public let displayName: String
    public let detail: String
    fileprivate let endpoint: NWEndpoint
}

@MainActor
public final class TVHandoffManager: ObservableObject {
    @Published public private(set) var devices: [TVDevice] = []
    @Published public private(set) var isSearching = false
    @Published public private(set) var errorMessage: String?
    private var browser: NWBrowser?

    public init() {}

    public func startDiscovery() {
        stopDiscovery()
        devices = []
        errorMessage = nil
        isSearching = true
        let browser = NWBrowser(for: .bonjour(type: "_hongguotv._tcp.", domain: nil), using: .tcp)
        self.browser = browser

        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready: self?.isSearching = true
                case .failed(let error):
                    self?.errorMessage = "无法搜索电视：\(error.localizedDescription)"
                    self?.isSearching = false
                case .cancelled: self?.isSearching = false
                default: break
                }
            }
        }

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { result -> TVDevice? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                let deviceID = Self.txtValue(result, key: "deviceid")
                let label = Self.txtValue(result, key: "label")
                let manufacturer = Self.txtValue(result, key: "manufacturer")
                let model = Self.txtValue(result, key: "model")
                let code = Self.txtValue(result, key: "code")
                let stableID = deviceID.isEmpty ? name : deviceID
                let detail = [manufacturer, model, code.isEmpty ? "" : "编号 \(code)"]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                return TVDevice(id: stableID, deviceID: stableID,
                                displayName: label.isEmpty ? name : label,
                                detail: detail, endpoint: result.endpoint)
            }
            Task { @MainActor in
                self?.devices = found.sorted {
                    $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                }
                self?.isSearching = false
            }
        }
        browser.start(queue: DispatchQueue(label: "beixiaoguo.tv.discovery"))
    }

    public func stopDiscovery() {
        browser?.cancel()
        browser = nil
        isSearching = false
    }

    public func send(to device: TVDevice, seriesID: String, episode: Int, positionMs: Int64) async throws
        -> (accepted: Bool, message: String) {
        guard !seriesID.isEmpty, episode > 0 else {
            throw TVHandoffError(message: "剧集或集数信息无效", outcomeUnknown: false)
        }
        let transferID = UUID().uuidString
        let payload: [String: Any] = [
            "protocol": 1, "type": "play", "transferId": transferID,
            "targetDeviceId": device.deviceID, "seriesId": seriesID,
            "episode": episode, "positionMs": max(0, positionMs)
        ]
        var body = try JSONSerialization.data(withJSONObject: payload)
        body.append(0x0A)

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Bool, String), Error>) in
            let connection = NWConnection(to: device.endpoint, using: .tcp)
            let queue = DispatchQueue(label: "beixiaoguo.tv.transfer.\(transferID)")
            var requestSent = false
            var completed = false
            var responseBuffer = Data()

            func finish(_ result: Result<(Bool, String), Error>) {
                guard !completed else { return }
                completed = true
                connection.cancel()
                switch result {
                case .success(let value): continuation.resume(returning: value)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }

            func receiveLine() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, isComplete, error in
                    if let data { responseBuffer.append(data) }
                    if responseBuffer.count > 8192 {
                        finish(.failure(TVHandoffError(message: "电视返回的数据过长，交接结果未知", outcomeUnknown: true)))
                        return
                    }
                    if let newline = responseBuffer.firstIndex(of: 0x0A) {
                        do {
                            guard let reply = try JSONSerialization.jsonObject(with: Data(responseBuffer[..<newline])) as? [String: Any] else {
                                throw TVHandoffError(message: "电视返回的数据格式无效，交接结果未知", outcomeUnknown: true)
                            }
                            guard reply["transferId"] as? String == transferID else {
                                throw TVHandoffError(message: "电视返回的交接编号不匹配，交接结果未知", outcomeUnknown: true)
                            }
                            if let responder = reply["deviceId"] as? String,
                               !responder.isEmpty, responder != device.deviceID {
                                throw TVHandoffError(message: "响应来自另一台电视，交接结果未知", outcomeUnknown: true)
                            }
                            let accepted = reply["accepted"] as? Bool ?? false
                            let message = (reply["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                                ?? (accepted ? "电视已开始播放" : "电视无法播放该内容")
                            finish(.success((accepted, message)))
                        } catch { finish(.failure(error)) }
                        return
                    }
                    if let error {
                        finish(.failure(TVHandoffError(
                            message: requestSent ? "连接中断，电视是否开始播放暂时无法确认" : error.localizedDescription,
                            outcomeUnknown: requestSent)))
                    } else if isComplete {
                        finish(.failure(TVHandoffError(message: "电视没有返回完整交接结果", outcomeUnknown: requestSent)))
                    } else {
                        receiveLine()
                    }
                }
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: body, completion: .contentProcessed { error in
                        if let error {
                            finish(.failure(TVHandoffError(message: error.localizedDescription, outcomeUnknown: false)))
                        } else {
                            requestSent = true
                            receiveLine()
                        }
                    })
                case .failed(let error):
                    finish(.failure(TVHandoffError(
                        message: requestSent ? "发送后连接中断，播放结果未知" : "无法连接电视：\(error.localizedDescription)",
                        outcomeUnknown: requestSent)))
                default: break
                }
            }

            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 42) {
                finish(.failure(TVHandoffError(
                    message: requestSent ? "电视可能已经开始播放，但回执超时" : "连接电视超时",
                    outcomeUnknown: requestSent)))
            }
        }
    }

    private nonisolated static func txtValue(_ result: NWBrowser.Result, key: String) -> String {
        guard case let .bonjour(txtRecord) = result.metadata,
              case let .string(value)? = txtRecord.getEntry(for: key) else { return "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct TVHandoffError: Error, LocalizedError {
    public let message: String
    public let outcomeUnknown: Bool
    public init(message: String, outcomeUnknown: Bool) {
        self.message = message
        self.outcomeUnknown = outcomeUnknown
    }
    public var errorDescription: String? { message }
}
