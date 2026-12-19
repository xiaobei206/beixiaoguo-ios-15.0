import Foundation
import Network
import Combine

public struct TVDevice: Identifiable {
    public let id: String
    public let deviceID: String
    public let displayName: String
    public let detail: String
    public let deviceType: String
    public let manufacturer: String
    public let model: String
    public let shortCode: String
    public let serviceName: String
    public let platform: String
    public let appName: String
    public let appVersion: String
    public let infoHydrated: Bool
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
    public var onDiagnostic: ((DiagnosticLevel, String, String) -> Void)?
    private var browsers: [NWBrowser] = []
    private var discoveryResults: [String: [TVDevice]] = [:]
    private var failedServiceTypes: Set<String> = []
    private var pendingHydration: Set<String> = []
    private var discoveryGeneration: UInt64 = 0

    public init() {}

    public func startDiscovery() {
        stopDiscovery()
        devices = []
        errorMessage = nil
        failedServiceTypes.removeAll()
        isSearching = true
        let serviceTypes = [("_hongguotv._tcp", "tv"), ("_kaixinguo-handoff._tcp", "phone")]
        onDiagnostic?(.info, "HANDOFF_BROWSE_START", "types=_hongguotv._tcp,_kaixinguo-handoff._tcp \(DiagnosticDeviceProfile.probeNetworkProfile().summary)")
        for (serviceType, deviceType) in serviceTypes {
            let params = NWParameters.tcp
            params.includePeerToPeer = false
            let browser = NWBrowser(
                for: .bonjourWithTXTRecord(type: serviceType, domain: nil),
                using: params
            )
            browsers.append(browser)
            browser.stateUpdateHandler = { [weak self, weak browser] state in
                Task { @MainActor in
                    guard let self, let browser, self.browsers.contains(where: { $0 === browser }) else { return }
                    self.onDiagnostic?(.info, "HANDOFF_BROWSE_STATE", "type=\(deviceType) state=\(String(describing: state))")
                    switch state {
                    case .ready:
                        self.failedServiceTypes.remove(deviceType)
                        if self.errorMessage?.contains("正在等待网络或本地网络权限") == true {
                            self.errorMessage = nil
                        }
                        self.isSearching = self.devices.isEmpty
                    case .waiting(let error):
                        if self.devices.isEmpty && self.failedServiceTypes.count < serviceTypes.count {
                            self.errorMessage = "局域网设备发现正在等待网络或本地网络权限：\(error.localizedDescription)"
                        }
                    case .failed(let error):
                        self.failedServiceTypes.insert(deviceType)
                        if self.failedServiceTypes.count >= serviceTypes.count && self.devices.isEmpty {
                            self.errorMessage = "无法搜索接力设备：\(error.localizedDescription)"
                            self.isSearching = false
                        }
                    case .cancelled: break
                    default: break
                    }
                }
            }
            browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
                let rawMetadata = results.compactMap { result -> String? in
                    guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                    let metaSummary: String
                    if case let .bonjour(txt) = result.metadata {
                        let pairs = txt.dictionary.sorted { $0.key < $1.key }
                            .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
                        metaSummary = "bonjour{\(pairs)}"
                    } else {
                        metaSummary = "none"
                    }
                    return "type=\(deviceType) service=\(name) meta=\(metaSummary)"
                }
                let found = results.compactMap { result -> TVDevice? in
                    guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                    let deviceID = Self.txtValue(result, key: "deviceid")
                    let label = Self.txtValue(result, key: "label")
                    let manufacturer = Self.txtValue(result, key: "manufacturer")
                    let model = Self.txtValue(result, key: "model")
                    let code = Self.txtValue(result, key: "code")
                    let platform = Self.txtValue(result, key: "platform")
                    let appName = Self.txtValue(result, key: "app")
                    let appVersion = Self.txtValue(result, key: "version")
                    let reportedType = Self.txtValue(result, key: "devicetype").lowercased()
                    let resolvedType = deviceType == "tv" ? "tv" : (reportedType == "tablet" ? "tablet" : "phone")
                    let stableID = deviceID.isEmpty ? name : deviceID
                    let isPhone = resolvedType != "tv"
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
                    let infoHydrated = !deviceID.isEmpty && !label.isEmpty && !model.isEmpty && !code.isEmpty
                    return TVDevice(
                        id: resolvedType + ":" + stableID,
                        deviceID: stableID,
                        displayName: displayName,
                        detail: detail,
                        deviceType: resolvedType,
                        manufacturer: manufacturer,
                        model: model,
                        shortCode: code,
                        serviceName: name,
                        platform: platform,
                        appName: appName,
                        appVersion: appVersion,
                        infoHydrated: infoHydrated,
                        endpoint: result.endpoint
                    )
                }
                Task { @MainActor in
                    guard let self, let browser, self.browsers.contains(where: { $0 === browser }) else { return }
                    for line in rawMetadata { self.onDiagnostic?(.debug, "HANDOFF_BROWSE_ITEM", line) }
                    let localDeviceID = UserDefaults.standard.string(forKey: "beixiaoguo.handoff.deviceID")?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let previousByService = Dictionary(
                        (self.discoveryResults[deviceType] ?? []).map { ($0.serviceName, $0) },
                        uniquingKeysWith: { _, newest in newest }
                    )
                    let merged = found.compactMap { item -> TVDevice? in
                        guard !item.infoHydrated,
                              let cached = previousByService[item.serviceName],
                              cached.infoHydrated else { return item }
                        if cached.deviceType != "tv",
                           !localDeviceID.isEmpty,
                           cached.deviceID == localDeviceID {
                            return nil
                        }
                        return TVDevice(
                            id: cached.id,
                            deviceID: cached.deviceID,
                            displayName: cached.displayName,
                            detail: cached.detail,
                            deviceType: cached.deviceType,
                            manufacturer: cached.manufacturer,
                            model: cached.model,
                            shortCode: cached.shortCode,
                            serviceName: item.serviceName,
                            platform: cached.platform,
                            appName: cached.appName,
                            appVersion: cached.appVersion,
                            infoHydrated: true,
                            endpoint: item.endpoint
                        )
                    }
                    self.discoveryResults[deviceType] = merged
                    if !merged.isEmpty {
                        self.failedServiceTypes.remove(deviceType)
                        self.errorMessage = nil
                    }
                    self.rebuildDevices()
                    for item in merged where !item.infoHydrated {
                        self.hydrateDeviceInfo(item)
                    }
                }
            }
            browser.start(queue: DispatchQueue(label: "beixiaoguo.handoff.discovery.\(deviceType)"))
        }
    }
    public func stopDiscovery() {
        onDiagnostic?(.debug, "HANDOFF_BROWSE_STOP", "generation=\(discoveryGeneration) browsers=\(browsers.count)")
        discoveryGeneration &+= 1
        pendingHydration.removeAll()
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
    public func send(
        to device: TVDevice,
        seriesID: String,
        episode: Int,
        positionMs: Int64,
        seriesTitle: String = ""
    ) async throws -> (accepted: Bool, message: String) {
        guard !seriesID.isEmpty, episode > 0 else {
            onDiagnostic?(.error, "HANDOFF_SEND_FAIL", "reason=invalid_series_or_episode episode=\(episode)")
            throw TVHandoffError(message: "剧集或集数信息无效", outcomeUnknown: false)
        }
        onDiagnostic?(.info, "HANDOFF_SEND_START", "endpoint=\(String(describing: device.endpoint)) target=\(device.deviceID) name=\(device.displayName) seriesID=\(seriesID) episode=\(episode) positionMs=\(positionMs)")

        let probeID = UUID().uuidString
        var targetDeviceID = device.deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        var targetDisplayName = device.displayName
        var identityNegotiated = false
        let probeLine = HandoffProtocolV1.encodeLine([
            "protocol": HandoffProtocolV1.version,
            "type": "device_info",
            "transferId": probeID
        ])!
        do {
            let reply = try await Self.requestJSONLine(to: device.endpoint, body: probeLine, timeout: 3.5)
            if let info = HandoffProtocolV1.parseDeviceInfoAck(
                reply,
                expectedTransferID: probeID,
                fallbackDeviceType: device.deviceType
            ) {
                onDiagnostic?(.info, "HANDOFF_SEND_PROBE_OK", "endpoint=\(String(describing: device.endpoint)) deviceID=\(info.deviceID) model=\(info.model) code=\(info.shortCode) type=\(info.deviceType)")
                targetDeviceID = info.deviceID
                if !info.displayName.isEmpty { targetDisplayName = info.displayName }
                identityNegotiated = !info.deviceID.isEmpty
            } else {
                onDiagnostic?(.warn, "HANDOFF_SEND_PROBE_FAIL", "endpoint=\(String(describing: device.endpoint)) error=invalid_device_info_ack reply=\(reply)")
            }
        } catch {
            onDiagnostic?(.warn, "HANDOFF_SEND_PROBE_FAIL", "endpoint=\(String(describing: device.endpoint)) error=\(error.localizedDescription)")
            // Preserve v1 interoperability with known peers that predate device_info.
            // If Bonjour had no stable ID, fail before sending any playback command.
            if targetDeviceID.isEmpty || targetDeviceID == device.serviceName {
                throw TVHandoffError(
                    message: "无法读取目标设备身份；尚未发送播放任务",
                    outcomeUnknown: false
                )
            }
        }
        guard !targetDeviceID.isEmpty, targetDeviceID != device.serviceName else {
            onDiagnostic?(.error, "HANDOFF_SEND_FAIL", "reason=unverified_target_id target=\(device.deviceID) service=\(device.serviceName)")
            throw TVHandoffError(message: "目标设备没有可验证的设备编号；尚未发送播放任务", outcomeUnknown: false)
        }

        let transferID = UUID().uuidString
        let localDeviceID = PhoneHandoffReceiver.stableDeviceID()
        let payload: [String: Any] = [
            "protocol": HandoffProtocolV1.version,
            "type": "play",
            "transferId": transferID,
            "targetDeviceId": targetDeviceID,
            "seriesId": seriesID,
            "seriesTitle": String(seriesTitle.prefix(120)),
            "episode": episode,
            "positionMs": max(0, min(HandoffProtocolV1.maxPositionMs, positionMs)),
            "senderName": HandoffDeviceIdentity.currentModelName,
            "senderDeviceId": localDeviceID,
            "senderDeviceType": HandoffDeviceIdentity.currentDeviceType,
            "senderPlatform": "ios"
        ]
        guard let body = HandoffProtocolV1.encodeLine(payload) else {
            throw TVHandoffError(message: "接力请求无法编码或超过大小限制", outcomeUnknown: false)
        }

        let transferParams = NWParameters.tcp
        transferParams.includePeerToPeer = false
        let connection = NWConnection(to: device.endpoint, using: transferParams)
        let queue = DispatchQueue(label: "beixiaoguo.tv.transfer.\(transferID)")
        let cancellationBox = TVHandoffCancellationBox()
        let requestedEndpoint = String(describing: device.endpoint)
        let emitDiagnostic: (DiagnosticLevel, String, String) -> Void = { [weak self] level, code, message in
            Task { @MainActor [weak self] in self?.onDiagnostic?(level, code, message) }
        }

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
                    connection.receive(minimumIncompleteLength: 1, maximumLength: HandoffProtocolV1.maxRequestBytes) { data, _, isComplete, error in
                        if let data { responseBuffer.append(data) }
                        if responseBuffer.count > HandoffProtocolV1.maxRequestBytes {
                            finish(.failure(TVHandoffError(message: "目标设备返回的数据过长，交接结果未知", outcomeUnknown: true)))
                            return
                        }
                        if let newline = responseBuffer.firstIndex(of: 0x0A) {
                            let line = Data(responseBuffer[..<newline])
                            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                                  let ack = HandoffProtocolV1.parsePlayAck(
                                    object,
                                    expectedTransferID: transferID,
                                    expectedDeviceID: targetDeviceID,
                                    requireDeviceIdentity: identityNegotiated
                                  ),
                                  (!identityNegotiated ||
                                    ((ack.seriesID.isEmpty || ack.seriesID == seriesID) &&
                                     (ack.episode == 0 || ack.episode == episode))) else {
                                finish(.failure(TVHandoffError(message: "目标设备回执编号或身份不匹配，交接结果未知", outcomeUnknown: true)))
                                return
                            }
                            let displayName = ack.displayName.isEmpty ? targetDisplayName : ack.displayName
                            let message = ack.message.isEmpty
                                ? (ack.accepted ? "\(displayName) 已确认开始播放" : "\(displayName) 无法播放该内容")
                                : ack.message
                            emitDiagnostic(ack.accepted ? .info : .warn, "HANDOFF_SEND_ACK", "accepted=\(ack.accepted) targetDeviceID=\(targetDeviceID) responder=\(displayName) seriesID=\(ack.seriesID) episode=\(ack.episode) message=\(message)")
                            finish(.success((ack.accepted, message)))
                            return
                        }
                        if let error {
                            finish(.failure(TVHandoffError(
                                message: requestSent ? "连接中断，目标设备是否开始播放暂时无法确认" : error.localizedDescription,
                                outcomeUnknown: requestSent
                            )))
                        } else if isComplete {
                            finish(.failure(TVHandoffError(
                                message: "目标设备没有返回完整交接结果",
                                outcomeUnknown: requestSent
                            )))
                        } else {
                            receiveLine()
                        }
                    }
                }

                cancellationBox.set {
                    queue.async { finish(.failure(CancellationError())) }
                }

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let resolved = String(describing: connection.currentPath?.remoteEndpoint)
                        emitDiagnostic(.info, "HANDOFF_SEND_CONN_READY", "endpoint=\(requestedEndpoint) resolved=\(resolved)")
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
                                    message: "目标设备可能已开始播放，但回执超时",
                                    outcomeUnknown: true
                                )))
                            }
                            replyTimeoutItem = timeout
                            queue.asyncAfter(deadline: .now() + 42, execute: timeout)
                            receiveLine()
                        })
                    case .waiting(let error):
                        waitingErrorDescription = error.localizedDescription
                        let resolved = String(describing: connection.currentPath?.remoteEndpoint)
                        emitDiagnostic(.debug, "HANDOFF_SEND_CONN_WAITING", "endpoint=\(requestedEndpoint) resolved=\(resolved) error=\(error.localizedDescription)")
                    case .failed(let error):
                        let resolved = String(describing: connection.currentPath?.remoteEndpoint)
                        emitDiagnostic(.error, "HANDOFF_SEND_CONN_FAILED", "endpoint=\(requestedEndpoint) resolved=\(resolved) error=\(error.localizedDescription) requestSent=\(requestSent)")
                        finish(.failure(TVHandoffError(
                            message: requestSent ? "发送后连接中断，播放结果未知" : "无法连接设备：\(error.localizedDescription)",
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
                        "连接接力设备超时（9 秒；网络等待原因：\($0)）"
                    } ?? "连接接力设备超时（9 秒）"
                    emitDiagnostic(.error, "HANDOFF_SEND_CONN_TIMEOUT", "endpoint=\(requestedEndpoint) detail=\(detail) requestSent=\(requestSent)")
                    finish(.failure(TVHandoffError(message: detail, outcomeUnknown: requestSent)))
                }
                connectTimeoutItem = connectTimeout
                queue.asyncAfter(deadline: .now() + 9, execute: connectTimeout)
            }
        } onCancel: {
            cancellationBox.cancel()
        }
    }

    private func rebuildDevices() {
        var byID: [String: TVDevice] = [:]
        for item in discoveryResults.values.flatMap({ $0 }) { byID[item.id] = item }
        devices = byID.values.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        if !devices.isEmpty { isSearching = false }
        else if failedServiceTypes.count >= 2 { isSearching = false }
    }

    private func hydrateDeviceInfo(_ device: TVDevice) {
        let expectedGeneration = discoveryGeneration
        let hydrationKey = "\(expectedGeneration):\(device.serviceName)"
        guard !device.serviceName.isEmpty, !pendingHydration.contains(hydrationKey) else { return }
        pendingHydration.insert(hydrationKey)
        let hydrationStarted = ProcessInfo.processInfo.systemUptime
        onDiagnostic?(.debug, "HANDOFF_HYDRATE_START", "service=\(device.serviceName) endpoint=\(String(describing: device.endpoint))")
        let probeID = UUID().uuidString
        let probeLine = HandoffProtocolV1.encodeLine([
            "protocol": HandoffProtocolV1.version,
            "type": "device_info",
            "transferId": probeID
        ])!
        Task { @MainActor [weak self] in
            defer { self?.pendingHydration.remove(hydrationKey) }
            guard let self, self.discoveryGeneration == expectedGeneration else { return }
            do {
                let reply = try await Self.requestJSONLine(to: device.endpoint, body: probeLine, timeout: 3.5)
                guard self.discoveryGeneration == expectedGeneration else { return }
                guard let info = HandoffProtocolV1.parseDeviceInfoAck(
                    reply,
                    expectedTransferID: probeID,
                    fallbackDeviceType: device.deviceType
                ) else {
                    self.onDiagnostic?(.warn, "HANDOFF_HYDRATE_FAIL", "service=\(device.serviceName) error=invalid_device_info_ack latencyMs=\(Int((ProcessInfo.processInfo.systemUptime - hydrationStarted) * 1000)) reply=\(reply)")
                    return
                }
                self.onDiagnostic?(.info, "HANDOFF_HYDRATE_OK", "service=\(device.serviceName) deviceID=\(info.deviceID) model=\(info.model) code=\(info.shortCode) type=\(info.deviceType) latencyMs=\(Int((ProcessInfo.processInfo.systemUptime - hydrationStarted) * 1000))")
                let isPhone = info.deviceType != "tv"
                let localDeviceID = UserDefaults.standard.string(forKey: "beixiaoguo.handoff.deviceID")?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if isPhone && !localDeviceID.isEmpty && info.deviceID == localDeviceID {
                    for key in Array(self.discoveryResults.keys) {
                        self.discoveryResults[key]?.removeAll { $0.serviceName == device.serviceName }
                    }
                    self.rebuildDevices()
                    return
                }
                let displayName = HandoffDeviceIdentity.relayDisplayName(
                    label: info.displayName,
                    manufacturer: info.manufacturer,
                    model: info.model,
                    isPhone: isPhone,
                    serviceName: device.serviceName
                )
                let detail = HandoffDeviceIdentity.relayDetail(
                    displayName: displayName,
                    manufacturer: info.manufacturer,
                    model: info.model,
                    shortCode: info.shortCode,
                    isPhone: isPhone
                )
                let hydrated = TVDevice(
                    id: info.deviceType + ":" + info.deviceID,
                    deviceID: info.deviceID,
                    displayName: displayName,
                    detail: detail,
                    deviceType: info.deviceType,
                    manufacturer: info.manufacturer,
                    model: info.model,
                    shortCode: info.shortCode,
                    serviceName: device.serviceName,
                    platform: info.platform,
                    appName: info.appName,
                    appVersion: info.appVersion,
                    infoHydrated: true,
                    endpoint: device.endpoint
                )
                guard self.discoveryGeneration == expectedGeneration else { return }
                let keys = Array(self.discoveryResults.keys)
                for key in keys {
                    self.discoveryResults[key] = self.discoveryResults[key]?.map {
                        $0.serviceName == device.serviceName ? hydrated : $0
                    }
                }
                self.rebuildDevices()
            } catch {
                self.onDiagnostic?(.warn, "HANDOFF_HYDRATE_FAIL", "service=\(device.serviceName) error=\(error.localizedDescription) latencyMs=\(Int((ProcessInfo.processInfo.systemUptime - hydrationStarted) * 1000))")
                // A probe is informational only. Leave the Bonjour identity visible for legacy v1 peers.
            }
        }
    }

    private nonisolated static func requestJSONLine(
        to endpoint: NWEndpoint,
        body: Data,
        timeout: TimeInterval
    ) async throws -> [String: Any] {
        let params = NWParameters.tcp
        params.includePeerToPeer = false
        let connection = NWConnection(to: endpoint, using: params)
        let queue = DispatchQueue(label: "beixiaoguo.handoff.probe")
        let cancellationBox = TVHandoffCancellationBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
                var buffer = Data()
                var completed = false
                var requestSent = false
                var didSend = false
                var waitingErrorDescription: String?
                var timeoutItem: DispatchWorkItem?

                func finish(_ result: Result<[String: Any], Error>) {
                    guard !completed else { return }
                    completed = true
                    timeoutItem?.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(with: result)
                }

                cancellationBox.set {
                    queue.async { finish(.failure(CancellationError())) }
                }

                func receiveLine() {
                    guard !completed else { return }
                    connection.receive(minimumIncompleteLength: 1, maximumLength: HandoffProtocolV1.maxRequestBytes) { data, _, isComplete, error in
                        if let data { buffer.append(data) }
                        if buffer.count > HandoffProtocolV1.maxRequestBytes {
                            finish(.failure(TVHandoffError(message: "设备信息回执超过大小限制", outcomeUnknown: requestSent)))
                            return
                        }
                        if let newline = buffer.firstIndex(of: 0x0A) {
                            let line = Data(buffer[..<newline])
                            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                                finish(.failure(TVHandoffError(message: "设备信息回执格式无效", outcomeUnknown: requestSent)))
                                return
                            }
                            finish(.success(object))
                        } else if let error {
                            finish(.failure(TVHandoffError(message: error.localizedDescription, outcomeUnknown: requestSent)))
                        } else if isComplete {
                            finish(.failure(TVHandoffError(message: "设备信息回执不完整", outcomeUnknown: requestSent)))
                        } else {
                            receiveLine()
                        }
                    }
                }

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        guard !didSend, !completed else { return }
                        didSend = true
                        requestSent = true
                        connection.send(content: body, completion: .contentProcessed { error in
                            if let error {
                                finish(.failure(TVHandoffError(message: error.localizedDescription, outcomeUnknown: true)))
                            } else {
                                receiveLine()
                            }
                        })
                    case .waiting(let error):
                        waitingErrorDescription = error.localizedDescription
                    case .failed(let error):
                        finish(.failure(TVHandoffError(message: error.localizedDescription, outcomeUnknown: requestSent)))
                    case .cancelled:
                        if !completed { finish(.failure(CancellationError())) }
                    default:
                        break
                    }
                }
                let timer = DispatchWorkItem {
                    let base = requestSent ? "设备信息探测超时" : "连接设备信息接口超时"
                    let message = waitingErrorDescription.map { "\(base)（网络等待原因：\($0)）" } ?? base
                    finish(.failure(TVHandoffError(message: message, outcomeUnknown: requestSent)))
                }
                timeoutItem = timer
                queue.asyncAfter(deadline: .now() + timeout, execute: timer)
                connection.start(queue: queue)
            }
        } onCancel: {
            cancellationBox.cancel()
        }
    }

    private nonisolated static func txtValue(_ result: NWBrowser.Result, key: String) -> String {
        guard case let .bonjour(txtRecord) = result.metadata else { return "" }
        if let entry = txtRecord.getEntry(for: key) {
            switch entry {
            case .string(let value):
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            case .data(let data):
                return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            default:
                break
            }
        }
        for (candidate, value) in txtRecord.dictionary
        where candidate.caseInsensitiveCompare(key) == .orderedSame {
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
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
