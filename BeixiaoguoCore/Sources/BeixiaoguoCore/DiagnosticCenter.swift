import Combine
import CoreMedia
import Darwin
import Foundation
import VideoToolbox
#if canImport(UIKit)
import UIKit
#endif

public enum DiagnosticVerbosity: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case detailed
    public var id: String { rawValue }
    public var title: String { self == .compact ? "精简模式" : "详尽模式" }
    public var summary: String {
        switch self {
        case .compact: return "记录错误、警告和关键里程碑；每模块导出最近 25 条。"
        case .detailed: return "记录线级状态、采样与状态机；每模块导出最近 150 条。"
        }
    }
    public var exportLimitPerDomain: Int { self == .compact ? 25 : 150 }
}

public enum DiagnosticDomain: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case playback
    case decode
    case network
    case cache
    case handoff
    case danmaku
    case feed
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .playback: return "播放与切集"
        case .decode: return "解码与渲染"
        case .network: return "网络与加解密"
        case .cache: return "缓存与内存"
        case .handoff: return "局域网接力"
        case .danmaku: return "弹幕与叠加层"
        case .feed: return "片库与接口"
        }
    }
    public var subtitle: String {
        switch self {
        case .playback: return "引擎路由、倍速、Seek、A/B 切集、Watchdog、PiP 与生命周期"
        case .decode: return "MP4 解封装、VideoToolbox、音频协商、丢帧与渲染恢复"
        case .network: return "Range 访问、HTTP 状态、重试切源与传输错误"
        case .cache: return "RAM 预热窗口、缓存水位、驱逐与内存警告"
        case .handoff: return "Bonjour 发现/广播、TXT、探测、连接状态与交接回执"
        case .danmaku: return "弹幕分页、Overlay Gate、渲染生命周期与媒体时钟"
        case .feed: return "推荐、排行榜、新剧、搜索、追更与分页状态"
        }
    }
}

public enum DiagnosticPreset: String, CaseIterable, Identifiable, Sendable {
    case dailyCompact
    case handoffDebug
    case playbackDecodeDebug
    case danmakuDebug
    case fullCapture
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .dailyCompact: return "日常精简"
        case .handoffDebug: return "查接力"
        case .playbackDecodeDebug: return "查播放解码"
        case .danmakuDebug: return "查弹幕"
        case .fullCapture: return "全量抓包"
        }
    }
}

public enum DiagnosticLevel: String, Codable, Sendable {
    case error = "E"
    case warn = "W"
    case info = "I"
    case debug = "D"
}

public struct DiagnosticConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var verbosity: DiagnosticVerbosity
    public var enabledDomains: Set<DiagnosticDomain>
    public init(
        schemaVersion: Int = 1,
        verbosity: DiagnosticVerbosity = .compact,
        enabledDomains: Set<DiagnosticDomain> = [.playback, .decode, .cache, .handoff]
    ) {
        self.schemaVersion = schemaVersion
        self.verbosity = verbosity
        self.enabledDomains = enabledDomains
    }
    public static func preset(_ preset: DiagnosticPreset) -> DiagnosticConfig {
        switch preset {
        case .dailyCompact:
            return DiagnosticConfig(verbosity: .compact, enabledDomains: [.playback, .decode, .cache, .handoff])
        case .handoffDebug:
            return DiagnosticConfig(verbosity: .detailed, enabledDomains: [.handoff])
        case .playbackDecodeDebug:
            return DiagnosticConfig(verbosity: .detailed, enabledDomains: [.playback, .decode, .network, .cache])
        case .danmakuDebug:
            return DiagnosticConfig(verbosity: .detailed, enabledDomains: [.playback, .danmaku])
        case .fullCapture:
            return DiagnosticConfig(verbosity: .detailed, enabledDomains: Set(DiagnosticDomain.allCases))
        }
    }
    public func isEnabled(_ domain: DiagnosticDomain) -> Bool { enabledDomains.contains(domain) }
}

private struct DiagnosticEntry {
    let timestamp: Date
    let level: DiagnosticLevel
    let code: String
    let body: String
    var repeatCount = 1
}

private struct DiagnosticRingBuffer {
    let capacity: Int
    private(set) var entries: [DiagnosticEntry] = []
    private(set) var droppedCount = 0
    init(capacity: Int = 200) { self.capacity = max(10, capacity) }
    mutating func append(
        level: DiagnosticLevel,
        code: String,
        body: String,
        foldIdentical: Bool,
        timestamp: Date = Date()
    ) {
        if foldIdentical,
           let last = entries.last,
           last.level == level,
           last.code == code,
           last.body == body {
            entries[entries.count - 1].repeatCount += 1
            return
        }
        entries.append(DiagnosticEntry(timestamp: timestamp, level: level, code: code, body: body))
        if entries.count > capacity {
            let overflow = entries.count - capacity
            entries.removeFirst(overflow)
            droppedCount += overflow
        }
    }
    mutating func clear() {
        entries.removeAll(keepingCapacity: true)
        droppedCount = 0
    }
}

public struct DiagnosticNetworkProfile: Sendable {
    public let lanAddresses: [String]
    public let activeUTunInterfaces: [String]
    public var summary: String {
        let lan = lanAddresses.isEmpty ? "none" : lanAddresses.joined(separator: ",")
        let vpn = activeUTunInterfaces.isEmpty ? "inactive(0)" :
            "active(\(activeUTunInterfaces.count):\(activeUTunInterfaces.prefix(3).joined(separator: ",")))"
        return "lan_ifaces=\(lan) vpn_utun=\(vpn)"
    }
}

public enum DiagnosticDeviceProfile {
    public static func probeNetworkProfile() -> DiagnosticNetworkProfile {
        var lan: [String] = []
        var utuns: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else {
            return DiagnosticNetworkProfile(lanAddresses: [], activeUTunInterfaces: [])
        }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            cursor = current.pointee.ifa_next
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP != 0,
                  flags & IFF_RUNNING != 0,
                  flags & IFF_LOOPBACK == 0,
                  let address = current.pointee.ifa_addr else { continue }
            let name = String(cString: current.pointee.ifa_name)
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address, socklen_t(address.pointee.sa_len),
                &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST
            ) == 0 else { continue }
            let ip = String(cString: hostBuffer)
            if name.hasPrefix("utun") {
                if !utuns.contains(name) { utuns.append(name) }
            } else if name.hasPrefix("en") || name.hasPrefix("bridge") {
                let item = "\(name):\(ip)"
                if !lan.contains(item) { lan.append(item) }
            }
        }
        return DiagnosticNetworkProfile(lanAddresses: lan.sorted(), activeUTunInterfaces: utuns.sorted())
    }

    @MainActor
    public static func summary() -> String {
        let physicalMiB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024)
        let hardware = "h264:\(VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)),hevc:\(VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC))"
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        #if canImport(UIKit)
        let maxFPS = UIScreen.main.maximumFramesPerSecond
        #else
        let maxFPS = 60
        #endif
        return [
            "model=\(HandoffDeviceIdentity.currentModelName)(\(HandoffDeviceIdentity.currentModelIdentifier)) ram=\(physicalMiB)MiB footprint=\(physicalFootprintText()) maxFPS=\(maxFPS) thermal=\(thermal)",
            "video_hw=\(hardware) sdk=openhongguo-1.1.3 anonymous=true",
            probeNetworkProfile().summary
        ].joined(separator: "\n")
    }

    private static func physicalFootprintText() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return "UNKNOWN" }
        return String(format: "%.1fMiB", Double(info.phys_footprint) / 1_048_576.0)
    }
}

/// BEIXIAOGUO_DIAG_V1 is local-only. Line breaks are made visible so events stay
/// one line. URL, TXT, device ID and query values are intentionally preserved.
@MainActor
public final class DiagnosticCenter: ObservableObject {
    @Published public private(set) var config: DiagnosticConfig
    private let defaults: UserDefaults
    private let configKey = "beixiaoguo.diagnostics.config.v1"
    private let sessionStartedAt = ProcessInfo.processInfo.systemUptime
    private var rings: [DiagnosticDomain: DiagnosticRingBuffer] = [:]
    private var eventsSinceRefresh = 0
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let legacyISOFormatter = ISO8601DateFormatter()
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: configKey),
           let saved = try? JSONDecoder().decode(DiagnosticConfig.self, from: data),
           saved.schemaVersion == 1 {
            config = saved
        } else {
            config = DiagnosticConfig.preset(.dailyCompact)
        }
        for domain in DiagnosticDomain.allCases { rings[domain] = DiagnosticRingBuffer(capacity: 200) }
    }

    public func updateConfig(_ next: DiagnosticConfig) {
        var value = next
        value.schemaVersion = 1
        config = value
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: configKey) }
    }
    public func setVerbosity(_ verbosity: DiagnosticVerbosity) {
        var value = config
        value.verbosity = verbosity
        updateConfig(value)
    }
    public func setDomain(_ domain: DiagnosticDomain, enabled: Bool) {
        var value = config
        if enabled { value.enabledDomains.insert(domain) } else { value.enabledDomains.remove(domain) }
        updateConfig(value)
    }
    public func applyPreset(_ preset: DiagnosticPreset) { updateConfig(DiagnosticConfig.preset(preset)) }
    public func eventCount(for domain: DiagnosticDomain) -> Int { rings[domain]?.entries.count ?? 0 }
    public func droppedCount(for domain: DiagnosticDomain) -> Int { rings[domain]?.droppedCount ?? 0 }
    public func totalEventCount() -> Int { rings.values.reduce(0) { $0 + $1.entries.count } }
    public func clearAll() {
        for domain in DiagnosticDomain.allCases { rings[domain]?.clear() }
        eventsSinceRefresh = 0
        objectWillChange.send()
    }
    public func clear(domain: DiagnosticDomain) {
        rings[domain]?.clear()
        objectWillChange.send()
    }

    public func record(
        domain: DiagnosticDomain,
        level: DiagnosticLevel = .info,
        code: String,
        message: String,
        foldIdentical: Bool = false,
        timestamp: Date = Date()
    ) {
        guard config.isEnabled(domain) else { return }
        if config.verbosity == .compact && level == .debug { return }
        let wasEmpty = rings[domain]?.entries.isEmpty ?? true
        rings[domain, default: DiagnosticRingBuffer(capacity: 200)]
            .append(
                level: level,
                code: code,
                body: Self.singleLine(message),
                foldIdentical: foldIdentical,
                timestamp: timestamp
            )
        eventsSinceRefresh += 1
        if wasEmpty || eventsSinceRefresh >= 16 {
            eventsSinceRefresh = 0
            objectWillChange.send()
        }
    }

    public func recordLegacyMessage(_ message: String) {
        let normalized: String
        var parsedTimestamp: Date?
        if message.hasPrefix("20"),
           let separator = message.range(of: "  "),
           message.distance(from: message.startIndex, to: separator.lowerBound) < 48 {
            let prefix = String(message[..<separator.lowerBound])
            parsedTimestamp = Self.legacyISOFormatter.date(from: prefix) ?? Self.isoFormatter.date(from: prefix)
            normalized = String(message[separator.upperBound...])
        } else {
            normalized = message
        }
        let (domain, level, code, fold) = Self.classifyLegacyMessage(normalized)
        let body: String
        if fold && code == "STREAM_RANGE" {
            body = "requests=0"
        } else if fold && code == "DANMAKU_GATE" {
            body = "disabled"
        } else {
            body = normalized
        }
        record(domain: domain, level: level, code: code, message: body, foldIdentical: fold, timestamp: parsedTimestamp ?? Date())
    }

    public func exportReport(appVersion: String, buildNumber: String, snapshots: [(DiagnosticDomain, [String])]) -> String {
        let enabled = DiagnosticDomain.allCases.filter { config.isEnabled($0) }
        let uptime = Int(max(0, ProcessInfo.processInfo.systemUptime - sessionStartedAt))
        var snapshotMap: [DiagnosticDomain: [String]] = [:]
        for (domain, values) in snapshots { snapshotMap[domain, default: []].append(contentsOf: values) }
        var lines = [
            "=== BEIXIAOGUO DIAGNOSTIC REPORT v1 ===",
            "app=beixiaoguo-ios version=\(appVersion)(\(buildNumber)) platform=ios min_os=15.0 os=\(ProcessInfo.processInfo.operatingSystemVersionString)",
            "mode=\(config.verbosity.rawValue) domains=\(enabled.map(\.rawValue).joined(separator: ","))",
            "generated_at=\(Self.isoFormatter.string(from: Date())) session_uptime_s=\(uptime)",
            "",
            "--- [DEVICE & CAPABILITIES] ---",
            DiagnosticDeviceProfile.summary(),
            "",
            "--- [LIVE SNAPSHOT] ---"
        ]
        for domain in enabled {
            guard let section = snapshotMap[domain], !section.isEmpty else { continue }
            lines.append("[\(domain.rawValue)]")
            lines.append(contentsOf: section.map { Self.singleLine($0) })
        }
        lines.append("")
        let limit = config.verbosity.exportLimitPerDomain
        for domain in enabled {
            guard let ring = rings[domain] else { continue }
            let slice = ring.entries.suffix(limit)
            lines.append("--- [DOMAIN: \(domain.rawValue)] (\(slice.count)/\(ring.entries.count), dropped=\(ring.droppedCount)) ---")
            if slice.isEmpty {
                lines.append("(无事件)")
            } else {
                for entry in slice {
                    let timestamp = Self.timeFormatter.string(from: entry.timestamp)
                    let repeated = entry.repeatCount > 1 ? " (×\(entry.repeatCount))" : ""
                    lines.append("\(timestamp) \(entry.level.rawValue) \(entry.code) \(entry.body)\(repeated)")
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func singleLine(_ value: String) -> String {
        value.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ⏎ ")
    }
    private static func classifyLegacyMessage(_ message: String) -> (DiagnosticDomain, DiagnosticLevel, String, Bool) {
        if message.contains("HANDOFF_") || message.contains("接力") {
            let failed = message.contains("失败") || message.contains("FAIL") || message.contains("错误") || message.contains("ERROR")
            return (.handoff, failed ? .error : .info, "HANDOFF", false)
        }
        if message.contains("STREAM_RANGE") {
            return (.network, .debug, "STREAM_RANGE", message.contains("requests=0"))
        }
        if message.contains("DANMAKU_GATE_EVALUATE") || message.contains("DANMAKU_OVERLAY_") {
            let disabled = message.contains("disabled") || message.contains("enabled=false")
            return (.danmaku, .debug, "DANMAKU_GATE", disabled)
        }
        if message.contains("DANMAKU_") || message.contains("弹幕") {
            let failed = message.contains("FAILED") || message.contains("失败") || message.contains("ERROR")
            return (.danmaku, failed ? .error : .info, "DANMAKU", false)
        }
        if message.contains("PREWARM") || message.contains("MEMORY_WARNING") || message.contains("预热") || message.contains("RAM") {
            let level: DiagnosticLevel = message.contains("MEMORY_WARNING") ? .warn : (message.contains("失败") ? .warn : .info)
            return (.cache, level, message.contains("MEMORY_WARNING") ? "MEMORY_WARNING" : "PREWARM", false)
        }
        if message.contains("CUSTOM_MEDIA_METADATA") || message.contains("VIDEO_METADATA") ||
           message.contains("VT_FRAME_DROPPED") || message.contains("SampleBuffer renderer") ||
           message.contains("customCodec=") || message.contains("hardwareCodecSupported=") {
            return (.decode, message.contains("VT_FRAME_DROPPED") ? .warn : .info, "DECODE", false)
        }
        if message.contains("PLAYBACK_SAMPLE") {
            return (.playback, .debug, "PLAYBACK_SAMPLE", false)
        }
        if message.contains("PLAYBACK_") || message.contains("WATCHDOG_") || message.contains("CUSTOM_ENGINE_") ||
           message.contains("AVPlayer") || message.contains("切集") || message.contains("PiP") || message.contains("播放") {
            let failed = message.contains("失败") || message.contains("FALLBACK") || message.contains("TIMEOUT") ||
                message.contains("FAILED") || message.contains("ERROR")
            return (.playback, failed ? .warn : .info, "PLAYBACK", false)
        }
        if message.contains("推荐") || message.contains("排行榜") || message.contains("新剧") ||
           message.contains("搜索") || message.contains("热搜") || message.contains("追更") {
            let error = message.contains("失败") || message.contains("错误") || message.contains("ERROR")
            let routine = message.contains("请求开始") || message.contains("成功")
            return (.feed, error ? .error : (routine ? .debug : .info), "FEED", false)
        }
        return (.playback, .info, "APP", false)
    }
}
