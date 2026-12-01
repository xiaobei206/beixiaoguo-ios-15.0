import Foundation
import Combine

public enum PlaybackLabPreset: String, Codable, CaseIterable, Identifiable {
    case balanced
    case optimized
    case performance
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .balanced: return "均衡方案"
        case .optimized: return "流畅优化"
        case .performance: return "高性能"
        case .custom: return "自定义"
        }
    }

    public var summary: String {
        switch self {
        case .balanced: return "预热下一集，RAM 适中，视频正文不写闪存"
        case .optimized: return "预热后续两集，适合连续追剧"
        case .performance: return "提高预热预算，仍服从系统内存压力"
        case .custom: return "使用下方自定义参数"
        }
    }
}

public struct PlaybackLabConfig: Codable, Equatable {
    public var profile: PlaybackLabPreset
    public var prewarmEnabled: Bool
    public var delaySeconds: Int
    public var resourceDepth: Int
    public var ramLimitMiB: Int
    public var prefetchLimitMiB: Int

    public init(
        profile: PlaybackLabPreset = .balanced,
        prewarmEnabled: Bool = true,
        delaySeconds: Int = 7,
        resourceDepth: Int = 1,
        ramLimitMiB: Int = 128,
        prefetchLimitMiB: Int = 32
    ) {
        self.profile = profile
        self.prewarmEnabled = prewarmEnabled
        self.delaySeconds = delaySeconds
        self.resourceDepth = resourceDepth
        self.ramLimitMiB = ramLimitMiB
        self.prefetchLimitMiB = prefetchLimitMiB
    }

    public func normalized() -> PlaybackLabConfig {
        var copy = self
        copy.delaySeconds = min(60, max(0, delaySeconds))
        copy.resourceDepth = min(3, max(1, resourceDepth))
        copy.ramLimitMiB = min(512, max(32, ramLimitMiB))
        copy.prefetchLimitMiB = min(128, max(8, prefetchLimitMiB))
        return copy
    }

    public static func preset(
        _ preset: PlaybackLabPreset,
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> PlaybackLabConfig {
        // This is an app-owned cache budget, never a claim about the OS process limit.
        // Keep a little headroom for the player, UI, decoded frames, and image cache.
        let deviceBudget = Int(min(UInt64(320), max(UInt64(64), physicalMemory / (1024 * 1024 * 24))))
        switch preset {
        case .balanced:
            return PlaybackLabConfig(
                profile: .balanced, prewarmEnabled: true, delaySeconds: 7,
                resourceDepth: 1, ramLimitMiB: min(128, deviceBudget), prefetchLimitMiB: 32
            )
        case .optimized:
            return PlaybackLabConfig(
                profile: .optimized, prewarmEnabled: true, delaySeconds: 5,
                resourceDepth: 2, ramLimitMiB: min(256, deviceBudget), prefetchLimitMiB: 48
            )
        case .performance:
            return PlaybackLabConfig(
                profile: .performance, prewarmEnabled: true, delaySeconds: 3,
                resourceDepth: 2, ramLimitMiB: min(320, deviceBudget), prefetchLimitMiB: 64
            )
        case .custom:
            let base = PlaybackLabConfig.preset(.balanced, physicalMemory: physicalMemory)
            return PlaybackLabConfig(
                profile: .custom, prewarmEnabled: base.prewarmEnabled,
                delaySeconds: base.delaySeconds, resourceDepth: base.resourceDepth,
                ramLimitMiB: base.ramLimitMiB, prefetchLimitMiB: base.prefetchLimitMiB
            )
        }
    }
}

@MainActor
public final class PlaybackLabStore: ObservableObject {
    @Published public private(set) var config: PlaybackLabConfig

    private let defaults: UserDefaults
    private let key = "beixiaoguo.playback-lab.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(PlaybackLabConfig.self, from: data) {
            config = saved.normalized()
        } else {
            config = PlaybackLabConfig.preset(.balanced)
        }
    }

    public func update(_ config: PlaybackLabConfig) {
        self.config = config.normalized()
        if let data = try? JSONEncoder().encode(self.config) {
            defaults.set(data, forKey: key)
        }
    }

    public func apply(_ preset: PlaybackLabPreset) {
        update(PlaybackLabConfig.preset(preset))
    }
}
