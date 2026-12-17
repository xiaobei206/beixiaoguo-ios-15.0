import Foundation
import Combine
@_exported import BeixiaoguoPlaybackCore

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
        case .balanced: return "保留已看 2 集并预热后续 5 集，兼顾上下滑秒开与内存占用"
        case .optimized: return "扩大 RAM 预算与预热窗口，适合高频连续追剧"
        case .performance: return "零延迟启动并缓存前后最多 12 集，仍服从系统内存压力"
        case .custom: return "使用下方自定义参数"
        }
    }
}

public struct PlaybackLabConfig: Codable, Equatable {
    public var profile: PlaybackLabPreset
    public var enginePolicy: PlaybackEnginePolicy
    public var prewarmEnabled: Bool
    public var mediaPrefetchEnabled: Bool
    public var delaySeconds: Int
    public var retainedPreviousDepth: Int
    public var resourceDepth: Int
    public var ramLimitMiB: Int
    public var prefetchLimitMiB: Int
    public var transitionMode: EpisodeTransitionMode
    public var queueLeadSeconds: Int
    public var queueCrossSeason: Bool
    public var relayLeadSeconds: Int
    public var relayPrerenderFirstFrame: Bool
    public var relayHandoffLeadMs: Int
    public var suppressControlsOnAutoNext: Bool

    public init(
        profile: PlaybackLabPreset = .balanced,
        enginePolicy: PlaybackEnginePolicy = .automatic,
        prewarmEnabled: Bool = true,
        mediaPrefetchEnabled: Bool = true,
        delaySeconds: Int = 1,
        retainedPreviousDepth: Int = 2,
        resourceDepth: Int = 5,
        ramLimitMiB: Int = 192,
        prefetchLimitMiB: Int = 32,
        transitionMode: EpisodeTransitionMode = .classic,
        queueLeadSeconds: Int = 15,
        queueCrossSeason: Bool = true,
        relayLeadSeconds: Int = 12,
        relayPrerenderFirstFrame: Bool = true,
        relayHandoffLeadMs: Int = 40,
        suppressControlsOnAutoNext: Bool = false
    ) {
        self.profile = profile
        self.enginePolicy = enginePolicy
        self.prewarmEnabled = prewarmEnabled
        self.mediaPrefetchEnabled = mediaPrefetchEnabled
        self.delaySeconds = delaySeconds
        self.retainedPreviousDepth = retainedPreviousDepth
        self.resourceDepth = resourceDepth
        self.ramLimitMiB = ramLimitMiB
        self.prefetchLimitMiB = prefetchLimitMiB
        self.transitionMode = transitionMode
        self.queueLeadSeconds = queueLeadSeconds
        self.queueCrossSeason = queueCrossSeason
        self.relayLeadSeconds = relayLeadSeconds
        self.relayPrerenderFirstFrame = relayPrerenderFirstFrame
        self.relayHandoffLeadMs = relayHandoffLeadMs
        self.suppressControlsOnAutoNext = suppressControlsOnAutoNext
    }

    private enum CodingKeys: String, CodingKey {
        case profile, enginePolicy, prewarmEnabled, mediaPrefetchEnabled
        case delaySeconds, retainedPreviousDepth, resourceDepth, ramLimitMiB, prefetchLimitMiB
        case transitionMode, queueLeadSeconds, queueCrossSeason, relayLeadSeconds
        case relayPrerenderFirstFrame, relayHandoffLeadMs, suppressControlsOnAutoNext
    }

    /// Preserve old Playback Lab settings created before newer switches existed.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        profile = try values.decodeIfPresent(PlaybackLabPreset.self, forKey: .profile) ?? .balanced
        enginePolicy = try values.decodeIfPresent(PlaybackEnginePolicy.self, forKey: .enginePolicy) ?? .automatic
        prewarmEnabled = try values.decodeIfPresent(Bool.self, forKey: .prewarmEnabled) ?? true
        mediaPrefetchEnabled = try values.decodeIfPresent(Bool.self, forKey: .mediaPrefetchEnabled) ?? true
        delaySeconds = try values.decodeIfPresent(Int.self, forKey: .delaySeconds) ?? 1
        retainedPreviousDepth = try values.decodeIfPresent(Int.self, forKey: .retainedPreviousDepth) ?? 2
        resourceDepth = try values.decodeIfPresent(Int.self, forKey: .resourceDepth) ?? 5
        ramLimitMiB = try values.decodeIfPresent(Int.self, forKey: .ramLimitMiB) ?? 192
        prefetchLimitMiB = try values.decodeIfPresent(Int.self, forKey: .prefetchLimitMiB) ?? 32
        transitionMode = try values.decodeIfPresent(EpisodeTransitionMode.self, forKey: .transitionMode) ?? .classic
        queueLeadSeconds = try values.decodeIfPresent(Int.self, forKey: .queueLeadSeconds) ?? 15
        queueCrossSeason = try values.decodeIfPresent(Bool.self, forKey: .queueCrossSeason) ?? true
        relayLeadSeconds = try values.decodeIfPresent(Int.self, forKey: .relayLeadSeconds) ?? 12
        relayPrerenderFirstFrame = try values.decodeIfPresent(Bool.self, forKey: .relayPrerenderFirstFrame) ?? true
        relayHandoffLeadMs = try values.decodeIfPresent(Int.self, forKey: .relayHandoffLeadMs) ?? 40
        suppressControlsOnAutoNext = try values.decodeIfPresent(Bool.self, forKey: .suppressControlsOnAutoNext) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(profile, forKey: .profile)
        try values.encode(enginePolicy, forKey: .enginePolicy)
        try values.encode(prewarmEnabled, forKey: .prewarmEnabled)
        try values.encode(mediaPrefetchEnabled, forKey: .mediaPrefetchEnabled)
        try values.encode(delaySeconds, forKey: .delaySeconds)
        try values.encode(retainedPreviousDepth, forKey: .retainedPreviousDepth)
        try values.encode(resourceDepth, forKey: .resourceDepth)
        try values.encode(ramLimitMiB, forKey: .ramLimitMiB)
        try values.encode(prefetchLimitMiB, forKey: .prefetchLimitMiB)
        try values.encode(transitionMode, forKey: .transitionMode)
        try values.encode(queueLeadSeconds, forKey: .queueLeadSeconds)
        try values.encode(queueCrossSeason, forKey: .queueCrossSeason)
        try values.encode(relayLeadSeconds, forKey: .relayLeadSeconds)
        try values.encode(relayPrerenderFirstFrame, forKey: .relayPrerenderFirstFrame)
        try values.encode(relayHandoffLeadMs, forKey: .relayHandoffLeadMs)
        try values.encode(suppressControlsOnAutoNext, forKey: .suppressControlsOnAutoNext)
    }

    public func normalized() -> PlaybackLabConfig {
        var copy = self
        copy.delaySeconds = min(60, max(0, delaySeconds))
        copy.retainedPreviousDepth = min(3, max(0, retainedPreviousDepth))
        copy.resourceDepth = min(8, max(1, resourceDepth))
        copy.ramLimitMiB = min(512, max(32, ramLimitMiB))
        copy.prefetchLimitMiB = min(128, max(8, prefetchLimitMiB))
        copy.queueLeadSeconds = min(120, max(0, queueLeadSeconds))
        copy.relayLeadSeconds = min(60, max(3, relayLeadSeconds))
        copy.relayHandoffLeadMs = (min(300, max(0, relayHandoffLeadMs)) / 10) * 10
        return copy
    }

    public static func effectiveRuntimeBudgetMiB(
        configuredMiB: Int,
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Int {
        let physicalMiB = Int(physicalMemory / (1024 * 1024))
        let deviceCeiling = max(64, physicalMiB / 20)
        return min(max(32, configuredMiB), deviceCeiling)
    }

    public static func preset(
        _ preset: PlaybackLabPreset,
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> PlaybackLabConfig {
        // App-owned cache budget, keeping headroom for player, UI, decoded frames and covers.
        let deviceBudget = Int(min(UInt64(384), max(UInt64(96), physicalMemory / (1024 * 1024 * 20))))
        switch preset {
        case .balanced:
            return PlaybackLabConfig(
                profile: .balanced,
                prewarmEnabled: true,
                mediaPrefetchEnabled: true,
                delaySeconds: 1,
                retainedPreviousDepth: 2,
                resourceDepth: 5,
                ramLimitMiB: min(192, deviceBudget),
                prefetchLimitMiB: 32
            )
        case .optimized:
            return PlaybackLabConfig(
                profile: .optimized,
                prewarmEnabled: true,
                mediaPrefetchEnabled: true,
                delaySeconds: 1,
                retainedPreviousDepth: 2,
                resourceDepth: 6,
                ramLimitMiB: min(256, deviceBudget),
                prefetchLimitMiB: 48
            )
        case .performance:
            return PlaybackLabConfig(
                profile: .performance,
                prewarmEnabled: true,
                mediaPrefetchEnabled: true,
                delaySeconds: 0,
                retainedPreviousDepth: 3,
                resourceDepth: 8,
                ramLimitMiB: min(320, deviceBudget),
                prefetchLimitMiB: 64
            )
        case .custom:
            let base = PlaybackLabConfig.preset(.balanced, physicalMemory: physicalMemory)
            return PlaybackLabConfig(
                profile: .custom,
                enginePolicy: base.enginePolicy,
                prewarmEnabled: base.prewarmEnabled,
                mediaPrefetchEnabled: base.mediaPrefetchEnabled,
                delaySeconds: base.delaySeconds,
                retainedPreviousDepth: base.retainedPreviousDepth,
                resourceDepth: base.resourceDepth,
                ramLimitMiB: base.ramLimitMiB,
                prefetchLimitMiB: base.prefetchLimitMiB,
                transitionMode: base.transitionMode,
                queueLeadSeconds: base.queueLeadSeconds,
                queueCrossSeason: base.queueCrossSeason,
                relayLeadSeconds: base.relayLeadSeconds,
                relayPrerenderFirstFrame: base.relayPrerenderFirstFrame,
                relayHandoffLeadMs: base.relayHandoffLeadMs,
                suppressControlsOnAutoNext: base.suppressControlsOnAutoNext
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
