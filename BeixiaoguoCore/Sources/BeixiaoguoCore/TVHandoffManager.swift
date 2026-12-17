import Foundation
import Network
import Combine

public struct TVDevice: Identifiable {
    public let id: String
    public let deviceID: String
    public let displayName: String
    public let detail: String
    public let deviceType: String
    fileprivate let endpoint: NWEndpoint
}

private final class TVHandoffCancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancellation: (() -> Void)?
    private var cancelled = false

    func set(_ action: @escaping () -> Void) {
        lock.lock()
        let shouldRun = cancelled
        if !cancelled { cancellation = action }
        lock.unlock()
        if shouldRun { action() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let action = cancellation
        cancellation = nil
        lock.unlock()
        action?()
    }
}

@MainActor
public final class TVHandoffManager: ObservableObject {
    @Published public private(set) var devices: [TVDevice] = []
    @Published public private(set) var isSearching = false
    @Published public private(set) var errorMessage: String?
    private var browsers: [NWBrowser] = []
    private var discoveryResults: [String: [TVDevice]] = [:]
    private var failedServiceTypes: Set<String> = []

    public init() {}

    public func startDiscovery() {
        stopDiscovery()
        devices = []
        errorMessage = nil
        failedServiceTypes.removeAll()
        isSearching = true
        let serviceTypes = [("_hongguotv._tcp.", "tv"), ("_kaixinguo-handoff._tcp.", "phone")]
        for (serviceType, deviceType) in serviceTypes {
            let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: .tcp)
            browsers.append(browser)
            browser.stateUpdateHandler = { [weak self, weak browser] state in
                Task { @MainActor in
                    guard let self, let browser, self.browsers.contains(where: { $0 === browser }) else { return }
                    switch state {
                    case .ready:
                        self.failedServiceTypes.remove(deviceType)
                        self.isSearching = true
                    case .waiting(let error):
                        if self.devices.isEmpty && self.failedServiceTypes.count < serviceTypes.count {
                            self.errorMessage = "局域网设备发现正在等待网络或本地网络权限：\(error.localizedDescription)"
                        }
                    case .failed(let error):
                        self.failedServiceTypes.insert(deviceType)
                        if self.failedServiceTypes.count >= serviceTypes.count && self.devices.isEmpty {
                            self.errorMessage = "无法搜索接力设备：\(error.localizedDescription)"
                        }
                    case .cancelled: break
                    default: break
                    }
                }
            }
            browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
                let found = results.compactMap { result -> TVDevice? in
                    guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                    let deviceID = Self.txtValue(result, key: "deviceid")
                    let label = Self.txtValue(result, key: "label")
                    let manufacturer = Self.txtValue(result, key: "manufacturer")
                    let model = Self.txtValue(result, key: "model")
                    let code = Self.txtValue(result, key: "code")
                    let stableID = deviceID.isEmpty ? name : deviceID
                    let isPhone = deviceType == "phone"
                    let localDeviceID = UserDefaults.standard.string(forKey: "beixiaoguo.handoff.deviceID")?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if isPhone && !localDeviceID.isEmpty && stableID == localDeviceID { return nil }
                    let displayName = HandoffDeviceIdentity.relayDisplayName(
                        label: label, manufacturer: manufacturer, model: model,
                        isPhone: isPhone, serviceName: name
                    )
                    let detail = HandoffDeviceIdentity.relayDetail(
                        displayName: displayName, manufacturer: manufacturer, model: model,
                        shortCode: code, isPhone: isPhone
                    )
                    return TVDevice(id: deviceType + ":" + stableID, deviceID: stableID,
                                    displayName: displayName, detail: detail,
                                    deviceType: deviceType, endpoint: result.endpoint)
                }
                Task { @MainActor in
                    guard let self, let browser, self.browsers.contains(where: { $0 === browser }) else { return }
                    self.discoveryResults[deviceType] = found
                    if !found.isEmpty {
                        self.failedServiceTypes.remove(deviceType)
                        self.errorMessage = nil
                    }
                    var byID: [String: TVDevice] = [:]
                    for item in self.discoveryResults.values.flatMap({ $0 }) { byID[item.id] = item }
                    self.devices = byID.values.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
                    if !self.devices.isEmpty {
                        self.isSearching = false
                    } else if self.failedServiceTypes.count >= serviceTypes.count {
                        self.isSearching = false
                    }
                }
            }
            browser.start(queue: DispatchQueue(label: "beixiaoguo.handoff.discovery.\(deviceType)"))
        }
    }
    public func stopDiscovery() {
        let oldBrowsers = browsers
        browsers.removeAll()
        discoveryResults.removeAll()
        failedServiceTypes.removeAll()
        oldBrowsers.forEach { browser in
            browser.stateUpdateHandler = nil
            browser.browseResultsChangedHandler = nil
            browser.cancel()
        }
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

        let connection = NWConnection(to: device.endpoint, using: .tcp)
        let queue = DispatchQueue(label: "beixiaoguo.tv.transfer.\(transferID)")
        let cancellationBox = TVHandoffCancellationBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Bool, String), Error>) in
                var requestSent = false
                var connected = false
                var sendStarted = false
                var completed = false
                var waitingErrorDescription: String?
                var responseBuffer = Data()
                var connectTimeoutItem: DispatchWorkItem?
                var replyTimeoutItem: DispatchWorkItem?

                func finish(_ result: Result<(Bool, String), Error>) {
                    guard !completed else { return }
                    completed = true
                    connectTimeoutItem?.cancel()
                    replyTimeoutItem?.cancel()
                    connectTimeoutItem = nil
                    replyTimeoutItem = nil
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    switch result {
                    case .success(let value):
                        continuation.resume(returning: value)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }

                func receiveLine() {
                    guard !completed else { return }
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
                            } catch {
                                finish(.failure(error))
                            }
                            return
                        }
                        if let error {
                            finish(.failure(TVHandoffError(
                                message: requestSent ? "连接中断，电视是否开始播放暂时无法确认" : error.localizedDescription,
                                outcomeUnknown: requestSent
                            )))
                        } else if isComplete {
                            finish(.failure(TVHandoffError(
                                message: "电视没有返回完整交接结果",
                                outcomeUnknown: requestSent
                            )))
                        } else {
                            receiveLine()
                        }
                    }
                }

                cancellationBox.set {
                    queue.async {
                        finish(.failure(CancellationError()))
                    }
                }

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connected = true
                        guard !sendStarted, !completed else { return }
                        sendStarted = true
                        connection.send(content: body, completion: .contentProcessed { error in
                            if let error {
                                finish(.failure(TVHandoffError(
                                    message: error.localizedDescription,
                                    outcomeUnknown: false
                                )))
                                return
                            }
                            requestSent = true
                            let timeout = DispatchWorkItem {
                                finish(.failure(TVHandoffError(
                                    message: "电视可能已经开始播放，但回执超时",
                                    outcomeUnknown: true
                                )))
                            }
                            replyTimeoutItem = timeout
                            queue.asyncAfter(deadline: .now() + 42, execute: timeout)
                            receiveLine()
                        })
                    case .waiting(let error):
                        // Bonjour endpoint resolution may briefly enter waiting before it is reachable.
                        // Keep the bounded connect timeout alive instead of failing immediately.
                        waitingErrorDescription = error.localizedDescription
                    case .failed(let error):
                        finish(.failure(TVHandoffError(
                            message: requestSent ? "发送后连接中断，播放结果未知" : "无法连接电视：\(error.localizedDescription)",
                            outcomeUnknown: requestSent
                        )))
                    case .cancelled:
                        finish(.failure(CancellationError()))
                    default:
                        break
                    }
                }

                connection.start(queue: queue)
                let connectTimeout = DispatchWorkItem {
                    guard !completed, !connected else { return }
                    let detail = waitingErrorDescription.map {
                        "连接电视超时（9 秒；网络等待原因：\($0)）"
                    } ?? "连接电视超时（9 秒）"
                    finish(.failure(TVHandoffError(message: detail, outcomeUnknown: requestSent)))
                }
                connectTimeoutItem = connectTimeout
                queue.asyncAfter(deadline: .now() + 9, execute: connectTimeout)
            }
        } onCancel: {
            cancellationBox.cancel()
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
