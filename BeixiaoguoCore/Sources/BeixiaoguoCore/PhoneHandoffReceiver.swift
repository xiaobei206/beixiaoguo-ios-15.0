import Foundation
import Network
import Combine

/// Foreground-only receiver for the shared protocol-v1 playback handoff.
@MainActor
public final class PhoneHandoffReceiver: ObservableObject {
    public var onPlay: ((String, Int, Int64) async -> (Bool, String))?
    public var onError: ((String) -> Void)?
    public var onCancelPlay: ((String) -> Void)?
    public var onDiagnostic: ((DiagnosticLevel, String, String) -> Void)?
    public var onStatusChange: ((String) -> Void)?
    @Published public private(set) var statusSummary = "未开启" {
        didSet {
            guard statusSummary != oldValue else { return }
            onStatusChange?(statusSummary)
        }
    }
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "beixiaoguo.handoff.receiver")
    private let deviceID: String
    private let shortCode: String
    private var handledTransfers: [String: Date] = [:]
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var pendingCancelHandlers: [ObjectIdentifier: (String) -> Void] = [:]
    private let maxConcurrentConnections = 8
    private let maxHandledTransfers = 128
    private let transferTTL: TimeInterval = 5 * 60
    private let retryDelaySeconds = [1, 3, 8]
    private let registrationGraceSeconds: TimeInterval = 5.0
    private let exhaustedCooldownSeconds: TimeInterval = 30.0
    private var shouldRun = false
    private var retryAttempt = 0
    private var retryTask: Task<Void, Never>?
    private var wifiPathMonitor: NWPathMonitor?
    private var hasObservedWiFiPath = false
    private var wifiPathSatisfied = false
    private var isListenerReady = false
    private var isServiceBroadcasted = false
    private var isListenerWaiting = false
    private var lastListenerStartUptime: TimeInterval = 0
    private var retriesExhaustedAt: TimeInterval?

    public static func stableDeviceID() -> String {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: "beixiaoguo.handoff.deviceID"), !stored.isEmpty {
            return stored
        }
        let value = UUID().uuidString.lowercased()
        defaults.set(value, forKey: "beixiaoguo.handoff.deviceID")
        return value
    }

    public init() {
        deviceID = Self.stableDeviceID()
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: "beixiaoguo.handoff.shortCode"), stored.count == 4 {
            shortCode = stored
        } else {
            let value = String(Int.random(in: 1000...9999))
            defaults.set(value, forKey: "beixiaoguo.handoff.shortCode")
            shortCode = value
        }
    }

    private var deviceDisplayName: String { HandoffDeviceIdentity.currentModelName }
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    public func start() {
        let wasStopped = !shouldRun
        shouldRun = true
        startWiFiPathMonitorIfNeeded()
        guard listener == nil, retryTask == nil else { return }
        let wasExhausted = retryAttempt >= retryDelaySeconds.count || retriesExhaustedAt != nil
        if wasExhausted {
            retryAttempt = 0
            retriesExhaustedAt = nil
        }
        if wasStopped || wasExhausted {
            onDiagnostic?(.info, "HANDOFF_RX_START", "shortCode=\(shortCode) deviceID=\(deviceID) \(DiagnosticDeviceProfile.probeNetworkProfile().summary)")
        }
        startListenerAttempt()
    }

    public func stop(cancelReason: String? = nil) {
        let hadWork = shouldRun ||
            listener != nil ||
            retryTask != nil ||
            wifiPathMonitor != nil ||
            !activeConnections.isEmpty ||
            !pendingCancelHandlers.isEmpty

        shouldRun = false
        retryTask?.cancel()
        retryTask = nil
        retryAttempt = 0
        retriesExhaustedAt = nil
        lastListenerStartUptime = 0
        wifiPathMonitor?.pathUpdateHandler = nil
        wifiPathMonitor?.cancel()
        wifiPathMonitor = nil
        hasObservedWiFiPath = false
        wifiPathSatisfied = false

        let currentListener = listener
        listener = nil
        isListenerReady = false
        isServiceBroadcasted = false
        isListenerWaiting = false
        currentListener?.stateUpdateHandler = nil
        currentListener?.serviceRegistrationUpdateHandler = nil
        currentListener?.newConnectionHandler = nil
        currentListener?.cancel()
        statusSummary = "未开启"
        guard hadWork else { return }
        onDiagnostic?(.info, "HANDOFF_RX_STOP", "cancelReason=\(cancelReason ?? "none") activeConnections=\(activeConnections.count)")

        let reason = cancelReason ?? "\(deviceDisplayName) 已退到后台，接力已中止"
        let handlers = Array(pendingCancelHandlers.values)
        pendingCancelHandlers.removeAll()
        for cancel in handlers { cancel(reason) }

        let connections = Array(activeConnections.values)
        activeConnections.removeAll()
        for connection in connections { connection.cancel() }
    }

    public func recordToggleSet(enabled: Bool, source: String) {
        onDiagnostic?(.info, "HANDOFF_TOGGLE_SET", "enabled=\(enabled) source=\(source)")
    }

    private func startWiFiPathMonitorIfNeeded() {
        guard wifiPathMonitor == nil else { return }
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            let satisfied = path.status == .satisfied
            let usesWiFi = path.usesInterfaceType(.wifi)
            Task { @MainActor [weak self, weak monitor] in
                guard let self, let monitor, self.wifiPathMonitor === monitor else { return }
                self.handleWiFiPath(satisfied: satisfied, usesWiFi: usesWiFi)
            }
        }
        wifiPathMonitor = monitor
        monitor.start(queue: queue)
    }

    private func handleWiFiPath(satisfied: Bool, usesWiFi: Bool) {
        let wifiSatisfied = satisfied && usesWiFi
        let firstObservation = !hasObservedWiFiPath
        let previousSatisfied = wifiPathSatisfied
        hasObservedWiFiPath = true
        wifiPathSatisfied = wifiSatisfied

        if firstObservation || previousSatisfied != wifiSatisfied {
            onDiagnostic?(.info, "HANDOFF_RX_PATH", "wifiPath=\(wifiSatisfied ? "satisfied" : "unsatisfied") usesWiFi=\(usesWiFi)")
        }

        guard wifiSatisfied, shouldRun else { return }
        if firstObservation {
            if listener == nil && retryTask == nil && retriesExhaustedAt == nil {
                retryAttempt = 0
                startListenerAttempt()
            }
            return
        }

        let becameSatisfied = !previousSatisfied
        if becameSatisfied {
            // A real Wi-Fi recovery may interrupt a listener bound to the old route.
            // Restart on this edge; same-state updates below must respect backoff.
            retryTask?.cancel()
            retryTask = nil
            retryAttempt = 0
            retriesExhaustedAt = nil
            if let current = listener { retireListener(current) }
            startListenerAttempt()
            return
        }

        // VPN/utun route churn often emits satisfied -> satisfied repeatedly.
        // Never disrupt startup, a waiting permission/network state, or retry backoff.
        guard retryTask == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let current = listener {
            guard !isListenerWaiting else { return }
            guard !isListenerReady || !isServiceBroadcasted else { return }
            guard now - lastListenerStartUptime >= registrationGraceSeconds else { return }
            retireListener(current)
            scheduleRetry(reason: "Wi-Fi 路由变化后监听未完成广播", source: "path_stalled")
            return
        }

        if let exhaustedAt = retriesExhaustedAt {
            guard now - exhaustedAt >= exhaustedCooldownSeconds else { return }
            retryAttempt = 0
            retriesExhaustedAt = nil
            startListenerAttempt()
            return
        }
        startListenerAttempt()
    }

    private func startListenerAttempt() {
        guard shouldRun, listener == nil else { return }
        statusSummary = "正在启动接力监听…"
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.includePeerToPeer = false
            params.requiredInterfaceType = .wifi
            if let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
                ipOptions.version = .v4
            }
            let newListener = try NWListener(using: params)
            var txt = NWTXTRecord()
            txt["deviceid"] = deviceID
            txt["label"] = deviceDisplayName
            txt["manufacturer"] = "Apple"
            txt["model"] = HandoffDeviceIdentity.currentModelIdentifier
            txt["code"] = shortCode
            txt["devicetype"] = HandoffDeviceIdentity.currentDeviceType
            txt["platform"] = "ios"
            txt["app"] = "贝小果"
            txt["version"] = appVersion
            txt["protocol"] = String(HandoffProtocolV1.version)
            newListener.service = NWListener.Service(
                name: "Beixiaoguo-\(shortCode)",
                type: "_kaixinguo-handoff._tcp",
                domain: nil,
                txtRecord: txt
            )

            isListenerReady = false
            isServiceBroadcasted = false
            isListenerWaiting = false
            lastListenerStartUptime = ProcessInfo.processInfo.systemUptime
            listener = newListener
            newListener.serviceRegistrationUpdateHandler = { [weak self, weak newListener] change in
                Task { @MainActor [weak self, weak newListener] in
                    guard let self, let newListener, self.listener === newListener else { return }
                    switch change {
                    case .add(let endpoint):
                        let port = newListener.port.map { String($0.rawValue) } ?? "?"
                        self.isListenerReady = true
                        self.isServiceBroadcasted = true
                        self.isListenerWaiting = false
                        self.retryAttempt = 0
                        self.retriesExhaustedAt = nil
                        self.retryTask?.cancel()
                        self.retryTask = nil
                        self.statusSummary = "已广播：Beixiaoguo-\(self.shortCode)（IPv4 端口 \(port) · 编号 \(self.shortCode)）"
                        self.onDiagnostic?(.info, "HANDOFF_RX_REG", "action=add endpoint=\(String(describing: endpoint)) port=\(port)")
                    case .remove(let endpoint):
                        self.isServiceBroadcasted = false
                        self.isListenerWaiting = false
                        self.onDiagnostic?(.warn, "HANDOFF_RX_REG", "action=remove endpoint=\(String(describing: endpoint))")
                        guard self.shouldRun else {
                            self.statusSummary = "Bonjour 广播已注销"
                            return
                        }
                        self.retireListener(newListener)
                        self.scheduleRetry(reason: "Bonjour 广播已注销", source: "registration_removed")
                    @unknown default:
                        break
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self, weak newListener] connection in
                Task { @MainActor [weak self, weak newListener] in
                    guard let self, let newListener, self.listener === newListener, self.shouldRun else {
                        connection.cancel()
                        return
                    }
                    guard self.activeConnections.count < self.maxConcurrentConnections else {
                        self.onDiagnostic?(.warn, "HANDOFF_RX_CONN_REJECT", "remote=\(String(describing: connection.endpoint)) active=\(self.activeConnections.count) limit=\(self.maxConcurrentConnections)")
                        connection.cancel()
                        return
                    }
                    self.activeConnections[ObjectIdentifier(connection)] = connection
                    self.onDiagnostic?(.info, "HANDOFF_RX_CONN", "remote=\(String(describing: connection.endpoint)) active=\(self.activeConnections.count)")
                    connection.start(queue: .main)
                    self.receive(connection)
                }
            }
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                Task { @MainActor [weak self, weak newListener] in
                    guard let self, let newListener, self.listener === newListener else { return }
                    switch state {
                    case .ready:
                        self.isListenerReady = true
                        self.isListenerWaiting = false
                        let port = newListener.port.map { String($0.rawValue) } ?? "?"
                        self.onDiagnostic?(.info, "HANDOFF_RX_STATE", "state=ready port=\(port)")
                        if !self.statusSummary.hasPrefix("已广播") {
                            self.statusSummary = "监听就绪（IPv4 端口 \(port)），等待 Bonjour 注册"
                        }
                    case .waiting(let error):
                        self.isListenerReady = false
                        self.isServiceBroadcasted = false
                        self.isListenerWaiting = true
                        self.statusSummary = "等待 Wi-Fi 或本地网络权限：\(error.localizedDescription)"
                        self.onDiagnostic?(.warn, "HANDOFF_RX_STATE", "state=waiting error=\(error.localizedDescription)")
                    case .failed(let error):
                        self.onDiagnostic?(.error, "HANDOFF_RX_STATE", "state=failed error=\(error.localizedDescription)")
                        self.retireListener(newListener)
                        self.scheduleRetry(reason: error.localizedDescription, source: "listener_failed")
                    case .cancelled:
                        guard self.listener === newListener else { return }
                        self.listener = nil
                        self.isListenerReady = false
                        self.isServiceBroadcasted = false
                        self.isListenerWaiting = false
                        if self.shouldRun {
                            self.scheduleRetry(reason: "监听器意外取消", source: "listener_cancelled")
                        } else {
                            self.statusSummary = "未开启"
                        }
                    default:
                        break
                    }
                }
            }
            newListener.start(queue: queue)
        } catch {
            onDiagnostic?(.error, "HANDOFF_RX_STATE", "state=construction_failed error=\(error.localizedDescription)")
            scheduleRetry(reason: error.localizedDescription, source: "construction_failed")
        }
    }

    private func retireListener(_ target: NWListener) {
        if listener === target { listener = nil }
        target.stateUpdateHandler = nil
        target.serviceRegistrationUpdateHandler = nil
        target.newConnectionHandler = nil
        target.cancel()
        isListenerReady = false
        isServiceBroadcasted = false
        isListenerWaiting = false
    }

    private func scheduleRetry(reason: String, source: String) {
        guard shouldRun, retryTask == nil else { return }
        guard retryAttempt < retryDelaySeconds.count else {
            guard retriesExhaustedAt == nil else { return }
            retriesExhaustedAt = ProcessInfo.processInfo.systemUptime
            statusSummary = "启动失败：\(reason)"
            onDiagnostic?(.error, "HANDOFF_RX_RETRY_EXHAUSTED", "attempts=\(retryAttempt) reason=\(reason)")
            onError?(reason)
            return
        }

        let delay = retryDelaySeconds[retryAttempt]
        retryAttempt += 1
        statusSummary = "接力服务异常，\(delay) 秒后重试（\(retryAttempt)/\(retryDelaySeconds.count)）"
        onDiagnostic?(.warn, "HANDOFF_RX_RETRY", "source=\(source) attempt=\(retryAttempt)/\(retryDelaySeconds.count) delay=\(delay)s reason=\(reason)")
        retryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            } catch {
                return
            }
            guard let self else { return }
            self.retryTask = nil
            guard self.shouldRun, self.listener == nil else { return }
            self.startListenerAttempt()
        }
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
        var handlerTask: Task<Void, Never>?
        var playRequest: HandoffPlayRequestV1?

        func finishAndReply(
            transferID: String,
            accepted: Bool,
            message: String,
            state: String? = nil
        ) {
            guard !finished else { return }
            finished = true
            timeoutTask?.cancel()
            timeoutTask = nil
            pendingCancelHandlers.removeValue(forKey: connectionKey)
            activeConnections.removeValue(forKey: connectionKey)
            self.onDiagnostic?(accepted ? .info : .warn, "HANDOFF_RX_ACK", "transferId=\(transferID) accepted=\(accepted) state=\(state ?? (accepted ? "playing" : "failed")) message=\(message) requestPresent=\(playRequest != nil) active=\(activeConnections.count)")
            self.sendReply(
                connection,
                transferID: HandoffProtocolV1.sanitizeTransferID(transferID),
                accepted: accepted,
                state: state ?? (accepted ? "playing" : "failed"),
                message: message,
                request: playRequest
            )
        }

        func finishAndSendLine(_ line: Data) {
            guard !finished else { return }
            finished = true
            timeoutTask?.cancel()
            timeoutTask = nil
            pendingCancelHandlers.removeValue(forKey: connectionKey)
            activeConnections.removeValue(forKey: connectionKey)
            connection.send(content: line, completion: .contentProcessed { _ in connection.cancel() })
        }

        pendingCancelHandlers[connectionKey] = { reason in
            if playRequest != nil { self.onCancelPlay?(reason) }
            handlerTask?.cancel()
            handlerTask = nil
            if let request = playRequest {
                finishAndReply(
                    transferID: request.transferID,
                    accepted: false,
                    message: reason,
                    state: "cancelled"
                )
            } else if !finished {
                finished = true
                timeoutTask?.cancel()
                timeoutTask = nil
                self.pendingCancelHandlers.removeValue(forKey: connectionKey)
                self.activeConnections.removeValue(forKey: connectionKey)
                connection.cancel()
            }
        }

        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled, !finished else { return }
            finished = true
            handlerTask?.cancel()
            handlerTask = nil
            self.pendingCancelHandlers.removeValue(forKey: connectionKey)
            self.activeConnections.removeValue(forKey: connectionKey)
            connection.cancel()
        }

        func readNext() {
            guard !finished else { return }
            connection.receive(minimumIncompleteLength: 1, maximumLength: HandoffProtocolV1.maxRequestBytes) { [weak self] data, _, isComplete, error in
                Task { @MainActor [weak self] in
                    guard let self, !finished else { return }
                    if let data { buffer.append(data) }
                    guard buffer.count <= HandoffProtocolV1.maxRequestBytes else {
                        finishAndReply(transferID: "", accepted: false, message: "接力请求超过大小限制", state: "rejected")
                        return
                    }
                    if let newline = buffer.firstIndex(of: 0x0A) {
                        let line = Data(buffer[..<newline])
                        let json = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
                        let rawTransferID = HandoffProtocolV1.sanitizeTransferID(json?["transferId"] as? String ?? "")
                        let requestType = json?["type"] as? String ?? "invalid"
                        self.onDiagnostic?(.debug, "HANDOFF_RX_MSG", "type=\(requestType) transferId=\(rawTransferID) bytes=\(line.count) remote=\(String(describing: connection.endpoint))")
                        if json?["type"] as? String == "device_info" {
                            guard let probeID = HandoffProtocolV1.parseDeviceInfoRequest(line),
                                  let response = HandoffProtocolV1.encodeDeviceInfoAck(
                                    transferID: probeID,
                                    deviceID: self.deviceID,
                                    shortCode: self.shortCode,
                                    displayName: self.deviceDisplayName,
                                    manufacturer: "Apple",
                                    model: HandoffDeviceIdentity.currentModelIdentifier,
                                    deviceType: HandoffDeviceIdentity.currentDeviceType,
                                    appVersion: self.appVersion
                                  ) else {
                                finishAndReply(transferID: rawTransferID, accepted: false, message: "设备信息请求无效", state: "rejected")
                                return
                            }
                            self.onDiagnostic?(.info, "HANDOFF_RX_MSG", "type=device_info_ack transferId=\(probeID) accepted=true deviceID=\(self.deviceID)")
                            finishAndSendLine(response)
                            return
                        }
                        guard let request = HandoffProtocolV1.parsePlayRequest(line, expectedDeviceID: self.deviceID) else {
                            finishAndReply(
                                transferID: rawTransferID,
                                accepted: false,
                                message: "接力请求格式无效、设备编号不匹配或协议不兼容",
                                state: "rejected"
                            )
                            return
                        }
                        playRequest = request
                        guard self.listener != nil, let handler = self.onPlay else {
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: false,
                                message: "本机未开启前台接力接收",
                                state: "cancelled"
                            )
                            return
                        }
                        if self.claimTransfer(request.transferID) {
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: false,
                                message: "已抑制重复接力请求；本机不会把重复请求标记为播放成功",
                                state: "duplicate"
                            )
                            return
                        }
                        timeoutTask?.cancel()
                        timeoutTask = Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 37_000_000_000)
                            guard let self, !Task.isCancelled, !finished else { return }
                            let message = "\(self.deviceDisplayName) 加载接力剧集超时，请检查网络或重试"
                            self.onCancelPlay?(message)
                            handlerTask?.cancel()
                            handlerTask = nil
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: false,
                                message: message,
                                state: "timeout"
                            )
                        }
                        handlerTask = Task { @MainActor [weak self] in
                            let (accepted, message) = await handler(
                                request.seriesID,
                                request.episode,
                                request.positionMs
                            )
                            guard let self, !Task.isCancelled, !finished else { return }
                            finishAndReply(
                                transferID: request.transferID,
                                accepted: accepted,
                                message: message,
                                state: accepted ? "playing" : "failed"
                            )
                        }
                        return
                    }
                    if error != nil || isComplete {
                        finished = true
                        timeoutTask?.cancel()
                        timeoutTask = nil
                        handlerTask?.cancel()
                        handlerTask = nil
                        self.pendingCancelHandlers.removeValue(forKey: connectionKey)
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

    private func sendReply(
        _ connection: NWConnection,
        transferID: String,
        accepted: Bool,
        state: String,
        message: String,
        request: HandoffPlayRequestV1?
    ) {
        guard let data = HandoffProtocolV1.encodePlayAck(
            transferID: transferID,
            accepted: accepted,
            state: state,
            message: message,
            deviceID: deviceID,
            displayName: deviceDisplayName,
            deviceType: HandoffDeviceIdentity.currentDeviceType,
            request: request
        ) else {
            connection.cancel()
            return
        }
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }
}
