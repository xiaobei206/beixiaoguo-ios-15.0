import AVFoundation
import Combine
import CoreGraphics
import CoreImage
import CoreVideo
import Darwin
import Foundation
import Openhongguo
import BeixiaoguoPlaybackCore
#if canImport(UIKit)
import UIKit
#endif

public enum PlayerDoubleSpeedState: Equatable {
    case off
    case held
    case locked
}

/// Temporary iOS 15 startup experiment; production default remains playImmediately.
public enum PlaybackStartupExperiment: String, CaseIterable, Identifiable {
    case playImmediately
    case standardRate
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .playImmediately: return "默认：playImmediately"
        case .standardRate: return "实验：标准 rate"
        }
    }
}

/// Audio pitch choices. The custom engine's production default is explicitly
/// .timeDomain; AVPlayer keeps its own system baseline independently.
public enum PlaybackAudioPitchExperiment: String, CaseIterable, Identifiable {
    case systemDefault
    case spectral
    case varispeed
    public var id: String { rawValue }
    public var customEngineAlgorithm: AVAudioTimePitchAlgorithm {
        switch self {
        case .systemDefault: return .timeDomain
        case .spectral: return .spectral
        case .varispeed: return .varispeed
        }
    }
    public var title: String {
        switch self {
        case .systemDefault: return "系统默认（自研引擎 .timeDomain）"
        case .spectral: return ".spectral"
        case .varispeed: return ".varispeed"
        }
    }
}

/// Canonical decimal handling for playback speeds. Float remains the engine API,
/// but requested rates are quantized to hundredths and never rendered raw.
public enum PlaybackSpeedFormatter {
    public static func decimalValue(_ rate: Float) -> Double {
        guard rate.isFinite else { return .nan }
        return (Double(rate) * 100).rounded() / 100
    }

    public static func normalized(_ rate: Float) -> Float {
        Float(decimalValue(rate))
    }

    public static func text(_ rate: Float) -> String {
        text(Double(rate))
    }

    public static func text(_ rate: Double) -> String {
        guard rate.isFinite else { return "—×" }
        let roundedValue = (rate * 100).rounded() / 100
        var value = String(
            format: "%.2f",
            locale: Locale(identifier: "en_US_POSIX"),
            roundedValue
        )
        while value.last == "0" {
            value.removeLast()
        }
        if value.last == "." {
            value.removeLast()
        }
        return "\(value)×"
    }
}

/// Direction sampled while a temporary/locked 2x hold is active.
public enum PlayerDoubleSpeedHoldDirection: Equatable {
    case none
    case up
    case down
}

enum PlaybackPrewarmPolicy {
    static func shouldRestart(
        sceneIsBackgrounded: Bool,
        pictureInPictureActive: Bool,
        pictureInPictureStarting: Bool,
        playbackIsActive: Bool,
        hasCurrentEpisode: Bool,
        prewarmEnabled: Bool,
        hasRunningTask: Bool
    ) -> Bool {
        (!sceneIsBackgrounded || pictureInPictureActive || pictureInPictureStarting) &&
            playbackIsActive && hasCurrentEpisode && prewarmEnabled && !hasRunningTask
    }

    /// Evict the farthest upcoming body first; watched retention is considered
    /// only after all lower-priority upcoming bytes have been released.
    static func upcomingEvictionOrder(_ indices: Range<Int>) -> [Int] {
        Array(indices.reversed())
    }
}

private struct CustomPiPRenderContext {
    let clock: SampleBufferPlaybackClock
    let videoRenderer: SampleBufferVideoRenderer
}

private struct CustomPiPTickSnapshot {
    let engine: CustomMP4Engine
    let sessionID: Int
    let episodeID: String
    let presentationGeneration: Int
    let engineID: String
    let wasPaused: Bool
    let isPaused: Bool
    let seconds: Double
    let hasEnqueuedFirstFrame: Bool
    let hasCommittedFirstFrame: Bool
}

/// Thread-safe indirection used by the long-lived PiP controller and its timer.
private final class ActiveCustomEngineBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var engine: CustomMP4Engine?
    private var sessionID = -1
    private var episodeID = ""
    private var presentationGeneration = -1
    private var engineID = ""

    func set(
        _ engine: CustomMP4Engine?,
        sessionID: Int = -1,
        episodeID: String = "",
        presentationGeneration: Int = -1,
        engineID: String = ""
    ) {
        lock.lock()
        defer { lock.unlock() }
        self.engine = engine
        self.sessionID = sessionID
        self.episodeID = episodeID
        self.presentationGeneration = presentationGeneration
        self.engineID = engineID
    }

    func snapshot() -> (
        engine: CustomMP4Engine?,
        sessionID: Int,
        episodeID: String,
        presentationGeneration: Int,
        engineID: String
    ) {
        lock.lock()
        defer { lock.unlock() }
        return (engine, sessionID, episodeID, presentationGeneration, engineID)
    }

    /// Serializes the timer's tick against clearing/replacing the current engine.
    func displayTick() throws -> CustomPiPTickSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return nil }
        let wasPaused = engine.mediaClock.isPaused
        _ = try engine.displayTick(refreshRate: 60)
        return CustomPiPTickSnapshot(
            engine: engine,
            sessionID: sessionID,
            episodeID: episodeID,
            presentationGeneration: presentationGeneration,
            engineID: engineID,
            wasPaused: wasPaused,
            isPaused: engine.mediaClock.isPaused,
            seconds: engine.mediaClock.currentTime.seconds,
            hasEnqueuedFirstFrame: engine.hasEnqueuedFirstFrame,
            hasCommittedFirstFrame: engine.hasCommittedFirstFrame
        )
    }
}

#if canImport(UIKit)
@MainActor
private final class EpisodeTransitionBackgroundTaskLease {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor [weak self] in
                self?.finish()
            }
        }
    }

    func finish() {
        guard identifier != .invalid else { return }
        let current = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(current)
    }
}
#endif

@MainActor
private final class PreparedEpisodeTransition {
    let sourceGeneration: Int
    let sourceEpisodeID: String
    let sourceSeriesID: String
    let targetSeries: Series
    let targetEpisodes: [Episode]
    let targetAlbum: Album?
    let targetIndex: Int
    let episode: Episode
    let result: Openhongguo.PlaybackResult
    let stream: Openhongguo.Stream
    let loader: StreamLoader?
    let asset: AVURLAsset?
    let avPlayerItem: AVPlayerItem
    let demuxer: MP4SampleTableDemuxer?
    let mode: EpisodeTransitionMode
    let isCrossSeason: Bool
    var standbyCustomEngine: CustomMP4Engine?
    var standbyFirstFrameReady = false

    init(
        sourceGeneration: Int,
        sourceEpisodeID: String,
        sourceSeriesID: String,
        targetSeries: Series,
        targetEpisodes: [Episode],
        targetAlbum: Album?,
        targetIndex: Int,
        episode: Episode,
        result: Openhongguo.PlaybackResult,
        stream: Openhongguo.Stream,
        loader: StreamLoader?,
        asset: AVURLAsset?,
        avPlayerItem: AVPlayerItem,
        demuxer: MP4SampleTableDemuxer?,
        mode: EpisodeTransitionMode,
        isCrossSeason: Bool
    ) {
        self.sourceGeneration = sourceGeneration
        self.sourceEpisodeID = sourceEpisodeID
        self.sourceSeriesID = sourceSeriesID
        self.targetSeries = targetSeries
        self.targetEpisodes = targetEpisodes
        self.targetAlbum = targetAlbum
        self.targetIndex = targetIndex
        self.episode = episode
        self.result = result
        self.stream = stream
        self.loader = loader
        self.asset = asset
        self.avPlayerItem = avPlayerItem
        self.demuxer = demuxer
        self.mode = mode
        self.isCrossSeason = isCrossSeason
    }
}

@MainActor
public final class PlayerManager: ObservableObject {
    @Published public private(set) var isPresented = false
    @Published public private(set) var handoffOverlayDismissGeneration = 0
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var currentTitle = ""
    @Published public private(set) var currentEpisode: Episode?
    /// Whether the active stream is HLS; its segment bodies are not RAM-prefetched yet.
    @Published public private(set) var currentStreamIsHLS: Bool?
    @Published public private(set) var currentEpisodes: [Episode] = []
    @Published public private(set) var currentAlbum: Album?
    @Published public private(set) var currentSeriesCoverURL = ""
    @Published public private(set) var currentSeriesSubtitle = ""
    @Published public private(set) var currentIndex = 0
    /// Decoded, low-resolution previews for the immediate episode window only.
    @Published public private(set) var previousEpisodePreview: CGImage?
    @Published public private(set) var currentEpisodePreview: CGImage?
    @Published public private(set) var nextEpisodePreview: CGImage?
    @Published public private(set) var availableDefinitions: [String] = []
    @Published public private(set) var currentDefinition = ""
    @Published public private(set) var completionMessage: String?
    @Published public private(set) var position: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var isPlaying = false
    @Published public private(set) var stopAtEpisodeEnd = false
    @Published public private(set) var sleepTimerDidFire = false
    @Published public private(set) var danmaku: [Danmaku] = []
    @Published public private(set) var danmakuGeneration = 0
    @Published public private(set) var danmakuRevision = 0
    @Published public private(set) var showDanmaku = UserDefaults.standard.object(forKey: "beixiaoguo.player.danmaku") as? Bool ?? true
    public private(set) var danmakuRenderDiagnostic = "not-mounted"
    private var lastDanmakuBoundClockID: String?
    private var lastDanmakuRendererID: String?
    private var lastDanmakuRendererBindingState = "unobserved"
    public private(set) var danmakuOverlayGateDiagnostic = "not-evaluated"
    @Published public private(set) var prewarmStatus = "待命"
    @Published public private(set) var retainedEpisodes: [Int] = []
    @Published public private(set) var prewarmEpisodes: [Int] = []
    @Published public private(set) var prewarmedBytes: Int64 = 0
    @Published public private(set) var effectiveRamBudgetMiB: Int = PlaybackLabConfig.effectiveRuntimeBudgetMiB(configuredMiB: 192)
    @Published public private(set) var activeCacheProgress: StreamCacheProgress?
    @Published public private(set) var retainedCacheProgress: [Int: StreamCacheProgress] = [:]
    @Published public private(set) var prewarmCacheProgress: [Int: StreamCacheProgress] = [:]
    /// Effective playback rate; during temporary/locked hold this is 2x.
    /// baseSpeed independently retains the user's normal speed-menu selection.
    @Published public private(set) var speed: Float = 1.0
    @Published public private(set) var baseSpeed: Float = 1.0
    @Published public private(set) var doubleSpeedState: PlayerDoubleSpeedState = .off
    @Published public private(set) var startupExperimentMode: PlaybackStartupExperiment = .playImmediately
    @Published public private(set) var audioPitchExperimentMode: PlaybackAudioPitchExperiment = .systemDefault
    @Published public private(set) var sampleBufferDisplayLayer: AVSampleBufferDisplayLayer?
    @Published public private(set) var standbySampleBufferDisplayLayer: AVSampleBufferDisplayLayer?
    @Published public private(set) var sampleBufferPresentationSize: CGSize?
    @Published public private(set) var firstFrameCommitted = false
    @Published public private(set) var videoPresentationAttached = false
    @Published public private(set) var videoPresentationBoundsValid = false
    @Published public private(set) var videoPresentationLayoutCommitted = false
    @Published public private(set) var presentationSessionID = -1
    @Published public private(set) var presentationGeneration = -1
    @Published public private(set) var presentationEpisodeID: String?
    @Published public private(set) var presentationEngineID: String?
    @Published public private(set) var isCustomSampleBufferPiPActive = false
    @Published public private(set) var isCustomSampleBufferPiPStarting = false
    @Published public private(set) var isAVPlayerPiPActive = false
    private var sampleBufferPiPSession: SampleBufferPiPSession?
    private weak var sampleBufferPiPLayer: AVSampleBufferDisplayLayer?
    private var retainedCustomPiPContext: CustomPiPRenderContext?
    private let activeCustomEngineBox = ActiveCustomEngineBox()
    private let sampleBufferPiPDisplayPump = SampleBufferPiPDisplayPump()
    private var holdStartedFromLock = false

    public let avPlayerEngine = AVPlayerEngine()
    public var avPlayer: AVPlayer { avPlayerEngine.player }
    private var customMP4Engine: CustomMP4Engine?
    private var customEngineFallbackReason: PlaybackFallbackReason?
    private var customEngineFallbackDetail: String?
    private var customMetricsWindowStart: TimeInterval?
    private var customMetricsDecodedBaseline = 0
    private var customMetricsEnqueueCount = 0
    private var customVideoDecodeFPS = 0
    private var customRendererEnqueueFPS = 0
    private var isPreparingAVPlayerForCapture = false
    private var isSwitchingToAVPlayer = false
    private var playbackEndHandledGeneration: Int?

    public var activePlaybackEngine: PlaybackEngine {
        if let customMP4Engine { return customMP4Engine }
        return avPlayerEngine
    }
    public var playbackSessionGeneration: Int { generation }
    public var activePlaybackEngineID: String {
        String(describing: ObjectIdentifier(activePlaybackEngine))
    }
    public var activePlaybackUsesAVPlayer: Bool { customMP4Engine == nil }
    public var activePlaybackHasEnqueuedFirstFrame: Bool {
        customMP4Engine?.hasEnqueuedFirstFrame ?? false
    }
    public var presentationIdentityMatchesCurrentPlayback: Bool {
        presentationSessionID == generation &&
        presentationGeneration == generation &&
        presentationEpisodeID == currentEpisode?.id &&
        presentationEngineID == activePlaybackEngineID
    }

    /// Rejects UIKit callbacks captured by a previous presentation transaction.
    public func isCurrentPlaybackPresentation(
        sessionID: Int,
        episodeID: String,
        engineID: String,
        presentationGeneration expectedPresentationGeneration: Int
    ) -> Bool {
        sessionID == generation &&
        episodeID == currentEpisode?.id &&
        engineID == activePlaybackEngineID &&
        presentationSessionID == sessionID &&
        presentationEpisodeID == episodeID &&
        presentationEngineID == engineID &&
        presentationGeneration == expectedPresentationGeneration
    }
    public var isUsingCustomMP4Engine: Bool { customMP4Engine != nil }
    public var playbackIsActivelyPlaying: Bool {
        if let customMP4Engine {
            return isPlaying || customMP4Engine.mediaClock.rate > 0
        }
        return avPlayer.rate > 0
    }
    /// Shared engine-independent clock used by synchronized overlays.
    public var playbackMediaClock: PlaybackMediaClock { activePlaybackEngine.mediaClock }
    /// Asset usable for thumbnail extraction on both CustomMP4Engine and AVPlayer paths.
    public var currentSeekThumbnailAsset: AVAsset? { currentAsset ?? avPlayer.currentItem?.asset }
    public var onProgress: ((ProgressSnapshot) -> Void)?
    private func resetPlaybackPresentationState(
        sessionID: Int,
        episodeID: String,
        reason: String
    ) {
        firstFrameCommitted = false
        videoPresentationAttached = false
        videoPresentationBoundsValid = false
        videoPresentationLayoutCommitted = false
        presentationSessionID = sessionID
        presentationGeneration = sessionID
        presentationEpisodeID = episodeID
        presentationEngineID = nil
        lastDanmakuBoundClockID = nil
        lastDanmakuRendererID = nil
        lastDanmakuRendererBindingState = "unobserved"
        recordPlaybackTelemetry(
            "PLAYBACK_PRESENTATION_RESET sessionID=\(sessionID) episodeID=\(episodeID) reason=\(reason)"
        )
    }

    private func bindPlaybackPresentationIdentity(sessionID: Int, episodeID: String) {
        let engineID = activePlaybackEngineID
        if presentationSessionID != sessionID ||
           presentationEpisodeID != episodeID ||
           presentationEngineID != engineID {
            firstFrameCommitted = false
            videoPresentationAttached = false
            videoPresentationBoundsValid = false
            videoPresentationLayoutCommitted = false
            lastDanmakuBoundClockID = nil
            lastDanmakuRendererID = nil
            lastDanmakuRendererBindingState = "unobserved"
        }
        presentationSessionID = sessionID
        presentationGeneration = sessionID
        presentationEpisodeID = episodeID
        presentationEngineID = engineID
    }

    public func updateVideoPresentationState(
        attached: Bool,
        bounds: CGRect,
        layoutCommitted: Bool,
        sessionID: Int,
        episodeID: String,
        engineID: String,
        presentationGeneration: Int
    ) {
        guard isCurrentPlaybackPresentation(
            sessionID: sessionID,
            episodeID: episodeID,
            engineID: engineID,
            presentationGeneration: presentationGeneration
        ) else { return }
        let validBounds = bounds.width.isFinite && bounds.height.isFinite &&
            bounds.width > 1 && bounds.height > 1
        guard videoPresentationAttached != attached ||
              videoPresentationBoundsValid != (attached && validBounds) ||
              videoPresentationLayoutCommitted != layoutCommitted else { return }
        videoPresentationAttached = attached
        videoPresentationBoundsValid = attached && validBounds
        videoPresentationLayoutCommitted = layoutCommitted
        recordPlaybackTelemetry(
            "PLAYBACK_PRESENTATION_STATE sessionID=\(sessionID) episodeID=\(episodeID) engineID=\(engineID) " +
            "attached=\(attached) boundsValid=\(attached && validBounds) layoutCommitted=\(layoutCommitted) " +
            "bounds=\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))"
        )
    }

    public func commitPlaybackFirstFrame(
        sessionID: Int,
        episodeID: String,
        engineID: String,
        presentationGeneration: Int,
        source: String
    ) {
        guard isCurrentPlaybackPresentation(
            sessionID: sessionID,
            episodeID: episodeID,
            engineID: engineID,
            presentationGeneration: presentationGeneration
        ) else { return }
        guard !firstFrameCommitted else { return }
        firstFrameCommitted = true
        customMP4Engine?.markFirstFrameCommitted()
        recordPlaybackTelemetry(
            "PLAYBACK_FIRST_FRAME_COMMITTED sessionID=\(sessionID) episodeID=\(episodeID) engineID=\(engineID) " +
            "source=\(source) presentationReady=true physicalScanout=not-claimed"
        )
    }

    public func reportDanmakuClockBinding(
        clock: PlaybackMediaClock,
        sessionID: Int,
        episodeID: String,
        engineID: String,
        generation: Int,
        rendererID: String,
        bindReason: String
    ) {
        guard sessionID == self.generation,
              episodeID == currentEpisode?.id,
              engineID == activePlaybackEngineID,
              generation == danmakuGeneration else { return }
        let activeClock = activePlaybackEngine.mediaClock
        let danmakuClockID = String(describing: ObjectIdentifier(clock))
        let playbackClockID = String(describing: ObjectIdentifier(activeClock))
        let matches = danmakuClockID == playbackClockID
        lastDanmakuBoundClockID = danmakuClockID
        lastDanmakuRendererID = rendererID
        lastDanmakuRendererBindingState = "bound"
        recordPlaybackTelemetry(
            "DANMAKU_CLOCK_BIND sessionID=\(sessionID) episodeID=\(episodeID) generation=\(generation) " +
            "rendererID=\(rendererID) engineID=\(activePlaybackEngineID) danmakuClockID=\(danmakuClockID) " +
            "playbackClockID=\(playbackClockID) danmakuClockMatchesPlayback=\(matches) bindReason=\(bindReason)"
        )
    }

    public func reportDanmakuClockUnbinding(
        clock: PlaybackMediaClock,
        sessionID: Int,
        episodeID: String,
        engineID: String,
        generation: Int,
        rendererID: String,
        unbindReason: String
    ) {
        guard sessionID == self.generation,
              episodeID == currentEpisode?.id,
              engineID == activePlaybackEngineID,
              generation == danmakuGeneration,
              lastDanmakuRendererID == rendererID else { return }
        let activeClock = activePlaybackEngine.mediaClock
        let danmakuClockID = String(describing: ObjectIdentifier(clock))
        let playbackClockID = String(describing: ObjectIdentifier(activeClock))
        guard danmakuClockID == playbackClockID else { return }
        lastDanmakuRendererBindingState = "unbound"
        recordPlaybackTelemetry(
            "DANMAKU_CLOCK_UNBIND sessionID=\(sessionID) episodeID=\(episodeID) generation=\(generation) " +
            "rendererID=\(rendererID) engineID=\(engineID) danmakuClockID=\(danmakuClockID) " +
            "playbackClockID=\(playbackClockID) danmakuClockMatchesPlayback=true " +
            "unbindReason=\(unbindReason)"
        )
    }

    public var onDiagnostic: ((String) -> Void)?
    public var onTelemetry: ((String) -> Void)?
    public var currentSeriesID: String? { currentSeries?.id }

    /// Active engine and fallback state are reported from the route decision.
    /// Until a real CustomMP4Engine is registered, automatic MP4 safely stays on AVPlayer.
    public var playbackEngineDiagnostic: String {
        let contentType: PlaybackContentType
        if currentStreamIsHLS == true {
            contentType = .hls
        } else if currentStreamIsHLS == false {
            contentType = .progressiveMP4
        } else {
            contentType = .unsupported
        }
        let decision = PlaybackEngineRouter.route(
            contentType: contentType,
            policy: labConfig.enginePolicy,
            customEngineEligible: customMP4Engine != nil,
            failureReason: customEngineFallbackReason
        )
        let active: String
        if customMP4Engine != nil {
            active = "BeixiaoguoPlaybackCore"
        } else if avPlayer.currentItem != nil {
            active = "AVPlayer"
        } else if isLoading {
            active = "NO_ACTIVE_ENGINE(starting-or-fallback-pending)"
        } else {
            active = "NO_ACTIVE_ENGINE"
        }
        let fallback = customMP4Engine == nil
            ? (decision.fallbackReason?.rawValue ?? "customEngineUnavailable")
            : "none"
        let detail = customEngineFallbackDetail.map { ", fallbackDetail=\($0)" } ?? ""
        return "policy=\(labConfig.enginePolicy.rawValue), active=\(active), fallbackReason=\(fallback)\(detail)"
    }

    public var completePlaybackDiagnosticReport: String {
        (playbackDiagnosticSnapshot() + [playbackTelemetryReport]).joined(separator: "\n")
    }

    public var currentBufferAheadSeconds: Double? {
        // loadedTimeRanges belong to AVPlayerItem; the custom engine exposes
        // decoded-frame queue depth separately and must not reuse this value.
        guard customMP4Engine == nil, let item = avPlayer.currentItem else { return nil }
        let seconds = avPlayer.currentTime().seconds
        let current = seconds.isFinite ? seconds : position
        guard current.isFinite else { return nil }
        let ranges: [(start: Double, end: Double)] = item.loadedTimeRanges.compactMap { value in
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = start + range.duration.seconds
            guard start.isFinite, end.isFinite, end >= start else { return nil }
            return (start, end)
        }.sorted { $0.start < $1.start }
        guard var contiguousEnd = ranges.first(where: {
            $0.start <= current + 0.05 && $0.end >= current - 0.05
        })?.end else { return nil }
        for range in ranges where range.start <= contiguousEnd + 0.05 && range.end > contiguousEnd {
            contiguousEnd = range.end
        }
        return max(0, contiguousEnd - current)
    }

    private func physicalFootprintDiagnostic() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let status = withUnsafeMutablePointer(to: &info) { infoPointer in
            infoPointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(
                    mach_task_self_,
                    task_flavor_t(TASK_VM_INFO),
                    $0,
                    &count
                )
            }
        }
        guard status == KERN_SUCCESS else {
            return "UNKNOWN(task_info_status=\(status))"
        }
        return String(format: "%.1f MiB", Double(info.phys_footprint) / 1_048_576.0)
    }

    public func playbackDiagnosticSnapshot() -> [String] {
        let item = avPlayer.currentItem
        let itemStatus = customMP4Engine != nil
            ? "not-attached(custom-engine-first)"
            : (item.map { String(describing: $0.status) } ?? "no-item")
        let fastForward = item.map { value in
            value.status == .readyToPlay ? String(value.canPlayFastForward) : "UNKNOWN(not-ready)"
        } ?? "UNKNOWN(no-item)"
        let likelyToKeepUp = item.map { value in
            value.status == .readyToPlay ? String(value.isPlaybackLikelyToKeepUp) : "UNKNOWN(not-ready)"
        } ?? "UNKNOWN(no-item)"
        let bufferEmpty = item.map { value in
            value.status == .readyToPlay ? String(value.isPlaybackBufferEmpty) : "UNKNOWN(not-ready)"
        } ?? "UNKNOWN(no-item)"
        let bufferFull = item.map { value in
            value.status == .readyToPlay ? String(value.isPlaybackBufferFull) : "UNKNOWN(not-ready)"
        } ?? "UNKNOWN(no-item)"
        let algorithm = item.map { String(describing: $0.audioTimePitchAlgorithm) } ?? "UNKNOWN(no-item)"
        let bufferAhead = currentBufferAheadSeconds.map { String(format: "%.2f sec", $0) } ?? "UNKNOWN(no-contiguous-range)"
        let activeCache: String
        if let progress = activeCacheProgress {
            activeCache = "\(progress.cachedBytes)/\(progress.totalBytes) bytes; isComplete=\(progress.isComplete); targetBytes=\(progress.targetBytes)"
        } else {
            activeCache = "UNKNOWN(activeCacheProgress=nil; not 0%)"
        }
        let activeMediaClock = activePlaybackEngine.mediaClock
        let playbackClockTime = activeMediaClock.currentTime.seconds
        let playbackClockRate = activeMediaClock.rate
        let playbackClockPaused = activeMediaClock.isPaused
        let playbackClockID = String(describing: ObjectIdentifier(activeMediaClock))
        let danmakuClockID = lastDanmakuBoundClockID ?? "UNOBSERVED(no-renderer-bind-event)"
        let danmakuClockMatchesPlayback = lastDanmakuRendererBindingState == "bound"
            ? String(lastDanmakuBoundClockID == playbackClockID)
            : "UNKNOWN(renderer-state=\(lastDanmakuRendererBindingState))"
        let accessLog: String
        if let event = item?.accessLog()?.events.last {
            accessLog = "observedBitrate=\(Int(event.observedBitrate))bps, stalls=\(event.numberOfStalls), droppedVideoFrames=\(event.numberOfDroppedVideoFrames)"
        } else {
            accessLog = "nil (custom resource scheme may not expose AVPlayer access log)"
        }
        let stream = currentStreamIsHLS.map { $0 ? "HLS" : "Range/MP4" } ?? "UNKNOWN"
        let customMetrics: [String]
        if let customMP4Engine {
            let runtimeHardware = customMP4Engine.hardwareAccelerationEnabled.map { String($0) } ?? "UNKNOWN(runtime property unavailable)"
            customMetrics = [
                "customCodec=\(customMP4Engine.videoCodecIdentifier), audioCodec=\(customMP4Engine.audioCodecIdentifier ?? "none")",
                "customDecodeFPS=\(customVideoDecodeFPS), rendererEnqueueFPS=\(customRendererEnqueueFPS), droppedDecodedFrames=\(customMP4Engine.droppedDecodedVideoFrames), droppedDecodedFramesSource=displaySchedulerSkippedOlderDuePresentationFrames(not-VideoToolbox-decode-failure)",
                "decodedQueue=\(customMP4Engine.bufferedDecodedVideoFrames), decodedVideoQueueCapacity=\(customMP4Engine.decodedVideoQueueCapacity), peakDecodedQueueFrames=\(customMP4Engine.peakBufferedDecodedVideoFrames), pendingCompressedSamples=\(customMP4Engine.pendingCompressedVideoSamples), submittedVideo=\(customMP4Engine.submittedVideoSamples), submittedAAC=\(customMP4Engine.submittedAudioSamples)",
                "hardwareCodecSupported=\(customMP4Engine.hardwareCodecSupported), runtimeHardwareAccelerated=\(runtimeHardware), hardwareState=\(customMP4Engine.hardwareDiagnosticDescription)",
                "customEngineState=\(customMP4Engine.playbackStateDiagnosticDescription)",
                "audioRendererStatus=\(customMP4Engine.audioRendererStatusDescription)",
                "audioRendererError=\(customMP4Engine.audioRendererErrorDescription ?? "none")",
                "displayLayerStatus=\(customMP4Engine.displayLayerStatusDescription)",
                "synchronizerTime=\(customMP4Engine.synchronizerTimeSeconds)",
                "audioTimePitchAlgorithm=\(String(describing: customMP4Engine.audioPitchAlgorithm))",
                "AV_sync_offset_ms=UNKNOWN(no independent audio/video renderer clock measurement)"
            ]
        } else {
            customMetrics = [
                "customCodec=UNKNOWN(not-active), resolution=UNKNOWN(not-active), sourceFPS=UNKNOWN(not-active), VT_hardwareDecode=UNKNOWN(not-active)",
                "customDecodeFPS=UNKNOWN(not-active), rendererEnqueueFPS=UNKNOWN(not-active), droppedDecodedFrames=UNKNOWN(not-active), AV_sync_offset_ms=UNKNOWN(not-active)",
                "audioRendererStatus=UNKNOWN(not-active)",
                "audioRendererError=UNKNOWN(not-active)",
                "displayLayerStatus=UNKNOWN(not-active)",
                "synchronizerTime=UNKNOWN(not-active)"
            ]
        }
        var snapshot = [
            "episode=\(currentEpisode.map { String($0.number) } ?? "UNKNOWN"), stream=\(stream), itemStatus=\(itemStatus)",
            "playbackEngine=\(playbackEngineDiagnostic)",
            "danmakuEnabled=\(showDanmaku), danmakuCount=\(danmaku.count), danmakuGeneration=\(danmakuGeneration), danmakuRevision=\(danmakuRevision), danmakuLoadStatus=\(danmakuLoadStatus), danmakuRequestID=\(danmakuRequestID), danmakuTaskActive=\(danmakuTask != nil)",
            "danmakuOverlayGate=\(danmakuOverlayGateDiagnostic)",
            "danmakuRender=\(danmakuRenderDiagnostic)",
            "sessionID=\(generation), presentationSessionID=\(presentationSessionID), presentationGeneration=\(presentationGeneration), presentationEpisodeID=\(presentationEpisodeID ?? "none"), presentationEngineID=\(presentationEngineID ?? "none"), firstFrameCommitted=\(firstFrameCommitted), videoPresentationAttached=\(videoPresentationAttached), videoPresentationBoundsValid=\(videoPresentationBoundsValid), videoPresentationLayoutCommitted=\(videoPresentationLayoutCommitted)",
            "danmakuClockTime=UNKNOWN(view-private-clock), playbackClockTime=\(playbackClockTime), playbackClockRate=\(playbackClockRate), playbackClockPaused=\(playbackClockPaused), danmakuRendererClockID=\(danmakuClockID), playbackClockID=\(playbackClockID), danmakuClockBindingState=\(lastDanmakuRendererBindingState), danmakuClockMatchesPlayback=\(danmakuClockMatchesPlayback)",
            customMetrics.joined(separator: "; "),
            "mediaBodyDiskWritePolicy=RAM_RANGE_NO_INTENTIONAL_WRITE, actualObservedWrites=UNKNOWN(no device filesystem instrumentation)",
            "processPhysFootprint=\(physicalFootprintDiagnostic())",
            "targetSpeed=\(PlaybackSpeedFormatter.text(speed)), baseSpeed=\(PlaybackSpeedFormatter.text(baseSpeed)), activeEngineRate=\(PlaybackSpeedFormatter.text(activePlaybackEngine.mediaClock.rate)), avPlayerRate=\(PlaybackSpeedFormatter.text(avPlayer.rate)), timeControlStatus=\(String(describing: avPlayer.timeControlStatus)), reasonForWaitingToPlay=\(avPlayer.reasonForWaitingToPlay.map { String(describing: $0) } ?? "nil")",
            "automaticallyWaitsToMinimizeStalling=\(avPlayer.automaticallyWaitsToMinimizeStalling), canPlayFastForward=\(fastForward), isPlaybackLikelyToKeepUp=\(likelyToKeepUp), isPlaybackBufferEmpty=\(bufferEmpty), isPlaybackBufferFull=\(bufferFull)",
            "bufferAhead=\(bufferAhead), activeEpisodeCache=\(activeCache), audioTimePitchAlgorithm=\(algorithm)",
            "prewarmStatus=\(prewarmStatus), prewarmEnabled=\(labConfig.prewarmEnabled), mediaPrefetchEnabled=\(labConfig.mediaPrefetchEnabled), effectiveRamBudgetMiB=\(effectiveRamBudgetMiB), prewarmedBytes=\(prewarmedBytes), retainedEpisodes=\(retainedEpisodes.map(String.init).joined(separator: ",")), prewarmEpisodes=\(prewarmEpisodes.map(String.init).joined(separator: ","))",
            "transitionMode=\(labConfig.transitionMode.rawValue), transitionStatus=\(transitionStatus), lastSwitchLatencyMs=\(lastSwitchLatencyMs.map { String($0) } ?? "UNKNOWN")",
            "startupExperiment=\(startupExperimentMode.rawValue), audioPitchExperiment=\(audioPitchExperimentMode.rawValue), accessLog=\(accessLog)",
            "Range offset classification is heuristic only; it does not prove AVFoundation I-frame-only playback."
        ]
#if os(iOS)
        if #available(iOS 16.0, *) { snapshot.append("defaultRate=\(avPlayer.defaultRate)") }
        else { snapshot.append("defaultRate=NOT_AVAILABLE_ON_iOS15") }
#endif
        return snapshot
    }

    public var playbackTelemetryReport: String {
        playbackTelemetryEvents.isEmpty
            ? "暂无播放时序采样（MP4 Range 采样仅适用于 StreamLoader；HLS 没有该类数据）"
            : playbackTelemetryEvents.joined(separator: "\n")
    }

    private let client: OpenhongguoClient?
    private var currentSeries: Series?
    private var episodeList: [Episode] = []
    private var activeLoader: StreamLoader?
    private var currentPlaybackResult: PlaybackResult?
    private var currentStreamURL: String?
    private var currentAsset: AVURLAsset?
    /// Candidate item is created for safe fallback but is not attached while the custom engine is active.
    private var fallbackAVPlayerItem: AVPlayerItem?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var playerStatusObservation: NSKeyValueObservation?
    private var defaultRateObservation: NSKeyValueObservation?
    private var preferredQuality: String?
    private var generation = 0
    private var loadEpisodeRequestID = 0
    private var seekRequestID = 0
    private var pendingDismissTeardownTask: Task<Void, Never>?
    private var pendingDismissTeardownGeneration = 0
    private var pendingStandbyCleanupTask: Task<Void, Never>?
    private var danmakuTask: Task<Void, Never>?
    private var danmakuRequestID = 0
    private var danmakuLoadStatus = "idle"
    private var prewarmTask: Task<Void, Never>?
    private var prewarmTaskID: UUID?
    private var prefetchLoaders: [Int: StreamLoader] = [:]
    private var prefetchedResults: [Int: PlaybackResult] = [:]
    private var prefetchedResultTimestamps: [Int: Date] = [:]
    private let prefetchedResultTTL: TimeInterval = 20 * 60
    private var prefetchedStreamURLs: [Int: String] = [:]
    private var prefetchedAssets: [Int: AVURLAsset] = [:]
    private var currentVideoOutput: AVPlayerItemVideoOutput?
    private weak var currentVideoOutputItem: AVPlayerItem?
    private var prefetchedPreviews: [Int: CGImage] = [:]
    private var previewGenerators: [Int: AVAssetImageGenerator] = [:]
    private var warmedPreviewAssets: [Int: AVURLAsset] = [:]
    private var previewExtractionAllowedGeneration: Int?
    private static let previewCIContext = CIContext(options: [.useSoftwareRenderer: false])
    private var labConfig = PlaybackLabConfig.preset(.balanced)
    @Published public private(set) var transitionStatus = "经典模式（不提前衔接）"
    @Published public private(set) var lastSwitchLatencyMs: Int?
    @Published public private(set) var lastTransitionWasAuto = false
    @Published public private(set) var isSeamlessStandbyPromoting = false
    private var preparedTransition: PreparedEpisodeTransition?
    private var transitionWatcherTask: Task<Void, Never>?
    private var transitionPrepareInFlight = false
    private var transitionPrepareGeneration = 0
    private var transitionPreparingTargetIndex: Int?
    private var transitionRelayDisabledForEpisodeID: String?
    private var transitionStartUptime: TimeInterval?
    private var transitionNoNextEpisodeID: String?
    private var transitionRetryAfterUptime: TimeInterval = 0
    private var lastProgressWriteSecond: Double = -Double.infinity
    private var playbackTelemetryEvents: [String] = []
    private let telemetryDateFormatter = ISO8601DateFormatter()
    private weak var metadataLoggedItem: AVPlayerItem?
    private weak var audioPitchExperimentItem: AVPlayerItem?
    private var audioPitchBaselineAlgorithm: AVAudioTimePitchAlgorithm = .timeDomain
    private var sceneIsBackgrounded = false
    private var shouldResumeAfterBackground = false
    private var isRecoveringCustomRenderer = false
    private var customRendererRecoveryCount = 0
    private var customRendererRecoveryWindowStart: TimeInterval = 0
#if os(iOS)
    private var shouldResumeAfterInterruption = false
    private var audioInterruptionObserver: NSObjectProtocol?
    private var audioRouteChangeObserver: NSObjectProtocol?
#endif

    // A wall-clock sampler is independent of AVPlayer's media-time observer, so it
    // continues to capture buffering/waiting while high-rate playback is stalled.
    private var highRateDiagnosticTimer: DispatchSourceTimer?
    private var highRateSampleTracker = PlaybackRateSampler()

    deinit {
#if os(iOS)
        if let audioInterruptionObserver {
            NotificationCenter.default.removeObserver(audioInterruptionObserver)
        }
        if let audioRouteChangeObserver {
            NotificationCenter.default.removeObserver(audioRouteChangeObserver)
        }
#endif
        defaultRateObservation?.invalidate()
        highRateDiagnosticTimer?.setEventHandler {}
        highRateDiagnosticTimer?.cancel()
        prewarmTask?.cancel()
        transitionWatcherTask?.cancel()
        danmakuTask?.cancel()
    }

    init(client: OpenhongguoClient?) {
        self.client = client
        effectiveRamBudgetMiB = PlaybackLabConfig.effectiveRuntimeBudgetMiB(configuredMiB: labConfig.ramLimitMiB)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.allowsExternalPlayback = true
#if os(iOS)
        avPlayer.usesExternalPlaybackWhileExternalScreenIsActive = true
        if #available(iOS 16.0, *) {
            avPlayer.defaultRate = speed
            defaultRateObservation = avPlayer.observe(\.defaultRate, options: [.initial, .new]) { [weak self] player, _ in
                let observedRate = player.defaultRate
                Task { @MainActor [weak self, weak player] in
                    guard let self, let player,
                          observedRate.isFinite,
                          observedRate > 0,
                          abs(player.defaultRate - observedRate) < 0.001,
                          self.doubleSpeedState == .off,
                          abs(self.speed - observedRate) > 0.001 else { return }
                    self.selectSpeed(observedRate)
                }
            }
        }
#endif
#if os(iOS)
        audioInterruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            Task { @MainActor [weak self] in self?.handleAudioSessionInterruption(note) }
        }
        audioRouteChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            Task { @MainActor [weak self] in self?.handleAudioRouteChange(note) }
        }
#endif
    }

    /// The app forwards scene transitions here. A CustomMP4 timeline is
    /// paused when the app backgrounds without native PiP; active PiP remains
    /// driven by its background-safe display timer.
    public func applicationDidEnterBackground() {
        guard !sceneIsBackgrounded else { return }
        sceneIsBackgrounded = true
        saveProgress()
        if preparedTransition?.mode == .dualRelay {
            let pipKeepsPlaybackAlive =
                isCustomSampleBufferPiPActive ||
                isCustomSampleBufferPiPStarting ||
                isAVPlayerPiPActive
            if pipKeepsPlaybackAlive {
                if let sourceEpisodeID = currentEpisode?.id {
                    transitionRelayDisabledForEpisodeID = sourceEpisodeID
                }
                clearTransitionState(
                    status: "后台 PiP 保护：双核已释放，降级方案 A",
                    preserveLoaderToPrefetch: true
                )
                startTransitionWatcher()
            } else {
                clearTransitionState(
                    status: "进入后台：已释放双核副引擎",
                    preserveLoaderToPrefetch: true
                )
            }
        }
        guard customMP4Engine != nil,
              !isCustomSampleBufferPiPActive,
              !isCustomSampleBufferPiPStarting else { return }
        shouldResumeAfterBackground = playbackIsActivelyPlaying
        if shouldResumeAfterBackground {
            customMP4Engine?.pause()
            lastTransitionWasAuto = false
            isPlaying = false
            sampleBufferPiPSession?.invalidatePlaybackState()
        }
    }

    public func applicationWillEnterForeground() {
        guard sceneIsBackgrounded else { return }
        sceneIsBackgrounded = false
        startTransitionWatcher()
        let resumeAfterBackground = shouldResumeAfterBackground
        shouldResumeAfterBackground = false
        guard let engine = customMP4Engine else {
            restartPrewarmIfNeeded()
            return
        }
        let rendererNeedsRecovery =
            engine.videoPipeline.videoRenderer.isFailed ||
            engine.videoPipeline.videoRenderer.requiresFlushToResumeDecoding
        if rendererNeedsRecovery {
            recoverCustomRendererAfterFailure(
                engine,
                reason: "foreground-renderer-needs-flush",
                resumeOverride: resumeAfterBackground ? true : nil
            )
            return
        }
        guard resumeAfterBackground else {
            restartPrewarmIfNeeded()
            return
        }
        do {
#if os(iOS)
            try activateAudioSessionForCustomPlayback()
#endif
            try engine.setRate(speed)
            try engine.resume()
            isPlaying = true
            sampleBufferPiPSession?.invalidatePlaybackState()
            onDiagnostic?("前台恢复：自研 MP4 解码器与共享时钟已重新预热")
            restartPrewarmIfNeeded()
        } catch {
            Task { @MainActor [weak self] in
                await self?.fallbackToAVPlayer(
                    reason: "CustomMP4Engine foreground resume failed: \(error.localizedDescription)",
                    routeReason: .customEngineInitializationFailed
                )
            }
        }
    }

#if os(iOS)
    private func handleAudioSessionInterruption(_ notification: Notification) {
        guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            lastTransitionWasAuto = false
            shouldResumeAfterInterruption = playbackIsActivelyPlaying
            guard shouldResumeAfterInterruption else { return }
            if let engine = customMP4Engine {
                engine.pause()
            } else {
                avPlayer.pause()
            }
            isPlaying = false
            sampleBufferPiPSession?.invalidatePlaybackState()
            onDiagnostic?("音频会话中断：已暂停当前播放")
        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            let shouldResume = shouldResumeAfterInterruption && options.contains(.shouldResume)
            shouldResumeAfterInterruption = false
            guard shouldResume else { return }
            if sceneIsBackgrounded && !isCustomSampleBufferPiPActive {
                shouldResumeAfterBackground = true
                return
            }
            if customMP4Engine != nil {
                do {
                    try activateAudioSessionForCustomPlayback()
                } catch {
                    Task { @MainActor [weak self] in
                        await self?.fallbackToAVPlayer(
                            reason: "Audio session activation failed after interruption: \(error.localizedDescription)",
                            routeReason: .customEngineInitializationFailed
                        )
                    }
                    return
                }
            }
            resumeAtSelectedSpeed(path: "audio_interruption_ended")
            sampleBufferPiPSession?.invalidatePlaybackState()
            restartPrewarmIfNeeded()
            onDiagnostic?("音频会话中断结束：按系统 shouldResume 恢复播放")
        @unknown default:
            shouldResumeAfterInterruption = false
        }
    }

    private func handleAudioRouteChange(_ notification: Notification) {
        let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        guard let rawReason,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
              reason == .oldDeviceUnavailable else { return }

        // Do not resume automatically after a headset/output device is removed.
        lastTransitionWasAuto = false
        shouldResumeAfterInterruption = false
        shouldResumeAfterBackground = false
        if let engine = customMP4Engine {
            engine.pause()
        } else {
            avPlayer.pause()
        }
        isPlaying = false
        sampleBufferPiPSession?.invalidatePlaybackState()
        onDiagnostic?("音频输出设备已移除：为避免外放惊扰，已暂停播放")
    }
#endif

    public func play(
        series: Series,
        episodes: [Episode],
        at index: Int,
        resumeAt: Double = 0,
        album: Album? = nil
    ) async {
        clearTransitionState(status: "新剧集播放")
        lastTransitionWasAuto = false
        transitionStartUptime = nil
        guard episodes.indices.contains(index), episodes[index].playable else {
            errorMessage = "这一集暂时不可播放"
            onDiagnostic?("播放请求拒绝：index=\(index)，集数不存在或不可播放")
            return
        }
        await awaitPendingDismissTeardown()
        if currentEpisode != nil { saveProgress() }
        avPlayer.pause()
        cancelPrewarmTask()
        activeLoader?.cancelPreload()

        if currentSeries?.id != series.id {
            releaseAllPrefetches(clearActive: true)
            currentAsset?.cancelLoading()
            currentAsset = nil
            activeLoader?.invalidate()
            activeLoader = nil
            currentPlaybackResult = nil
            currentStreamURL = nil
        }

        let safeResumeAt = max(0, resumeAt.isFinite ? resumeAt : 0)
        currentSeries = series
        episodeList = episodes
        currentEpisodes = episodes
        currentAlbum = album
        currentSeriesCoverURL = series.coverUrl
        currentSeriesSubtitle = series.rightText
        currentEpisode = nil
        currentTitle = series.title
        currentIndex = index
        availableDefinitions = []
        currentDefinition = ""
        position = safeResumeAt
        duration = 0
        isPresented = true
        completionMessage = nil
        await loadEpisode(at: index, resumeAt: safeResumeAt, saveCurrentProgress: false)
    }

    public func setAVPlayerPictureInPictureActive(_ active: Bool) {
        guard isAVPlayerPiPActive != active else { return }
        isAVPlayerPiPActive = active
        onDiagnostic?("AVPLAYER_PIP_STATE active=\(active)")
        if active {
            restartPrewarmIfNeeded()
        }
    }

    /// Stops at the authoritative end-of-stream callback rather than polling the last second of media time.
    public func setStopAtEpisodeEnd(_ enabled: Bool) {
        stopAtEpisodeEnd = enabled
        sleepTimerDidFire = false
        if enabled {
            clearTransitionState(status: "播完本集定时已开启，已取消提前衔接", preserveLoaderToPrefetch: true)
        } else if currentEpisode != nil,
                  playbackEndHandledGeneration != generation,
                  labConfig.transitionMode != .classic,
                  transitionWatcherTask == nil {
            startTransitionWatcher()
        }
    }

    /// Anonymous identity changes invalidate prefetched SDK results and media objects, while preserving the active episode.
    public func invalidatePlaybackCacheAfterDeviceReset() {
        clearTransitionState(status: "匿名设备已更换，已重置下集预热", preserveLoaderToPrefetch: false)
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
        releaseAllPrefetches(clearActive: false)
        prewarmStatus = "匿名设备已更换，已清理后续集预热缓存"
        onDiagnostic?("匿名设备更换后已清理解析结果、媒体预热和预览缓存")
    }

    public func nextEpisode() {
        clearTransitionState(status: "手动切集", preserveLoaderToPrefetch: true)
        lastTransitionWasAuto = false
        transitionStartUptime = nil
        guard currentIndex + 1 < episodeList.count else {
            saveProgress()
            completionMessage = "已经播放到最后一集"
            sampleBufferPiPSession?.invalidatePlaybackState()
            return
        }
        Task { await loadEpisode(at: currentIndex + 1, resumeAt: 0) }
    }

    public func previousEpisode() {
        clearTransitionState(status: "手动切集", preserveLoaderToPrefetch: true)
        lastTransitionWasAuto = false
        transitionStartUptime = nil
        guard currentIndex > 0 else { return }
        Task { await loadEpisode(at: currentIndex - 1, resumeAt: 0) }
    }

    public func playEpisode(at index: Int) {
        guard episodeList.indices.contains(index) else { return }
        clearTransitionState(status: "手动选集", preserveLoaderToPrefetch: true)
        lastTransitionWasAuto = false
        transitionStartUptime = nil
        let resume = currentEpisode?.id == episodeList[index].id ? position : 0
        Task { await loadEpisode(at: index, resumeAt: resume) }
    }

    /// Keep the v1.0.37 permanent BGRA output on iOS 16+; iOS 15 attaches NV12 only during a swipe.
    public func beginVideoFrameCapture() {
        // CustomMP4Engine retains one latest enqueued frame for a bounded preview;
        // a swipe must not permanently move the active episode to AVPlayer.
        if customMP4Engine != nil { return }
        if #available(iOS 16.0, *) { return }
        guard currentVideoOutput == nil, let item = avPlayer.currentItem else { return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        item.add(output)
        currentVideoOutput = output
        currentVideoOutputItem = item
    }

    /// Keep the permanent iOS 16+ output attached; remove only the temporary iOS 15 output.
    public func endVideoFrameCapture() {
        if customMP4Engine != nil { return }
        if #available(iOS 16.0, *) { return }
        guard let output = currentVideoOutput else {
            currentVideoOutputItem = nil
            return
        }
        currentVideoOutputItem?.remove(output)
        currentVideoOutput = nil
        currentVideoOutputItem = nil
    }

    /// Capture the currently displayed frame for the outgoing transition slot.
    /// Reduce the pixel buffer before CGImage creation to cap transient memory.
    public func captureCurrentVideoFrame() -> CGImage? {
        if let engine = customMP4Engine,
           let frame = engine.latestEnqueuedVideoFrame {
            return Self.makePreviewImage(from: CIImage(cvImageBuffer: frame.imageBuffer))
                ?? currentEpisodePreview
        }
        guard let output = currentVideoOutput,
              let item = avPlayer.currentItem,
              currentVideoOutputItem === item else {
            return currentEpisodePreview
        }
        let itemTime = avPlayer.currentTime()
        guard itemTime.isValid, itemTime.seconds.isFinite,
              let pixelBuffer = output.copyPixelBuffer(
                forItemTime: itemTime,
                itemTimeForDisplay: nil
              ) else {
            return currentEpisodePreview
        }

        var image = CIImage(cvPixelBuffer: pixelBuffer)
        if let transform = item.asset.tracks(withMediaType: .video).first?.preferredTransform {
            image = image.transformed(by: transform)
        }
        return Self.makePreviewImage(from: image) ?? currentEpisodePreview
    }

    /// Keep an outgoing snapshot when no decoded first-frame image exists yet.
    public func retainEpisodePreview(_ image: CGImage?, at index: Int) {
        guard let image, episodeList.indices.contains(index) else { return }
        if prefetchedPreviews[index] == nil {
            prefetchedPreviews[index] = image
        }
        pruneEpisodePreviews()
    }

    /// Pure window calculation used by preview pruning and regression tests.
    static func episodePreviewWindowIndices(currentIndex: Int, episodeCount: Int) -> [Int] {
        guard episodeCount > 0, currentIndex >= 0, currentIndex < episodeCount else { return [] }
        return Array(max(0, currentIndex - 1)..<min(episodeCount, currentIndex + 2))
    }

    private static func makePreviewImage(from image: CIImage) -> CGImage? {
        let extent = image.extent.standardized
        guard extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else { return nil }

        let normalized = image.transformed(
            by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        )
        let scale = min(
            CGFloat(1),
            min(CGFloat(540) / extent.width, CGFloat(960) / extent.height)
        )
        let scaled = normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return previewCIContext.createCGImage(scaled, from: scaled.extent.integral)
    }

    public func consumeAutoNextChromeSuppression() {
        lastTransitionWasAuto = false
    }

    public func changeQuality(to definition: String) {
        lastTransitionWasAuto = false
        guard currentDefinition != definition, currentSeries != nil else { return }
        preferredQuality = definition
        clearTransitionState(status: "切换清晰度，已重置下集预热", preserveLoaderToPrefetch: false)
        releaseAllPrefetches(clearActive: false)
        Task { await loadEpisode(at: currentIndex, resumeAt: position) }
    }

    public func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        seekRequestID &+= 1
        let requestID = seekRequestID
        let wasPlaying = playbackIsActivelyPlaying
        Task { @MainActor [weak self] in
            guard let self, self.seekRequestID == requestID else { return }
            _ = await self.seekAndWait(to: seconds)
            guard self.seekRequestID == requestID else { return }
            if wasPlaying { self.resumePlayback() }
        }
    }

    public func seekAndWait(to seconds: Double) async -> Bool {
        guard seconds.isFinite else { return false }
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        if let engine = customMP4Engine {
            let requestGeneration = generation
            let outcome = await engine.seekWithOutcome(to: time)
            guard requestGeneration == generation, customMP4Engine === engine else { return false }
            switch outcome {
            case .completed:
                position = max(0, seconds)
                isPlaying = !engine.isUserPaused
                sampleBufferPiPSession?.invalidatePlaybackState()
                if position - lastProgressWriteSecond >= 8 { saveProgress(at: position) }
                return true
            case .superseded:
                // A newer request owns the custom engine; never interpret this
                // expected latest-wins result as a decoder failure.
                return false
            case .failed:
                await fallbackToAVPlayer(
                    reason: "CustomMP4Engine seek/rebuild failed",
                    routeReason: .customEngineInitializationFailed,
                    targetTime: time,
                    resume: false
                )
                guard requestGeneration == generation,
                      errorMessage == nil,
                      avPlayer.currentItem != nil else { return false }
                // fallbackToAVPlayer already placed AVPlayer at the requested time.
                // Do not perform a second AVPlayer seek or report success after a failed fallback.
                return true
            }
        }
        let completed = await seekAVPlayer(to: time)
        if completed {
            position = max(0, seconds)
            if position - lastProgressWriteSecond >= 8 { saveProgress(at: position) }
        }
        return completed
    }

    public func startCustomSampleBufferPiP() -> Bool {
        ensureCustomSampleBufferPiPSession(startImmediately: true)
    }

    /// Build and retain the content source as soon as the custom display layer is
    /// mounted. This does not start PiP; the user still owns the explicit action.
    private func prepareCustomSampleBufferPiPSessionIfNeeded() {
        _ = ensureCustomSampleBufferPiPSession(startImmediately: false)
    }

    private func teardownCustomSampleBufferPiPSession(clearDisplayLayer: Bool) {
        sampleBufferPiPDisplayPump.stop()
        if let session = sampleBufferPiPSession {
            session.onActiveStateChanged = nil
            session.onAvailabilityChanged = nil
            session.onFailure = nil
            session.stop()
        }
        sampleBufferPiPSession = nil
        sampleBufferPiPLayer = nil
        retainedCustomPiPContext = nil
        isCustomSampleBufferPiPActive = false
        isCustomSampleBufferPiPStarting = false
        if clearDisplayLayer {
            sampleBufferDisplayLayer = nil
            sampleBufferPresentationSize = nil
        }
    }

    private func ensureCustomSampleBufferPiPSession(startImmediately: Bool) -> Bool {
        guard let engine = customMP4Engine else { return false }
        activeCustomEngineBox.set(
            engine,
            sessionID: generation,
            episodeID: currentEpisode?.id ?? "UNKNOWN",
            presentationGeneration: presentationGeneration,
            engineID: activePlaybackEngineID
        )

        if let existing = sampleBufferPiPSession {
            if sampleBufferPiPLayer === engine.videoDisplayLayer {
                existing.invalidatePlaybackState()
                if existing.isPictureInPictureActive { return true }
                guard startImmediately else { return true }
                let accepted = existing.start()
                isCustomSampleBufferPiPStarting = accepted
                return accepted
            }
            // An active content source cannot migrate to a different display layer.
            // Refuse replacement rather than silently destroying the current PiP.
            if existing.isPictureInPictureActive ||
               isCustomSampleBufferPiPActive ||
               isCustomSampleBufferPiPStarting {
                onDiagnostic?("SampleBuffer PiP render layer changed while active; refusing a destructive session replacement")
                return false
            }
            teardownCustomSampleBufferPiPSession(clearDisplayLayer: false)
        }

        let engineBox = activeCustomEngineBox
        let callbacks = SampleBufferPiPCallbacks(
            isPaused: {
                // A nil engine is a brief between-episode loading window, not a user pause.
                guard let currentEngine = engineBox.snapshot().engine else { return false }
                return currentEngine.isUserPaused || currentEngine.isAtEndOfStream
            },
            timeRange: {
                guard let currentEngine = engineBox.snapshot().engine else { return .invalid }
                let duration = currentEngine.duration
                return duration.isNumeric
                    ? CMTimeRange(start: .zero, duration: duration)
                    : .invalid
            },
            setPlaying: { [weak self] playing in
                Task { @MainActor [weak self] in
                    guard let self, self.customMP4Engine != nil else { return }
                    if playing {
                        self.resumePlayback(source: "pip")
                    } else {
                        self.pausePlayback(source: "pip")
                    }
                    self.sampleBufferPiPSession?.invalidatePlaybackState()
                }
            },
            skip: { [weak self] interval, completion in
                Task { @MainActor [weak self] in
                    guard let self, let currentEngine = self.customMP4Engine else {
                        completion()
                        return
                    }
                    let current = currentEngine.mediaClock.currentTime.seconds
                    let duration = currentEngine.duration.seconds
                    let delta = interval.seconds
                    guard current.isFinite, delta.isFinite else {
                        completion()
                        return
                    }
                    let target = duration.isFinite
                        ? min(max(0, current + delta), duration)
                        : max(0, current + delta)
                    _ = await self.seekAndWait(to: target)
                    self.sampleBufferPiPSession?.invalidatePlaybackState()
                    completion()
                }
            },
            renderSizeChanged: { [weak self] dimensions in
                Task { @MainActor [weak self] in
                    self?.onDiagnostic?("SampleBuffer PiP render size: \(dimensions.width)x\(dimensions.height)")
                }
            }
        )

        guard let session = SampleBufferPiPSession(
            displayLayer: engine.videoDisplayLayer,
            callbacks: callbacks
        ) else { return false }

        var lastPiPPublishedPosition = -Double.infinity
        var lastPiPPausedState = engine.mediaClock.isPaused
        var lastPiPEngineID = activePlaybackEngineID
        var lastFirstFrameCommitCheck: TimeInterval = 0

        session.onAvailabilityChanged = { [weak self, weak session] possible in
            Task { @MainActor [weak self, weak session] in
                guard let self, let session, self.sampleBufferPiPSession === session else { return }
                self.onDiagnostic?("SAMPLE_BUFFER_PIP_AVAILABILITY possible=\(possible) active=\(session.isPictureInPictureActive) starting=\(self.isCustomSampleBufferPiPStarting)")
            }
        }
        session.onActiveStateChanged = { [weak self, weak session] active in
            Task { @MainActor [weak self, weak session] in
                guard let self, let session,
                      self.sampleBufferPiPSession === session else { return }
                self.isCustomSampleBufferPiPStarting = false
                if active {
                    guard self.sampleBufferPiPLayer != nil else {
                        session.stop()
                        return
                    }
                    self.isCustomSampleBufferPiPActive = true
                    self.sampleBufferPiPDisplayPump.start(
                        tick: {
                            guard let tick = try engineBox.displayTick() else {
                                // Keep the timer/session alive while the next engine opens.
                                return
                            }
                            let seconds = tick.seconds
                            let resumed = tick.wasPaused && !tick.isPaused
                            let engineSwitched = lastPiPEngineID != tick.engineID

                            // A background PiP pump can be the only component calling displayTick.
                            // Commit the first frame here so startup watchdogs do not false-trigger.
                            if tick.hasEnqueuedFirstFrame && !tick.hasCommittedFirstFrame {
                                let now = ProcessInfo.processInfo.systemUptime
                                if now - lastFirstFrameCommitCheck >= 0.05 {
                                    lastFirstFrameCommitCheck = now
                                    Task { @MainActor [weak self, weak currentEngine = tick.engine] in
                                        guard let self, let currentEngine,
                                              self.customMP4Engine === currentEngine,
                                              self.generation == tick.sessionID,
                                              self.currentEpisode?.id == tick.episodeID else { return }
                                        let layer = currentEngine.videoDisplayLayer
                                        guard layer.status == .rendering && layer.error == nil else { return }
                                        self.commitPlaybackFirstFrame(
                                            sessionID: tick.sessionID,
                                            episodeID: tick.episodeID,
                                            engineID: tick.engineID,
                                            presentationGeneration: tick.presentationGeneration,
                                            source: "SampleBufferPiPDisplayPump.enqueue"
                                        )
                                    }
                                }
                            }

                            let shouldPublish = engineSwitched || (seconds.isFinite && (
                                !lastPiPPublishedPosition.isFinite ||
                                abs(seconds - lastPiPPublishedPosition) >= 0.25 ||
                                lastPiPPausedState != tick.isPaused ||
                                resumed
                            ))
                            lastPiPPausedState = tick.isPaused
                            lastPiPEngineID = tick.engineID
                            guard shouldPublish else { return }
                            if seconds.isFinite { lastPiPPublishedPosition = seconds }
                            Task { @MainActor [weak self, weak currentEngine = tick.engine] in
                                guard let self, let currentEngine,
                                      self.customMP4Engine === currentEngine,
                                      self.generation == tick.sessionID,
                                      self.currentEpisode?.id == tick.episodeID else { return }
                                if seconds.isFinite {
                                    let updatedPosition = max(0, seconds)
                                    self.position = max(0, updatedPosition)
                                    if updatedPosition - self.lastProgressWriteSecond >= 8 {
                                        self.saveProgress(at: updatedPosition)
                                    }
                                }
                                self.isPlaying = !tick.isPaused
                                if resumed || engineSwitched {
                                    self.sampleBufferPiPSession?.invalidatePlaybackState()
                                }
                            }
                        },
                        onFailure: { [weak self, engineBox, weak session] error in
                            let failed = engineBox.snapshot()
                            Task { @MainActor [weak self, weak failedEngine = failed.engine, weak session] in
                                guard let self, let session,
                                      self.sampleBufferPiPSession === session else { return }
                                if self.isLoading &&
                                   (failedEngine == nil || self.customMP4Engine !== failedEngine) {
                                    return
                                }
                                if let failedEngine, self.customMP4Engine !== failedEngine {
                                    return
                                }
                                self.sampleBufferPiPDisplayPump.stop()
                                if self.isCustomSampleBufferPiPActive || self.isCustomSampleBufferPiPStarting {
                                    self.onDiagnostic?("SAMPLE_BUFFER_PIP_DISPLAY_FAILURE keepingCustomEngine=true error=\(error.localizedDescription)")
                                    session.stop()
                                    self.isCustomSampleBufferPiPActive = false
                                    self.isCustomSampleBufferPiPStarting = false
                                    self.retainedCustomPiPContext = nil
                                    if self.sceneIsBackgrounded, let failedEngine,
                                       !failedEngine.mediaClock.isPaused {
                                        self.shouldResumeAfterBackground = true
                                        failedEngine.pause()
                                        self.lastTransitionWasAuto = false
                                        self.isPlaying = false
                                    }
                                    return
                                }
                                if let failedEngine, self.customMP4Engine === failedEngine {
                                    await self.fallbackToAVPlayer(
                                        reason: "SampleBuffer PiP display pump failed: \(error.localizedDescription)",
                                        routeReason: .customEngineInitializationFailed
                                    )
                                }
                            }
                        }
                    )
                } else {
                    self.sampleBufferPiPDisplayPump.stop()
                    self.isCustomSampleBufferPiPActive = false
                    self.isCustomSampleBufferPiPStarting = false
                    if self.sceneIsBackgrounded, let currentEngine = self.customMP4Engine,
                       !currentEngine.mediaClock.isPaused {
                        self.shouldResumeAfterBackground = true
                        currentEngine.pause()
                        self.lastTransitionWasAuto = false
                        self.isPlaying = false
                    }
                    if self.customMP4Engine == nil {
                        self.activeCustomEngineBox.set(nil)
                        self.retainedCustomPiPContext = nil
                        self.sampleBufferPiPSession = nil
                        self.sampleBufferPiPLayer = nil
                        self.sampleBufferDisplayLayer = nil
                        self.sampleBufferPresentationSize = nil
                    }
                }
                self.sampleBufferPiPSession?.invalidatePlaybackState()
            }
        }
        session.onFailure = { [weak self, weak session] error in
            Task { @MainActor [weak self, weak session] in
                guard let self, let session,
                      self.sampleBufferPiPSession === session else { return }
                self.sampleBufferPiPDisplayPump.stop()
                self.isCustomSampleBufferPiPStarting = false
                self.isCustomSampleBufferPiPActive = false
                self.retainedCustomPiPContext = nil
                self.onDiagnostic?("SampleBuffer PiP failed to start; keeping CustomMP4Engine active: \(error.localizedDescription)")
                if self.sceneIsBackgrounded, let currentEngine = self.customMP4Engine,
                   !currentEngine.mediaClock.isPaused {
                    self.shouldResumeAfterBackground = true
                    currentEngine.pause()
                    self.lastTransitionWasAuto = false
                    self.isPlaying = false
                }
                // Keep the session so a later availability change / manual tap can retry.
            }
        }

        sampleBufferPiPSession = session
        sampleBufferPiPLayer = engine.videoDisplayLayer
        guard startImmediately else {
            isCustomSampleBufferPiPStarting = false
            onDiagnostic?("SampleBuffer PiP content source prebuilt; manual start remains user-triggered")
            return true
        }
        isCustomSampleBufferPiPStarting = true
        guard session.start() else {
            isCustomSampleBufferPiPStarting = false
            onDiagnostic?("SampleBuffer PiP is not currently possible; CustomMP4Engine remains active and the PiP session is retained")
            return false
        }
        return true
    }

    private func playbackCommandSnapshot() -> (
        userPaused: Bool, requestedRate: Float, synchronizerRate: Float,
        mediaTime: Double, engineID: String
    ) {
        let engine = activePlaybackEngine
        return (
            userPaused: customMP4Engine?.isUserPaused ?? !isPlaying,
            requestedRate: customMP4Engine?.requestedPlaybackRate ?? speed,
            synchronizerRate: customMP4Engine?.playbackClock.rate ?? engine.mediaClock.rate,
            mediaTime: engine.mediaClock.currentTime.seconds,
            engineID: activePlaybackEngineID
        )
    }

    private func recordPlaybackCommandResult(
        _ event: String,
        source: String,
        before: (userPaused: Bool, requestedRate: Float, synchronizerRate: Float, mediaTime: Double, engineID: String),
        result: String
    ) {
        let after = playbackCommandSnapshot()
        recordPlaybackTelemetry(
            "\(event) sessionID=\(generation) episodeID=\(currentEpisode?.id ?? "UNKNOWN") " +
            "engineID=\(after.engineID) source=\(source) " +
            "userPausedBefore=\(before.userPaused) userPaused=\(after.userPaused) " +
            "requestedRateBefore=\(before.requestedRate) requestedRate=\(after.requestedRate) " +
            "synchronizerRateBefore=\(before.synchronizerRate) synchronizerRate=\(after.synchronizerRate) " +
            "actualMediaTimeBefore=\(String(format: "%.3f", before.mediaTime)) actualMediaTime=\(String(format: "%.3f", after.mediaTime)) " +
            "engineIDBefore=\(before.engineID) result=\(result)"
        )
    }

    public func pausePlayback(source: String = "player_ui") {
        lastTransitionWasAuto = false
        let before = playbackCommandSnapshot()
        if sceneIsBackgrounded { shouldResumeAfterBackground = false }
        if let customMP4Engine {
            customMP4Engine.pause()
        } else {
            avPlayerEngine.pause()
        }
        isPlaying = false
        sampleBufferPiPSession?.invalidatePlaybackState()
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
        recordPlaybackCommandResult("PLAYBACK_USER_PAUSE", source: source, before: before, result: "accepted")
    }

    public func resumePlayback(source: String = "player_ui") {
        let before = playbackCommandSnapshot()
        if let customMP4Engine {
            do {
                // setRate changes only the requested rate while userPaused=true;
                // resume is the one explicit command that may restore the clock.
                try customMP4Engine.setRate(speed)
                try customMP4Engine.resume()
                isPlaying = true
                sampleBufferPiPSession?.invalidatePlaybackState()
                recordPlaybackCommandResult("PLAYBACK_USER_RESUME", source: source, before: before, result: "accepted")
                recordPlaybackCommandResult("PLAYBACK_RESUME_RESULT", source: source, before: before, result: "accepted-ui-immediate")
                restartPrewarmIfNeeded()
            } catch {
                recordPlaybackCommandResult("PLAYBACK_USER_RESUME", source: source, before: before, result: "failed:\(error.localizedDescription)")
                recordPlaybackCommandResult("PLAYBACK_RESUME_RESULT", source: source, before: before, result: "failed:\(error.localizedDescription)")
                Task { @MainActor [weak self] in
                    await self?.fallbackToAVPlayer(
                        reason: "CustomMP4Engine resume failed: \(error.localizedDescription)",
                        routeReason: .customEngineInitializationFailed
                    )
                }
            }
            return
        }
        resumeAtSelectedSpeed()
        restartPrewarmIfNeeded()
        recordPlaybackCommandResult("PLAYBACK_USER_RESUME", source: source, before: before, result: "delegated-to-avplayer")
        recordPlaybackCommandResult("PLAYBACK_RESUME_RESULT", source: source, before: before, result: "delegated-to-avplayer")
    }

    public func togglePlayback() {
        if let customMP4Engine {
            if customMP4Engine.isUserPaused {
                resumePlayback(source: "toggle")
            } else {
                pausePlayback(source: "toggle")
            }
        } else if isPlaying {
            pausePlayback(source: "toggle")
        } else {
            resumePlayback(source: "toggle")
        }
    }

    private func recoverCustomRendererAfterFailure(
        _ engine: CustomMP4Engine,
        reason: String,
        resumeOverride: Bool? = nil
    ) {
        guard customMP4Engine === engine, !isRecoveringCustomRenderer else { return }
        let recoveryGeneration = generation
        let now = ProcessInfo.processInfo.systemUptime
        if customRendererRecoveryWindowStart == 0 || now - customRendererRecoveryWindowStart > 10.0 {
            customRendererRecoveryWindowStart = now
            customRendererRecoveryCount = 0
        }
        customRendererRecoveryCount += 1
        let requestedTime = engine.mediaClock.currentTime
        let target = requestedTime.isNumeric
            ? requestedTime
            : CMTime(seconds: max(0, position), preferredTimescale: 600)
        let userPausedBeforeSeek = engine.isUserPaused
        let initialResumeIntent = resumeOverride ?? (!userPausedBeforeSeek || shouldResumeAfterBackground)

        if customRendererRecoveryCount > 2 {
            // Coalesce display-link ticks while the bounded fallback is in flight.
            guard !isSwitchingToAVPlayer else { return }
            isRecoveringCustomRenderer = true
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine, self.generation == recoveryGeneration, self.customMP4Engine === engine else {
                    self?.isRecoveringCustomRenderer = false
                    return
                }
                await self.fallbackToAVPlayer(
                    reason: "SampleBuffer renderer repeated failure (\(reason)); fallback to AVPlayer",
                    routeReason: .customEngineInitializationFailed,
                    targetTime: target,
                    resume: initialResumeIntent
                )
                self.isRecoveringCustomRenderer = false
            }
            return
        }

        isRecoveringCustomRenderer = true
        Task { @MainActor [weak self, weak engine] in
            guard let self, let engine, self.generation == recoveryGeneration, self.customMP4Engine === engine else {
                self?.isRecoveringCustomRenderer = false
                return
            }
            let rebuilt = await engine.seek(to: target)
            guard self.generation == recoveryGeneration, self.customMP4Engine === engine else {
                self.isRecoveringCustomRenderer = false
                return
            }
            let finalShouldResume = (engine.isUserPaused != userPausedBeforeSeek)
                ? !engine.isUserPaused
                : initialResumeIntent
            if rebuilt {
                do {
                    if finalShouldResume && !self.sceneIsBackgrounded {
#if os(iOS)
                        try self.activateAudioSessionForCustomPlayback()
#endif
                        try engine.setRate(self.speed)
                        try engine.resume()
                        self.isPlaying = true
                    } else {
                        engine.pause()
                        self.isPlaying = false
                        if finalShouldResume && self.sceneIsBackgrounded {
                            self.shouldResumeAfterBackground = true
                        }
                    }
                    self.sampleBufferPiPSession?.invalidatePlaybackState()
                    self.onDiagnostic?(
                        "SampleBuffer renderer 已 Flush；旧 VT generation 已停止，新解码器与共享时钟已重新预热（attempt=\(self.customRendererRecoveryCount)）"
                    )
                    self.isRecoveringCustomRenderer = false
                    if self.isPlaying { self.restartPrewarmIfNeeded() }
                    return
                } catch {
                    self.onDiagnostic?("SampleBuffer renderer 重建后恢复失败：\(error.localizedDescription)")
                }
            }
            self.isRecoveringCustomRenderer = false
            await self.fallbackToAVPlayer(
                reason: "SampleBuffer renderer recovery failed (\(reason)); fallback to AVPlayer",
                routeReason: .customEngineInitializationFailed,
                targetTime: target,
                resume: finalShouldResume
            )
        }
    }

    @discardableResult
    public func displayTick(refreshRate: Int32? = nil) -> Bool {
        // Once native PiP is active, a background-safe timer drives this engine.
        // The foreground CADisplayLink must not enqueue a second frame stream.
        if isCustomSampleBufferPiPActive { return true }
        guard let engine = customMP4Engine else { return false }
        do {
            let tick = try engine.displayTick(refreshRate: refreshRate)
            let now = ProcessInfo.processInfo.systemUptime
            if customMetricsWindowStart == nil {
                customMetricsWindowStart = now
                customMetricsDecodedBaseline = engine.decodedVideoFrames
                customMetricsEnqueueCount = 0
            }
            if tick.enqueuedFrame { customMetricsEnqueueCount += 1 }
            if let start = customMetricsWindowStart, now - start >= 1.0 {
                customVideoDecodeFPS = max(0, engine.decodedVideoFrames - customMetricsDecodedBaseline)
                customRendererEnqueueFPS = Int((Double(customMetricsEnqueueCount) / max(0.25, now - start)).rounded())
                customMetricsWindowStart = now
                customMetricsDecodedBaseline = engine.decodedVideoFrames
                customMetricsEnqueueCount = 0
            }
            let seconds = engine.mediaClock.currentTime.seconds
            if seconds.isFinite {
                if abs(position - seconds) >= 0.1 { position = max(0, seconds) }
                if position - lastProgressWriteSecond >= 8 { saveProgress(at: position) }
            }
            // Preserve playback intent during preroll; explicit pause/resume owns this flag.
            if !engine.mediaClock.isPaused { isPlaying = true }
            return tick.enqueuedFrame
        } catch {
            if let rendererError = error as? VideoToolboxMP4PipelineError {
                switch rendererError {
                case .rendererRequiresFlush, .rendererFailed:
                    recoverCustomRendererAfterFailure(
                        engine,
                        reason: rendererError.localizedDescription
                    )
                    return false
                default:
                    break
                }
            }
            Task { @MainActor [weak self] in
                await self?.fallbackToAVPlayer(
                    reason: "Custom renderer displayTick failed: \(error.localizedDescription)",
                    routeReason: .customEngineInitializationFailed
                )
            }
            return false
        }
    }

    public func fallbackToAVPlayer(
        reason: String,
        routeReason: PlaybackFallbackReason = .customEngineUnavailable,
        targetTime: CMTime? = nil,
        resume requestedResume: Bool? = nil
    ) async {
        guard !isSwitchingToAVPlayer, let engine = customMP4Engine else { return }
        let requestGeneration = generation
        let observedEpisodeID = currentEpisode?.id
        isSwitchingToAVPlayer = true
        defer { isSwitchingToAVPlayer = false }

        let shouldResume = requestedResume ?? playbackIsActivelyPlaying
        let engineTime = targetTime ?? engine.mediaClock.currentTime
        let clockSeconds = engineTime.seconds
        let lastKnownSeconds = position.isFinite ? max(0, position) : 0
        // Never seek back to zero merely because the synchronizer was reset or
        // stopped while the last confirmed UI position was still later in media.
        let seconds: Double
        if clockSeconds.isFinite, clockSeconds >= 0,
           lastKnownSeconds == 0 || abs(clockSeconds - lastKnownSeconds) <= 1.0 {
            seconds = max(0, clockSeconds)
        } else {
            seconds = lastKnownSeconds
        }

        engine.onFailure = nil
        engine.onPlaybackEnded = nil
        activeCustomEngineBox.set(nil)
        teardownCustomSampleBufferPiPSession(clearDisplayLayer: true)
        customMP4Engine = nil
        bindPlaybackPresentationIdentity(
            sessionID: requestGeneration,
            episodeID: observedEpisodeID ?? "UNKNOWN"
        )
        isPlaying = false

        await engine.stopAndWait()
        guard requestGeneration == generation,
              currentEpisode?.id == observedEpisodeID else { return }

        guard let item = fallbackAVPlayerItem else {
            errorMessage = "自研播放核心已停止，但当前分集没有可用的 AVPlayer 回退项"
            customEngineFallbackReason = routeReason
            customEngineFallbackDetail = "\(reason); fallback item unavailable"
            onDiagnostic?(errorMessage ?? reason)
            return
        }

        do {
            let activated = try await activateAVPlayerFallbackItem(
                item,
                generation: requestGeneration,
                resumeAt: seconds,
                shouldResume: shouldResume,
                resumePath: "custom_engine_fallback"
            )
            guard requestGeneration == generation,
                  currentEpisode?.id == observedEpisodeID else { return }
            guard activated else { return }
        } catch {
            guard requestGeneration == generation,
                  currentEpisode?.id == observedEpisodeID else { return }
            errorMessage = "自研播放核心失败，AVPlayer 回退也失败：\(error.localizedDescription)"
            isPlaying = false
            avPlayer.pause()
            onDiagnostic?(errorMessage ?? reason)
            recordPlaybackTelemetry("CUSTOM_ENGINE_FALLBACK_FAILED reason=\(reason) error=\(error.localizedDescription)")
            return
        }

        position = seconds
        isPlaying = shouldResume
        customEngineFallbackReason = routeReason
        customEngineFallbackDetail = reason
        recordPlaybackTelemetry("CUSTOM_ENGINE_FALLBACK reason=\(reason) position=\(String(format: "%.3f", seconds)) resume=\(shouldResume)")
        onDiagnostic?("自研播放核心已安全回退 AVPlayer：\(reason)")
    }

    /// Explicit speed-menu selection (and genuine external rate selection).
    public func selectSpeed(_ rate: Float) {
        guard rate.isFinite, rate > 0 else { return }
        let normalizedRate = PlaybackSpeedFormatter.normalized(rate)
        guard normalizedRate.isFinite, normalizedRate > 0 else { return }
        if playbackIsActivelyPlaying {
            recordPlaybackTelemetry(
                "PLAYBACK_RATE_CHANGE path=speed_changed_while_playing position=\(Int(position)) actualRateBefore=\(PlaybackSpeedFormatter.text(activePlaybackEngine.mediaClock.rate)) targetSpeed=\(PlaybackSpeedFormatter.text(normalizedRate))"
            )
        }
        baseSpeed = normalizedRate
        holdStartedFromLock = false
        doubleSpeedState = .off
        applyEffectiveSpeed(normalizedRate)
        let activeClock = activePlaybackEngine.mediaClock
        let actualRate = activeClock.rate
        let playbackState = customMP4Engine == nil
            ? String(describing: avPlayer.timeControlStatus)
            : (activeClock.isPaused ? "sampleBufferPaused" : "sampleBufferPlaying")
        let waitingReason = customMP4Engine == nil
            ? (avPlayer.reasonForWaitingToPlay.map { String(describing: $0) } ?? "nil")
            : "UNKNOWN(sample-buffer synchronizer has no AVPlayer waiting reason)"
        let engineState = customMP4Engine?.playbackStateDiagnosticDescription ?? "engine=AVPlayer"
        recordPlaybackTelemetry(
            "PLAYBACK_RATE_CHANGE_RESULT engine=\(isUsingCustomMP4Engine ? "BeixiaoguoPlaybackCore" : "AVPlayer") targetSpeed=\(PlaybackSpeedFormatter.text(normalizedRate)) actualRate=\(PlaybackSpeedFormatter.text(actualRate)) " +
            "timeControlStatus=\(playbackState) waitingReason=\(waitingReason) engineState=\(engineState)"
        )
    }

    /// Start temporary 2x and remember whether this hold started from a lock.
    public func beginHold() {
        guard !isLoading, doubleSpeedState == .off || doubleSpeedState == .locked else { return }
        holdStartedFromLock = doubleSpeedState == .locked
        if !holdStartedFromLock { baseSpeed = speed }
        doubleSpeedState = .held
        applyEffectiveSpeed(2.0)
        if !playbackIsActivelyPlaying { resumePlayback() }
    }

    /// Up locks 2x; when already locked, down unlocks and restores baseSpeed.
    /// A repeat hold without the matching direction keeps an existing lock.
    public func endHold(direction: PlayerDoubleSpeedHoldDirection = .none) {
        guard doubleSpeedState == .held else { return }
        if holdStartedFromLock {
            if direction == .down {
                doubleSpeedState = .off
                applyEffectiveSpeed(baseSpeed)
            } else {
                doubleSpeedState = .locked
                applyEffectiveSpeed(2.0)
            }
        } else if direction == .up {
            doubleSpeedState = .locked
            applyEffectiveSpeed(2.0)
        } else {
            doubleSpeedState = .off
            applyEffectiveSpeed(baseSpeed)
        }
        holdStartedFromLock = false
    }

    private func clearDoubleSpeedStateForDismissal() {
        holdStartedFromLock = false
        doubleSpeedState = .off
        applyEffectiveSpeed(baseSpeed)
    }

    private func applyEffectiveSpeed(_ rate: Float) {
        guard rate.isFinite, rate > 0 else { return }
        let normalizedRate = PlaybackSpeedFormatter.normalized(rate)
        guard normalizedRate.isFinite, normalizedRate > 0 else { return }
        let before = playbackCommandSnapshot()
        if abs(speed - normalizedRate) > 0.001 {
            highRateSampleTracker.reset()
        }
        speed = normalizedRate
#if os(iOS)
        if #available(iOS 16.0, *), abs(avPlayer.defaultRate - speed) > 0.001 {
            avPlayer.defaultRate = speed
        }
#endif
        if let customMP4Engine {
            do {
                try customMP4Engine.setRate(normalizedRate)
                sampleBufferPiPSession?.invalidatePlaybackState()
                recordPlaybackCommandResult(
                    "PLAYBACK_RATE_CHANGE_RESULT", source: "applyEffectiveSpeed",
                    before: before, result: customMP4Engine.isUserPaused ? "requested-rate-updated-while-paused" : "applied"
                )
            } catch {
                recordPlaybackCommandResult(
                    "PLAYBACK_RATE_CHANGE_RESULT", source: "applyEffectiveSpeed",
                    before: before, result: "failed:\(error.localizedDescription)"
                )
                Task { @MainActor [weak self] in
                    await self?.fallbackToAVPlayer(
                        reason: "CustomMP4Engine rate change failed: \(error.localizedDescription)",
                        routeReason: .customEngineInitializationFailed
                    )
                }
            }
        } else {
            if avPlayer.rate > 0, abs(avPlayer.rate - normalizedRate) > 0.001 {
                avPlayer.rate = normalizedRate
            }
            recordPlaybackCommandResult(
                "PLAYBACK_RATE_CHANGE_RESULT", source: "applyEffectiveSpeed",
                before: before, result: "requested-rate-updated"
            )
        }
        updatePreviewExtractionForSpeed()
        updateHighRateDiagnosticTimer(for: rate)
    }

    private func updateHighRateDiagnosticTimer(for rate: Float) {
        guard currentEpisode != nil,
              customMP4Engine != nil || avPlayer.currentItem != nil else {
            stopHighRateDiagnosticTimer()
            return
        }
        guard rate >= 2.0 else {
            stopHighRateDiagnosticTimer()
            return
        }
        guard highRateDiagnosticTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: .seconds(1), leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.recordHighRatePlaybackSample()
            }
        }
        highRateDiagnosticTimer = timer
        timer.resume()
    }

    private func stopHighRateDiagnosticTimer() {
        highRateDiagnosticTimer?.setEventHandler {}
        highRateDiagnosticTimer?.cancel()
        highRateDiagnosticTimer = nil
        highRateSampleTracker.reset()
    }

    private func highRateSampleFields(
        identity: PlaybackRateSampleIdentity,
        wallTime: TimeInterval,
        mediaTime: Double
    ) -> (wallDelta: String, mediaDelta: String, observedMediaRate: String) {
        switch highRateSampleTracker.sample(
            identity: identity,
            wallTime: wallTime,
            mediaTime: mediaTime
        ) {
        case .firstSample:
            return ("FIRST", "FIRST", "UNKNOWN(first-sample-or-new-timeline)")
        case .invalidSample:
            return ("UNKNOWN", "UNKNOWN", "UNKNOWN(invalid-sample)")
        case let .measured(wallDelta, mediaDelta, rate):
            return (
                String(format: "%.2f", wallDelta),
                String(format: "%.2f", mediaDelta),
                String(format: "%.2fx", rate)
            )
        case let .timelineReset(wallDelta, mediaDelta):
            return (
                String(format: "%.2f", wallDelta),
                String(format: "%.2f", mediaDelta),
                "RESET(seek-or-timeline-rebuild)"
            )
        }
    }

    private func recordHighRatePlaybackSample() {
        guard speed >= 2.0 else { return }
        guard let episodeID = currentEpisode?.id else {
            // Do not carry a rate baseline through a no-item/loading/dismissed period.
            stopHighRateDiagnosticTimer()
            return
        }

        let wallTime = ProcessInfo.processInfo.systemUptime

        if let customMP4Engine {
            let seconds = customMP4Engine.mediaClock.currentTime.seconds
            let mediaTime = seconds.isFinite ? seconds : position
            let sessionID = generation
            let engineID = "sample-buffer:\(String(describing: ObjectIdentifier(customMP4Engine)))"
            let identity = PlaybackRateSampleIdentity(
                sessionID: sessionID,
                episodeID: episodeID,
                engineID: engineID
            )
            let sample = highRateSampleFields(
                identity: identity,
                wallTime: wallTime,
                mediaTime: mediaTime
            )
            recordPlaybackTelemetry(
                "PLAYBACK_SAMPLE path=high_rate sessionID=\(sessionID) episodeID=\(episodeID) engineID=\(engineID) " +
                "engine=BeixiaoguoPlaybackCore position=\(String(format: "%.2f", mediaTime)) " +
                "targetRate=\(PlaybackSpeedFormatter.text(speed)) clockRate=\(PlaybackSpeedFormatter.text(customMP4Engine.mediaClock.rate)) observedMediaRate=\(sample.observedMediaRate) " +
                "wallDelta=\(sample.wallDelta) mediaDelta=\(sample.mediaDelta) " +
                "timeControlStatus=\(customMP4Engine.mediaClock.isPaused ? "sampleBufferPaused" : "sampleBufferPlaying") " +
                "bufferAhead=UNKNOWN(not-AVPlayer-loadedTimeRanges) " +
                "droppedDecodedFrames=\(customMP4Engine.droppedDecodedVideoFrames) " +
                "droppedDecodedFramesSource=displaySchedulerSkippedOlderDuePresentationFrames " +
                "decodedQueueFrames=\(customMP4Engine.bufferedDecodedVideoFrames) " +
                "decodedVideoQueueCapacity=\(customMP4Engine.decodedVideoQueueCapacity) " +
                "peakDecodedQueueFrames=\(customMP4Engine.peakBufferedDecodedVideoFrames) " +
                "audioTimePitchAlgorithm=\(String(describing: customMP4Engine.audioPitchAlgorithm))"
            )
            return
        }

        guard let item = avPlayer.currentItem else {
            highRateSampleTracker.reset()
            stopHighRateDiagnosticTimer()
            return
        }
        let currentTime = avPlayer.currentTime().seconds
        let mediaTime = currentTime.isFinite ? currentTime : position
        let sessionID = generation
        let engineID = "avplayer-item:\(String(describing: ObjectIdentifier(item)))"
        let identity = PlaybackRateSampleIdentity(
            sessionID: sessionID,
            episodeID: episodeID,
            engineID: engineID
        )
        let sample = highRateSampleFields(
            identity: identity,
            wallTime: wallTime,
            mediaTime: mediaTime
        )

        let ready = item.status == .readyToPlay
        let likelyToKeepUp = ready ? String(item.isPlaybackLikelyToKeepUp) : "UNKNOWN(not-ready)"
        let bufferEmpty = ready ? String(item.isPlaybackBufferEmpty) : "UNKNOWN(not-ready)"
        let bufferFull = ready ? String(item.isPlaybackBufferFull) : "UNKNOWN(not-ready)"
        let bufferAhead = currentBufferAheadSeconds.map { String(format: "%.2f", $0) } ?? "UNKNOWN"
        let access = item.accessLog()?.events.last
        let droppedFrames = access.map { String($0.numberOfDroppedVideoFrames) } ?? "UNKNOWN"
        let stalls = access.map { String($0.numberOfStalls) } ?? "UNKNOWN"
        let observedBitrate = access.map { String(Int($0.observedBitrate)) } ?? "UNKNOWN"

        recordPlaybackTelemetry(
            "PLAYBACK_SAMPLE path=high_rate sessionID=\(sessionID) episodeID=\(episodeID) engineID=\(engineID) " +
            "position=\(String(format: "%.2f", mediaTime)) targetRate=\(PlaybackSpeedFormatter.text(speed)) actualRate=\(PlaybackSpeedFormatter.text(avPlayer.rate)) " +
            "observedMediaRate=\(sample.observedMediaRate) wallDelta=\(sample.wallDelta) mediaDelta=\(sample.mediaDelta) " +
            "timeControlStatus=\(String(describing: avPlayer.timeControlStatus)) " +
            "waitingReason=\(avPlayer.reasonForWaitingToPlay.map { String(describing: $0) } ?? "nil") " +
            "bufferAhead=\(bufferAhead) likelyToKeepUp=\(likelyToKeepUp) " +
            "bufferEmpty=\(bufferEmpty) bufferFull=\(bufferFull) " +
            "droppedVideoFrames=\(droppedFrames) stalls=\(stalls) observedBitrate=\(observedBitrate) " +
            "audioTimePitchAlgorithm=\(item.audioTimePitchAlgorithm)"
        )
    }

    public func chooseDanmaku(_ enabled: Bool) {
        showDanmaku = enabled
        UserDefaults.standard.set(enabled, forKey: "beixiaoguo.player.danmaku")
        if enabled, let series = currentSeries, let episode = currentEpisode {
            loadDanmaku(seriesID: series.id, episodeID: episode.id)
        } else {
            danmakuRequestID += 1
            danmakuLoadStatus = "disabled"
            danmakuTask?.cancel()
            danmakuTask = nil
            danmaku = []
            danmakuGeneration += 1
            danmakuRevision += 1
        }
        onDiagnostic?("弹幕开关：\(enabled ? "开启" : "关闭")")
    }

    public func applyPlaybackLab(_ config: PlaybackLabConfig) {
        let previousConfig = labConfig
        let previousPolicy = labConfig.enginePolicy
        let nextConfig = config.normalized()
        labConfig = nextConfig
        effectiveRamBudgetMiB = PlaybackLabConfig.effectiveRuntimeBudgetMiB(configuredMiB: labConfig.ramLimitMiB)
        refreshPrewarmSettings()

        let transitionSettingsChanged =
            previousConfig.transitionMode != nextConfig.transitionMode ||
            previousConfig.queueLeadSeconds != nextConfig.queueLeadSeconds ||
            previousConfig.queueCrossSeason != nextConfig.queueCrossSeason ||
            previousConfig.relayLeadSeconds != nextConfig.relayLeadSeconds ||
            previousConfig.relayPrerenderFirstFrame != nextConfig.relayPrerenderFirstFrame ||
            previousConfig.relayHandoffLeadMs != nextConfig.relayHandoffLeadMs ||
            previousConfig.suppressControlsOnAutoNext != nextConfig.suppressControlsOnAutoNext
        if transitionSettingsChanged {
            clearTransitionState(status: "切集参数已更改", preserveLoaderToPrefetch: true)
            startTransitionWatcher()
        }

        guard previousPolicy != nextConfig.enginePolicy,
              currentEpisode != nil,
              !isLoading else { return }

        if nextConfig.enginePolicy == .avPlayerOnly, customMP4Engine != nil {
            Task { @MainActor [weak self] in
                await self?.fallbackToAVPlayer(
                    reason: "Playback Lab switched to AVPlayer-only policy",
                    routeReason: .userSelectedAVPlayer
                )
            }
        } else if nextConfig.enginePolicy == .automatic,
                  currentStreamIsHLS == false,
                  customMP4Engine == nil {
            let targetPosition = position
            let shouldResume = playbackIsActivelyPlaying
            let targetIndex = currentIndex
            Task { @MainActor [weak self] in
                guard let self, !self.isLoading else { return }
                await self.loadEpisode(
                    at: targetIndex,
                    resumeAt: targetPosition,
                    saveCurrentProgress: false,
                    shouldAutoplay: shouldResume
                )
            }
        }
    }

    public func refreshPrewarmSettings() {
        cancelPrewarmTask()
        activeLoader?.cancelPreload()

        // Resource preparation and body caching are independent:
        // keep the active episode and retained previous window intact unless disabled.
        if !labConfig.prewarmEnabled {
            releaseUpcomingPrefetches()
        }
        pruneStandbyCachesForWindow()

        if !labConfig.mediaPrefetchEnabled {
            activeLoader?.releasePreload()
            for loader in prefetchLoaders.values { loader.releasePreload() }
            activeCacheProgress = nil
            retainedCacheProgress = [:]
            prewarmCacheProgress = [:]
            refreshPrewarmedByteCount()
        }

        guard currentEpisode != nil, playbackIsActivelyPlaying else {
            prewarmStatus = (labConfig.prewarmEnabled || labConfig.mediaPrefetchEnabled)
                ? "参数已保存，等待稳定播放"
                : "资源预热与正文预取均已关闭"
            return
        }
        schedulePrewarm()
    }

    public func handleMemoryWarning() {
        clearTransitionState(status: "内存警告：备用引擎已释放")
        recordPlaybackTelemetry(
            "MEMORY_WARNING source=iOS reason=system-memory-pressure prewarmStatus=\(prewarmStatus) prewarmedBytes=\(prewarmedBytes) retainedEpisodes=\(retainedEpisodes)"
        )
        onDiagnostic?("MEMORY_WARNING source=iOS reason=system-memory-pressure")
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
        releaseAllPrefetches(clearActive: false)
        refreshPrewarmedByteCount()
        prewarmStatus = "系统内存紧张，已释放非当前集缓存；当前集缓存保留，等待下一轮调度重新评估"
    }

    public func saveProgress() {
        guard currentSeries != nil, currentEpisode != nil else { return }
        onProgress?(ProgressSnapshot(
            seriesID: currentSeries!.id,
            title: currentSeries!.title,
            coverURL: currentSeries!.coverUrl,
            episodeID: currentEpisode!.id,
            episodeNumber: currentEpisode!.number,
            position: position,
            duration: duration
        ))
        lastProgressWriteSecond = position
    }

    private func awaitPendingDismissTeardown() async {
        while let pendingTask = pendingDismissTeardownTask {
            let observedGeneration = pendingDismissTeardownGeneration
            await pendingTask.value
            if observedGeneration == pendingDismissTeardownGeneration {
                pendingDismissTeardownTask = nil
            }
        }
    }

    public func dismissOverlaysForHandoff() {
        handoffOverlayDismissGeneration += 1
    }

    public func dismiss() {
        loadEpisodeRequestID &+= 1
        lastTransitionWasAuto = false
        transitionStartUptime = nil
        clearDoubleSpeedStateForDismissal()
        clearTransitionState(status: "播放器已关闭")
        let standbyCleanup = pendingStandbyCleanupTask
        pendingStandbyCleanupTask = nil
        generation += 1
        stopAtEpisodeEnd = false
        saveProgress()
        isAVPlayerPiPActive = false
        let outgoingEngine = detachCustomMP4EngineForStop()
        let outgoingLoader = activeLoader
        let outgoingAsset = currentAsset
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
        danmakuTask?.cancel()
        releaseAllPrefetches(clearActive: true)
        endVideoFrameCapture()
        previousEpisodePreview = nil
        currentEpisodePreview = nil
        nextEpisodePreview = nil
        clearObservers()
        stopHighRateDiagnosticTimer()
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        fallbackAVPlayerItem = nil
        // The permanent iOS 16+ output belonged to the detached item; release our reference.
        currentVideoOutput = nil
        currentVideoOutputItem = nil
        currentAsset = nil
        activeLoader = nil
        let previousTeardown = pendingDismissTeardownTask
        pendingDismissTeardownGeneration &+= 1
        let teardownGeneration = pendingDismissTeardownGeneration
        pendingDismissTeardownTask = Task { @MainActor [weak self] in
            await previousTeardown?.value
            await standbyCleanup?.value
            await outgoingEngine?.stopAndWait()
            outgoingAsset?.cancelLoading()
            outgoingLoader?.invalidate()
            guard let self,
                  self.pendingDismissTeardownGeneration == teardownGeneration else { return }
            self.pendingDismissTeardownTask = nil
        }
        currentPlaybackResult = nil
        currentStreamURL = nil
        isPresented = false
        isLoading = false
        isPlaying = false
        currentEpisode = nil
        currentStreamIsHLS = nil
        currentSeries = nil
        customRendererRecoveryCount = 0
        customRendererRecoveryWindowStart = 0
        episodeList = []
        currentEpisodes = []
        currentAlbum = nil
        currentSeriesCoverURL = ""
        currentSeriesSubtitle = ""
        danmaku = []
        danmakuGeneration += 1
        danmakuRevision += 1
        position = 0
        duration = 0
        prewarmStatus = "待命"
        activeCacheProgress = nil
        retainedEpisodes = []
        retainedCacheProgress = [:]
        prewarmEpisodes = []
        prewarmCacheProgress = [:]
        prewarmedBytes = 0
    }

    private func loadEpisode(
        at index: Int,
        resumeAt: Double,
        saveCurrentProgress: Bool = true,
        shouldAutoplay: Bool = true,
        allowPreparedTransition: Bool = false
    ) async {
        loadEpisodeRequestID &+= 1
        let loadRequestID = loadEpisodeRequestID
        let isAutoTransition = lastTransitionWasAuto
        let autoTransitionStartedAt = transitionStartUptime
        if let cleanup = pendingStandbyCleanupTask {
            await cleanup.value
            guard loadRequestID == loadEpisodeRequestID else { return }
            pendingStandbyCleanupTask = nil
        }
        let preparedCandidate = allowPreparedTransition ? preparedTransition.flatMap { candidate -> PreparedEpisodeTransition? in
            guard candidate.sourceGeneration == generation,
                  candidate.sourceEpisodeID == (currentEpisode?.id ?? ""),
                  candidate.sourceSeriesID == (currentSeries?.id ?? ""),
                  candidate.targetIndex == index else { return nil }
            if candidate.isCrossSeason {
                guard currentIndex == episodeList.count - 1,
                      labConfig.queueCrossSeason else { return nil }
            } else {
                guard episodeList.indices.contains(index),
                      episodeList[index].id == candidate.episode.id else { return nil }
            }
            return candidate
        } : nil
        if preparedCandidate == nil {
            clearTransitionState(status: "准备资源已失效", preserveLoaderToPrefetch: true)
        } else {
            transitionWatcherTask?.cancel()
            transitionWatcherTask = nil
        }

        let requestEpisodes = preparedCandidate?.targetEpisodes ?? episodeList
        guard requestEpisodes.indices.contains(index),
              let series = preparedCandidate?.targetSeries ?? currentSeries else { return }
        let episode = requestEpisodes[index]
        let changesSeries = series.id != currentSeries?.id
        stopAtEpisodeEnd = false
        guard let client else {
            errorMessage = "SDK 未初始化，无法获取播放地址"
            onDiagnostic?(errorMessage ?? "SDK 未初始化")
            return
        }

        let preserveCustomPiP =
            (isCustomSampleBufferPiPActive || isCustomSampleBufferPiPStarting) &&
            sampleBufferPiPSession != nil
        let preserveAVPlayerPiP = isAVPlayerPiPActive && !preserveCustomPiP
        let promotePreparedStandby = preparedCandidate?.standbyCustomEngine != nil &&
            labConfig.transitionMode == .dualRelay &&
            customMP4Engine != nil &&
            !sceneIsBackgrounded &&
            !isCustomSampleBufferPiPActive &&
            !isCustomSampleBufferPiPStarting &&
            !isAVPlayerPiPActive &&
            !preserveCustomPiP &&
            !preserveAVPlayerPiP
        let outgoingEngineForTransition = customMP4Engine
#if canImport(UIKit)
        let backgroundLease: EpisodeTransitionBackgroundTaskLease? =
            (sceneIsBackgrounded || preserveCustomPiP || preserveAVPlayerPiP)
            ? EpisodeTransitionBackgroundTaskLease(name: "BeixiaoguoEpisodeTransition")
            : nil
        defer { backgroundLease?.finish() }
#endif

        generation += 1
        let requestGeneration = generation
        isSeamlessStandbyPromoting = promotePreparedStandby
        customRendererRecoveryCount = 0
        customRendererRecoveryWindowStart = 0
        defer {
            if requestGeneration == generation {
                isSeamlessStandbyPromoting = false
            }
        }
        resetPlaybackPresentationState(
            sessionID: requestGeneration,
            episodeID: episode.id,
            reason: "episode-transition"
        )
        danmakuRequestID += 1
        danmakuTask?.cancel()
        danmakuTask = nil
        danmakuLoadStatus = "waiting-for-episode"
        danmaku = []
        danmakuGeneration += 1
        danmakuRevision += 1
        playbackEndHandledGeneration = nil
        if promotePreparedStandby {
            isLoading = false
        } else {
            isLoading = true
            isPlaying = false
        }
        errorMessage = nil
        completionMessage = nil

        // Invalidate old observers and detach AVPlayer before opening the next
        // progressive MP4. Automatic mode must not preflight the stream through
        // AVPlayer and then fetch the same Range data again for the custom core.
        endVideoFrameCapture()
        clearObservers()
        if !preserveAVPlayerPiP {
            avPlayer.pause()
            avPlayer.replaceCurrentItem(with: nil)
        }
        fallbackAVPlayerItem = nil
        currentVideoOutput = nil
        currentVideoOutputItem = nil
        cancelPreviewGenerationWork()
        cancelPrewarmTask()
        activeLoader?.setPlaybackRangeDiagnostics(enabled: false)
        activeLoader?.cancelPreload()
        if !promotePreparedStandby {
            isPlaying = false
        }

        if let preparedCandidate, !promotePreparedStandby,
           let standby = preparedCandidate.standbyCustomEngine {
            preparedCandidate.standbyCustomEngine = nil
            await standby.stopAndWait()
        }
        if preserveCustomPiP {
            // Keep the PiP session and its display layer while the next stream is resolved.
            customMP4Engine?.pause()
        } else if promotePreparedStandby {
            // Freeze the outgoing clock/audio at handoff start; its last queued frame stays visible
            // while the standby renderer is attached, avoiding a short dual-audio overlap.
            customMP4Engine?.pause()
        } else {
            await stopCustomMP4EngineAndWait()
        }
        guard requestGeneration == generation else { return }

        let outgoingIndex = currentIndex
        let outgoingEpisode = currentEpisode
        let outgoingActiveProgress = activeCacheProgress
        let outgoingLoader = activeLoader
        let outgoingResult = currentPlaybackResult
        let outgoingStreamURL = currentStreamURL
        let outgoingAsset = currentAsset

        if changesSeries {
            // Prefetch dictionaries are season-relative; do not reinterpret old-season indices.
            releaseAllPrefetches(clearActive: false)
        }
        if saveCurrentProgress, currentEpisode != nil { saveProgress() }
        onDiagnostic?("播放请求开始：series=\(series.id)，episode=\(episode.number)")

        defer {
            if requestGeneration == generation { isLoading = false }
        }

        do {
            let result: Openhongguo.PlaybackResult
            let stream: Openhongguo.Stream
            let item: AVPlayerItem
            var newLoader: StreamLoader?
            var newAsset: AVURLAsset?

            if let preparedCandidate {
                result = preparedCandidate.result
                stream = preparedCandidate.stream
                item = preparedCandidate.avPlayerItem
                newLoader = preparedCandidate.loader
                newAsset = preparedCandidate.asset
            } else {
                if let cached = takeFreshPrefetchedResult(for: index) {
                    result = cached
                } else {
                    result = try await client.resolvePlayback(episode.id)
                }
                guard requestGeneration == generation else { return }

                guard let selectedStream = selectPreferredStream(
                    result.playback.streams,
                    preferredDefinition: preferredQuality
                ) else {
                    throw AppError("服务端没有返回 AVFoundation 可播放的 MP4 / HLS 流")
                }
                stream = selectedStream
                guard let url = URL(string: stream.url),
                      url.scheme == "https" || url.scheme == "http" else {
                    throw AppError("播放地址格式无效")
                }

                if stream.hls {
                    guard !result.playback.protected && !stream.protected else {
                        throw AppError("该 HLS 流带有额外内容保护，当前播放器无法安全处理")
                    }
                    item = AVPlayerItem(url: url)
                    prefetchLoaders.removeValue(forKey: index)?.invalidate()
                    prefetchedAssets.removeValue(forKey: index)?.cancelLoading()
                    prefetchedStreamURLs[index] = nil
                } else {
                    var key: [UInt8]?
                    if result.playback.protected || stream.protected {
                        guard let contentKey = result.contentKey else {
                            if let keyError = result.contentKeyError { throw keyError }
                            throw AppError("SDK 未能提供此加密分集的内容密钥")
                        }
                        key = try decodeHexKey(contentKey.key)
                    }
                    var sources = [url]
                    if let backup = URL(string: stream.backupUrl),
                       (backup.scheme == "https" || backup.scheme == "http"),
                       backup != url {
                        sources.append(backup)
                    }
                    if let cached = prefetchLoaders.removeValue(forKey: index),
                       prefetchedStreamURLs[index] == canonicalMediaStreamKey(stream.url) {
                        prefetchedStreamURLs[index] = nil
                        newLoader = cached
                        newAsset = prefetchedAssets.removeValue(forKey: index)
                    } else {
                        prefetchLoaders.removeValue(forKey: index)?.invalidate()
                        prefetchedStreamURLs[index] = nil
                        prefetchedAssets.removeValue(forKey: index)?.cancelLoading()
                        newLoader = StreamLoader(sources: sources, key: key)
                    }
                    guard let loader = newLoader else { throw AppError("无法创建媒体加载器") }
                    let asset = newAsset ?? loader.makeAsset()
                    newAsset = asset
                    item = AVPlayerItem(asset: asset)
                }
            }

            applyAudioPitchExperiment(to: item)
            fallbackAVPlayerItem = item

            // Park the outgoing episode inside the sliding window instead of discarding it,
            // so swiping back to recently watched episodes hits RAM immediately.
            if let prevEpisode = outgoingEpisode,
               !changesSeries,
               outgoingIndex != index,
               episodeList.indices.contains(outgoingIndex) {
                if let prevLoader = outgoingLoader, prevLoader !== newLoader {
                    prefetchLoaders[outgoingIndex] = prevLoader
                }
                if let prevResult = outgoingResult {
                    prefetchedResults[outgoingIndex] = prevResult
                    prefetchedResultTimestamps[outgoingIndex] = Date()
                }
                if let prevURL = outgoingStreamURL {
                    prefetchedStreamURLs[outgoingIndex] = canonicalMediaStreamKey(prevURL)
                }
                if let prevAsset = outgoingAsset, prevAsset !== newAsset {
                    prefetchedAssets[outgoingIndex] = prevAsset
                }
                if outgoingIndex < index {
                    if let prevProgress = outgoingActiveProgress {
                        retainedCacheProgress[prevEpisode.number] = prevProgress
                    }
                    if !retainedEpisodes.contains(prevEpisode.number) {
                        retainedEpisodes.append(prevEpisode.number)
                    }
                } else {
                    if let prevProgress = outgoingActiveProgress {
                        prewarmCacheProgress[prevEpisode.number] = prevProgress
                    }
                    if !prewarmEpisodes.contains(prevEpisode.number) {
                        prewarmEpisodes.append(prevEpisode.number)
                    }
                }
            } else if !changesSeries && outgoingLoader !== newLoader {
                outgoingAsset?.cancelLoading()
                outgoingLoader?.invalidate()
            }

            if let newLoader {
                newLoader.setPlaybackRangeDiagnostics(enabled: true) { [weak self] event in
                    Task { @MainActor [weak self] in
                        guard let self, requestGeneration == self.generation else { return }
                        self.recordPlaybackTelemetry(event)
                    }
                }
            }
            activeLoader = newLoader
            currentAsset = newAsset
            currentPlaybackResult = result
            currentStreamURL = stream.url
            activeCacheProgress = prewarmCacheProgress.removeValue(forKey: episode.number)
                ?? retainedCacheProgress.removeValue(forKey: episode.number)
            prewarmEpisodes.removeAll { $0 == episode.number }
            retainedEpisodes.removeAll { $0 == episode.number }

            if changesSeries {
                currentSeries = series
                episodeList = requestEpisodes
                currentEpisodes = requestEpisodes
                currentAlbum = preparedCandidate?.targetAlbum
                currentSeriesCoverURL = series.coverUrl
                currentSeriesSubtitle = series.rightText
            }
            currentIndex = index
            if transitionRelayDisabledForEpisodeID != episode.id {
                transitionRelayDisabledForEpisodeID = nil
            }
            currentEpisode = episode
            pruneEpisodePreviews()
            currentStreamIsHLS = stream.hls
            currentTitle = series.title
            currentDefinition = stream.definition.isEmpty ? "自动" : stream.definition
            let qualityStreams = result.playback.streams.filter {
                !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.dash && !$0.definition.isEmpty
            }
            availableDefinitions = Array(Set(qualityStreams.map(\.definition))).sorted { lhs, rhs in
                let leftStreams = qualityStreams.filter { $0.definition == lhs }
                let rightStreams = qualityStreams.filter { $0.definition == rhs }
                let leftRank = leftStreams.map {
                    streamQualityScore(definition: $0.definition, width: $0.width, height: $0.height)
                }.max() ?? 0
                let rightRank = rightStreams.map {
                    streamQualityScore(definition: $0.definition, width: $0.width, height: $0.height)
                }.max() ?? 0
                if leftRank != rightRank { return leftRank > rightRank }
                let leftBitrate = leftStreams.map(\.bitrate).max() ?? 0
                let rightBitrate = rightStreams.map(\.bitrate).max() ?? 0
                return leftBitrate > rightBitrate
            }

            pruneStandbyCachesForWindow()
            position = max(0, resumeAt)
            duration = 0
            lastProgressWriteSecond = -Double.infinity

            if preserveCustomPiP {
                await stopCustomMP4EnginePreservingPiPAndWait()
                guard requestGeneration == generation else { return }
                // If the old renderer failed, it cannot be rebound to a new
                // clock. End that PiP source rather than leave a frozen stale layer.
                if retainedCustomPiPContext == nil {
                    activeCustomEngineBox.set(nil)
                    teardownCustomSampleBufferPiPSession(clearDisplayLayer: true)
                }
            }

            let effectiveAutoplay: Bool
            if sceneIsBackgrounded &&
               !isCustomSampleBufferPiPActive &&
               !isCustomSampleBufferPiPStarting &&
               !isAVPlayerPiPActive {
                effectiveAutoplay = false
                if shouldAutoplay { shouldResumeAfterBackground = true }
            } else {
                effectiveAutoplay = shouldAutoplay
            }
            if !effectiveAutoplay {
                lastTransitionWasAuto = false
            }

            let customEngineActivated = await activateCustomMP4EngineIfEligible(
                using: newLoader,
                resumeAt: resumeAt,
                generation: requestGeneration,
                shouldAutoplay: effectiveAutoplay,
                preopenedDemuxer: preparedCandidate?.demuxer,
                standbyEngine: promotePreparedStandby ? preparedCandidate?.standbyCustomEngine : nil
            )
            guard requestGeneration == generation else { return }

            if customEngineActivated {
                if !effectiveAutoplay {
                    customMP4Engine?.pause()
                    avPlayer.pause()
                    isPlaying = false
                }
                if promotePreparedStandby,
                   let oldEngine = outgoingEngineForTransition,
                   oldEngine !== customMP4Engine {
                    let cleanupAsset = changesSeries ? outgoingAsset : nil
                    let cleanupLoader = changesSeries ? outgoingLoader : nil
                    pendingStandbyCleanupTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        await oldEngine.stopAndWait()
                        cleanupAsset?.cancelLoading()
                        cleanupLoader?.invalidate()
                    }
                } else if changesSeries && !promotePreparedStandby {
                    outgoingAsset?.cancelLoading()
                    outgoingLoader?.invalidate()
                }
            } else {
                if promotePreparedStandby {
                    if let oldEngine = outgoingEngineForTransition, oldEngine !== customMP4Engine {
                        await oldEngine.stopAndWait()
                    }
                    if customMP4Engine != nil {
                        await stopCustomMP4EngineAndWait()
                    }
                }
                if changesSeries {
                    outgoingAsset?.cancelLoading()
                    outgoingLoader?.invalidate()
                }
                if retainedCustomPiPContext != nil ||
                   isCustomSampleBufferPiPActive ||
                   isCustomSampleBufferPiPStarting {
                    activeCustomEngineBox.set(nil)
                    teardownCustomSampleBufferPiPSession(clearDisplayLayer: true)
                }
                let fallbackActivated = try await activateAVPlayerFallbackItem(
                    item,
                    generation: requestGeneration,
                    resumeAt: resumeAt,
                    shouldResume: effectiveAutoplay,
                    resumePath: "resume_new_item"
                )
                guard requestGeneration == generation else { return }
                guard fallbackActivated else { return }
            }

            onDiagnostic?("播放资源就绪：类型=\(stream.hls ? "HLS" : "Range/MP4")，清晰度=\(currentDefinition)，加密=\(result.playback.protected || stream.protected)")
            saveProgress()
            loadDanmaku(seriesID: series.id, episodeID: episode.id)
            if let preparedCandidate {
                consumePreparedTransition(preparedCandidate)
            }
            if isAutoTransition, let started = autoTransitionStartedAt {
                lastSwitchLatencyMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
                if transitionStartUptime == started {
                    transitionStartUptime = nil
                }
            }
            schedulePrewarm()
            startTransitionWatcher()
        } catch {
            guard requestGeneration == generation else { return }
            if preparedCandidate != nil {
                clearTransitionState(status: "下集启动失败，已回退常规切集")
            }
            if changesSeries {
                if currentAsset === outgoingAsset { currentAsset = nil }
                outgoingAsset?.cancelLoading()
                if activeLoader === outgoingLoader { activeLoader = nil }
                outgoingLoader?.invalidate()
            }
            if promotePreparedStandby {
                if let oldEngine = outgoingEngineForTransition, oldEngine !== customMP4Engine {
                    await oldEngine.stopAndWait()
                }
                if customMP4Engine != nil {
                    await stopCustomMP4EngineAndWait()
                }
            }
            // If the outgoing engine was already torn down for a layer-preserving
            // transition but the new item failed, release the now-unusable PiP source.
            if retainedCustomPiPContext != nil && customMP4Engine == nil {
                activeCustomEngineBox.set(nil)
                teardownCustomSampleBufferPiPSession(clearDisplayLayer: true)
            }
            errorMessage = error.localizedDescription
            isPlaying = false
            onDiagnostic?("播放失败：\(error.localizedDescription)")
        }
    }

    private func seekAVPlayer(to time: CMTime) async -> Bool {
        guard time.isNumeric else { return false }
        return await withCheckedContinuation { continuation in
            avPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
                continuation.resume(returning: finished)
            }
        }
    }

    private func detachCustomMP4EngineForStop() -> CustomMP4Engine? {
        activeCustomEngineBox.set(nil)
        teardownCustomSampleBufferPiPSession(clearDisplayLayer: true)

        let engine = customMP4Engine
        engine?.onFailure = nil
        engine?.onPlaybackEnded = nil
        customMP4Engine = nil
        customMetricsWindowStart = nil
        customMetricsDecodedBaseline = 0
        customMetricsEnqueueCount = 0
        customVideoDecodeFPS = 0
        customRendererEnqueueFPS = 0
        return engine
    }

    private func stopCustomMP4Engine() {
        detachCustomMP4EngineForStop()?.stop()
    }

    private func stopCustomMP4EngineAndWait() async {
        await detachCustomMP4EngineForStop()?.stopAndWait()
    }

    /// Stop the outgoing episode while retaining the exact display layer and
    /// synchronizer owned by the active system PiP content source.
    private func stopCustomMP4EnginePreservingPiPAndWait() async {
        let engine = customMP4Engine
        if let engine {
            let clock = engine.playbackClock
            let renderer = engine.videoPipeline.videoRenderer
            if !clock.audioRendererIsFailed && !renderer.isFailed {
                retainedCustomPiPContext = CustomPiPRenderContext(
                    clock: clock,
                    videoRenderer: renderer
                )
            } else {
                retainedCustomPiPContext = nil
            }
            engine.onFailure = nil
            engine.onPlaybackEnded = nil
            customMP4Engine = nil
        }
        activeCustomEngineBox.set(nil)
        customMetricsWindowStart = nil
        customMetricsDecodedBaseline = 0
        customMetricsEnqueueCount = 0
        customVideoDecodeFPS = 0
        customRendererEnqueueFPS = 0
        await engine?.stopAndWait()
    }

#if os(iOS)
    private func activateAudioSessionForCustomPlayback() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .moviePlayback {
            try session.setCategory(.playback, mode: .moviePlayback)
        }
        try session.setActive(true)
    }
#endif

    private func activateCustomMP4EngineIfEligible(
        using loader: StreamLoader?,
        resumeAt: Double,
        generation requestGeneration: Int,
        shouldAutoplay: Bool = true,
        preopenedDemuxer: MP4SampleTableDemuxer? = nil,
        standbyEngine: CustomMP4Engine? = nil
    ) async -> Bool {
        guard requestGeneration == generation else { return false }
        let contentType: PlaybackContentType
        if currentStreamIsHLS == true {
            contentType = .hls
        } else if currentStreamIsHLS == false {
            contentType = .progressiveMP4
        } else {
            contentType = .unsupported
        }
        let route = PlaybackEngineRouter.route(
            contentType: contentType,
            policy: labConfig.enginePolicy,
            // Active AVPlayer PiP must retain its AVPlayerItem/playerLayer association.
            customEngineEligible: loader != nil && !isAVPlayerPiPActive,
            failureReason: nil
        )
        guard !isAVPlayerPiPActive,
              route.engine == .beixiaoguoPlaybackCore,
              let loader else {
            if isAVPlayerPiPActive {
                customEngineFallbackReason = .customEngineUnavailable
                customEngineFallbackDetail = "Active AVPlayer Picture-in-Picture stays on AVPlayer across episode switches"
                return false
            }
            let fallbackReason = route.fallbackReason ?? .customEngineUnavailable
            customEngineFallbackReason = fallbackReason
            switch fallbackReason {
            case .userSelectedAVPlayer:
                customEngineFallbackDetail = "Playback Lab selected AVPlayer only"
            case .hlsRequiresAVPlayer:
                customEngineFallbackDetail = "HLS remains on AVPlayer"
            case .unsupportedEncryption:
                customEngineFallbackDetail = "Protected stream remains on the existing AVPlayer/CENC path"
            case .unsupportedContainer:
                customEngineFallbackDetail = "Stream type is unknown or unsupported"
            default:
                customEngineFallbackDetail = "Progressive MP4 StreamLoader is unavailable or custom engine is not eligible"
            }
            return false
        }

        let observedEpisodeID = currentEpisode?.id
        let reusedPiPContext: CustomPiPRenderContext? =
            (isCustomSampleBufferPiPActive || isCustomSampleBufferPiPStarting)
            ? retainedCustomPiPContext
            : nil
        let preservingPiPLayer = reusedPiPContext != nil &&
            sampleBufferPiPSession != nil &&
            sampleBufferDisplayLayer === reusedPiPContext?.videoRenderer.displayLayer

        let engine: CustomMP4Engine
        do {
#if os(iOS)
            try activateAudioSessionForCustomPlayback()
#endif
            // Reuse a demuxer prepared by scheme A or the paused standby core from scheme B.
            if let standbyEngine {
                engine = standbyEngine
            } else if let preopenedDemuxer {
                guard requestGeneration == generation,
                      currentEpisode?.id == observedEpisodeID else { return false }
                engine = try CustomMP4Engine(
                    demuxer: preopenedDemuxer,
                    audioPitchAlgorithm: audioPitchExperimentMode.customEngineAlgorithm,
                    playbackClock: reusedPiPContext?.clock,
                    videoRenderer: reusedPiPContext?.videoRenderer
                )
            } else {
                let windowedSource = MP4ByteSourceWindowCache(source: loader)
                let demuxer = try await MP4SampleTableDemuxer.open(source: windowedSource)
                guard requestGeneration == generation,
                      currentEpisode?.id == observedEpisodeID else { return false }
                let audioPitchAlgorithm = audioPitchExperimentMode.customEngineAlgorithm
                engine = try CustomMP4Engine(
                    demuxer: demuxer,
                    audioPitchAlgorithm: audioPitchAlgorithm,
                    playbackClock: reusedPiPContext?.clock,
                    videoRenderer: reusedPiPContext?.videoRenderer
                )
            }
        } catch {
            guard requestGeneration == generation,
                  currentEpisode?.id == observedEpisodeID else { return false }
            customEngineFallbackReason = .customEngineInitializationFailed
            customEngineFallbackDetail = error.localizedDescription
            recordPlaybackTelemetry("CUSTOM_ENGINE_OPEN_FAILED sessionID=\(requestGeneration) episodeID=\(observedEpisodeID ?? "UNKNOWN") error=\(error.localizedDescription)")
            onDiagnostic?("自研 MP4 引擎初始化失败，回退 AVPlayer：\(error.localizedDescription)")
            return false
        }
        guard requestGeneration == generation,
              currentEpisode?.id == observedEpisodeID else {
            await engine.stopAndWait()
            return false
        }

        customMP4Engine = engine
        engine.setDiagnosticIdentity(sessionID: requestGeneration, episodeID: observedEpisodeID ?? "UNKNOWN")
        bindPlaybackPresentationIdentity(
            sessionID: requestGeneration,
            episodeID: observedEpisodeID ?? "UNKNOWN"
        )
        engine.onDiagnostic = { [weak self, weak engine] event in
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine,
                      self.generation == requestGeneration,
                      self.currentEpisode?.id == observedEpisodeID,
                      self.customMP4Engine === engine else { return }
                self.recordPlaybackTelemetry(event)
            }
        }
        customEngineFallbackReason = nil
        customEngineFallbackDetail = nil
        engine.onFailure = { [weak self, weak engine] error in
            Task { @MainActor [weak self, weak engine] in
                guard let self,
                      let engine,
                      self.generation == requestGeneration,
                      self.currentEpisode?.id == observedEpisodeID,
                      self.customMP4Engine === engine else { return }
                let routeReason: PlaybackFallbackReason
                if let engineError = error as? CustomMP4EngineError {
                    switch engineError {
                    case .startupWatchdogTimedOut:
                        routeReason = .customEngineStartupFailed
                    case .playbackClockStalled:
                        routeReason = .customEnginePlaybackStalled
                    default:
                        routeReason = .customEngineInitializationFailed
                    }
                } else {
                    routeReason = .customEngineInitializationFailed
                }
                self.recordPlaybackTelemetry(
                    "CUSTOM_ENGINE_FALLBACK sessionID=\(requestGeneration) episodeID=\(observedEpisodeID ?? "UNKNOWN") " +
                    "engineID=\(String(describing: ObjectIdentifier(engine))) fallbackReason=\(routeReason.rawValue) " +
                    "error=\(error.localizedDescription)"
                )
                await self.fallbackToAVPlayer(
                    reason: "CustomMP4Engine decode/audio/render failure: \(error.localizedDescription)",
                    routeReason: routeReason
                )
            }
        }
        engine.onPlaybackEnded = { [weak self, weak engine] in
            Task { @MainActor [weak self, weak engine] in
                guard let self, let engine, let observedEpisodeID else { return }
                self.handlePlaybackEnd(
                    generation: requestGeneration,
                    episodeID: observedEpisodeID,
                    engine: engine
                )
            }
        }

        // Only clear the outgoing layer when it is not the active system PiP source.
        // Published nil would detach an active AVSampleBufferDisplayLayer from AVKit.
        if !preservingPiPLayer && standbyEngine == nil {
            sampleBufferDisplayLayer = nil
            sampleBufferPresentationSize = nil
        }

        do {
            let clampedResumeAt = HandoffProtocolV1.clampPositionSeconds(
                resumeAt,
                durationSeconds: engine.duration.seconds
            )
            let finalAutoplay = shouldAutoplay &&
                (!sceneIsBackgrounded || isCustomSampleBufferPiPActive || isCustomSampleBufferPiPStarting)
            if standbyEngine != nil {
                try engine.setRate(speed)
            } else {
                try engine.start(rate: speed, initiallyPaused: clampedResumeAt > 0 || !finalAutoplay)
            }
            if clampedResumeAt > 0 {
                let seeked = await engine.seek(
                    to: CMTime(seconds: clampedResumeAt, preferredTimescale: 600)
                )
                guard seeked else {
                    throw AppError("自研引擎无法重建到保存的播放位置")
                }
                if finalAutoplay { try engine.resume() }
            }
            guard requestGeneration == generation,
                  currentEpisode?.id == observedEpisodeID,
                  customMP4Engine === engine else {
                engine.onFailure = nil
                engine.onPlaybackEnded = nil
                await engine.stopAndWait()
                return false
            }
            // Only attach the renderer after engine.start and any saved-position seek succeed.
            // When preserving PiP this is the same shared display layer already owned by AVKit.
            sampleBufferDisplayLayer = engine.videoDisplayLayer
            sampleBufferPresentationSize = engine.videoPresentationSize
            if standbyEngine != nil && finalAutoplay {
                try engine.resume()
            }
            retainedCustomPiPContext = nil
            activeCustomEngineBox.set(
                engine,
                sessionID: requestGeneration,
                episodeID: observedEpisodeID ?? "UNKNOWN",
                presentationGeneration: presentationGeneration,
                engineID: activePlaybackEngineID
            )
            prepareCustomSampleBufferPiPSessionIfNeeded()
            let itemDuration = engine.duration.seconds
            if itemDuration.isFinite, itemDuration > 0 { duration = itemDuration }
            position = clampedResumeAt
            let trackDurations = engine.demuxer.videoTrack?.samples.map(\.duration) ?? []
            let nominalFrameInterval = PlaybackDecodeAheadPolicy.medianPositiveFrameInterval(trackDurations)
            let sourceFPS: String
            if let interval = nominalFrameInterval {
                let seconds = CMTimeGetSeconds(interval)
                sourceFPS = seconds.isFinite && seconds > 0
                    ? String(format: "%.2f", 1.0 / seconds)
                    : "UNKNOWN"
            } else {
                sourceFPS = "UNKNOWN"
            }
            let presentationSize = engine.videoPresentationSize
            let resolution = "\(Int(presentationSize.width.rounded()))x\(Int(presentationSize.height.rounded()))"
            recordPlaybackTelemetry(
                "CUSTOM_MEDIA_METADATA sessionID=\(requestGeneration) episodeID=\(observedEpisodeID ?? "UNKNOWN") " +
                "codec=\(engine.videoCodecIdentifier) audioCodec=\(engine.audioCodecIdentifier ?? "none") " +
                "resolution=\(resolution) sourceFPS=\(sourceFPS) " +
                "hardwareCodecSupported=\(engine.hardwareCodecSupported) runtimeHardwareAccelerated=\(engine.hardwareAccelerationEnabled.map { String($0) } ?? "UNKNOWN")"
            )
            avPlayer.pause()
            isPlaying = finalAutoplay
            recordPlaybackTelemetry(
                "CUSTOM_ENGINE_ACTIVE sessionID=\(requestGeneration) episodeID=\(observedEpisodeID ?? "UNKNOWN") " +
                "engineID=\(String(describing: ObjectIdentifier(engine))) codec=\(engine.videoCodecIdentifier) " +
                "audio=\(engine.audioCodecIdentifier ?? "none") resumeAt=\(resumeAt) autoplay=\(finalAutoplay) " +
                "state=\(engine.playbackStateDiagnosticDescription)"
            )
            updateHighRateDiagnosticTimer(for: speed)
            onDiagnostic?("自研播放核心已接管 progressive MP4：\(engine.videoCodecIdentifier)")
            return true
        } catch {
            engine.onFailure = nil
            engine.onPlaybackEnded = nil
            if customMP4Engine === engine {
                customMP4Engine = nil
                sampleBufferDisplayLayer = nil
                sampleBufferPresentationSize = nil
            }
            await engine.stopAndWait()
            guard requestGeneration == generation,
                  currentEpisode?.id == observedEpisodeID else { return false }
            customEngineFallbackReason = .customEngineInitializationFailed
            customEngineFallbackDetail = error.localizedDescription
            recordPlaybackTelemetry("CUSTOM_ENGINE_START_FAILED sessionID=\(requestGeneration) episodeID=\(observedEpisodeID ?? "UNKNOWN") error=\(error.localizedDescription)")
            onDiagnostic?("自研播放核心启动/seek 失败，回退 AVPlayer：\(error.localizedDescription)")
            return false
        }
    }

    private func prepareAVPlayerItemVideoOutput(_ item: AVPlayerItem) {
        guard currentVideoOutputItem !== item else { return }
        currentVideoOutput = nil
        currentVideoOutputItem = nil
#if os(iOS)
        if #available(iOS 16.0, *) {
            // Keep the permanent BGRA path for iOS 16+ only when AVPlayer is
            // actually selected. Custom-engine-first startup does not attach it.
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(output)
            currentVideoOutput = output
            currentVideoOutputItem = item
        }
#endif
    }

    private func activateAVPlayerFallbackItem(
        _ item: AVPlayerItem,
        generation requestGeneration: Int,
        resumeAt: Double,
        shouldResume: Bool,
        resumePath: String
    ) async throws -> Bool {
        guard requestGeneration == generation else { return false }
        guard fallbackAVPlayerItem === item else {
            throw AppError("当前分集的 AVPlayer 回退项已被新播放会话替换")
        }
        bindPlaybackPresentationIdentity(
            sessionID: requestGeneration,
            episodeID: currentEpisode?.id ?? "UNKNOWN"
        )

        if avPlayer.currentItem !== item {
            if !isAVPlayerPiPActive {
                avPlayer.pause()
            }
            clearObservers()
            prepareAVPlayerItemVideoOutput(item)
            avPlayer.replaceCurrentItem(with: item)
            installObservers(for: item)
        } else if currentVideoOutputItem !== item {
            prepareAVPlayerItemVideoOutput(item)
        }

        try await waitUntilReadyToPlay(item, generation: requestGeneration)
        guard requestGeneration == generation,
              fallbackAVPlayerItem === item,
              avPlayer.currentItem === item else { return false }
        logReadyItemMetadata(item)

        let itemDuration = item.duration.seconds
        let clampedResumeAt = HandoffProtocolV1.clampPositionSeconds(
            resumeAt,
            durationSeconds: itemDuration
        )
        if clampedResumeAt > 0 {
            let didSeek = await seekAVPlayer(
                to: CMTime(seconds: clampedResumeAt, preferredTimescale: 600)
            )
            guard requestGeneration == generation,
                  fallbackAVPlayerItem === item,
                  avPlayer.currentItem === item else { return false }
            guard didSeek else {
                throw AppError("AVPlayer 回退后无法恢复到上次播放位置")
            }
        }

        if itemDuration.isFinite, itemDuration > 0 {
            duration = itemDuration
        }
        position = clampedResumeAt
        if shouldResume {
            resumeAtSelectedSpeed(path: resumePath)
        } else {
            avPlayer.pause()
            isPlaying = false
        }
        updateHighRateDiagnosticTimer(for: speed)
        return true
    }

    private func waitUntilReadyToPlay(_ item: AVPlayerItem, generation: Int) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            guard generation == self.generation else { throw CancellationError() }
            switch item.status {
            case .readyToPlay:
                return
            case .failed:
                throw item.error ?? AppError("AVPlayerItem 加载失败")
            case .unknown:
                break
            @unknown default:
                break
            }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        throw AppError("等待视频资源就绪超时")
    }

    private func resumeAtSelectedSpeed(path: String = "resume_existing_item") {
        if let customMP4Engine {
            do {
                try customMP4Engine.setRate(speed)
                try customMP4Engine.resume()
                isPlaying = true
            } catch {
                Task { @MainActor [weak self] in
                    await self?.fallbackToAVPlayer(
                        reason: "CustomMP4Engine resumeAtSelectedSpeed failed: \(error.localizedDescription)",
                        routeReason: .customEngineInitializationFailed
                    )
                }
            }
            return
        }
        applyEffectiveSpeed(speed)
        recordPlaybackTelemetry(
            "PLAYBACK_RESUME path=\(path) targetSpeed=\(PlaybackSpeedFormatter.text(speed)) actualRateBefore=\(PlaybackSpeedFormatter.text(avPlayer.rate)) " +
            "timeControlStatusBefore=\(String(describing: avPlayer.timeControlStatus)) " +
            "startupExperiment=\(startupExperimentMode.rawValue) automaticallyWaitsToMinimizeStalling=\(avPlayer.automaticallyWaitsToMinimizeStalling)"
        )
#if os(iOS)
        if #available(iOS 16.0, *) {
            avPlayer.play()
        } else if path == "resume_new_item" && startupExperimentMode == .standardRate {
            avPlayer.rate = speed
        } else {
            avPlayer.playImmediately(atRate: speed)
        }
#else
        avPlayer.playImmediately(atRate: speed)
#endif
        recordPlaybackTelemetry(
            "PLAYBACK_RESUME_RESULT path=\(path) actualRateAfter=\(avPlayer.rate) " +
            "timeControlStatusAfter=\(String(describing: avPlayer.timeControlStatus)) " +
            "reasonForWaitingToPlay=\(avPlayer.reasonForWaitingToPlay.map { String(describing: $0) } ?? "nil")"
        )
    }

    public func clearPlaybackTelemetry() {
        playbackTelemetryEvents.removeAll(keepingCapacity: true)
    }

    private func recordPlaybackTelemetry(_ event: String) {
        onTelemetry?(event)
        playbackTelemetryEvents.append("\(telemetryDateFormatter.string(from: Date())) \(event)")
        if playbackTelemetryEvents.count > 180 { playbackTelemetryEvents.removeFirst(playbackTelemetryEvents.count - 180) }
    }

    private func logReadyItemMetadata(_ item: AVPlayerItem) {
        guard metadataLoggedItem !== item else { return }
        metadataLoggedItem = item
        let track = item.asset.tracks(withMediaType: .video).first
        let codecName: String
        if let untypedDescription = track?.formatDescriptions.first {
            // AVAssetTrack exposes this Objective-C array as [Any]; its elements are CMFormatDescription instances.
            let description = untypedDescription as! CMFormatDescription
            let subtype = CMFormatDescriptionGetMediaSubType(description)
            let bytes: [UInt8] = [
                UInt8((subtype >> 24) & 0xff), UInt8((subtype >> 16) & 0xff),
                UInt8((subtype >> 8) & 0xff), UInt8(subtype & 0xff)
            ]
            let fourCC = String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08X", subtype)
            switch fourCC {
            case "avc1", "avc3": codecName = "H.264/\(fourCC)"
            case "hvc1", "hev1": codecName = "HEVC/\(fourCC)"
            default: codecName = fourCC
            }
        } else { codecName = "UNKNOWN" }
        let fps: String
        if let track, track.nominalFrameRate.isFinite, track.nominalFrameRate > 0 {
            fps = String(format: "%.2f", Double(track.nominalFrameRate))
        } else { fps = "UNKNOWN" }
        let dataRate: String
        if let track, track.estimatedDataRate.isFinite, track.estimatedDataRate > 0 {
            dataRate = String(format: "%.2f Mbps", Double(track.estimatedDataRate) / 1_000_000)
        } else { dataRate = "UNKNOWN" }
        let resolution: String
        if let track, track.naturalSize.width.isFinite, track.naturalSize.height.isFinite,
           track.naturalSize.width > 0, track.naturalSize.height > 0 {
            resolution = "\(Int(abs(track.naturalSize.width)))x\(Int(abs(track.naturalSize.height)))"
        } else { resolution = "UNKNOWN" }
        recordPlaybackTelemetry(
            "VIDEO_METADATA readyToPlay codec=\(codecName) nominalFrameRate=\(fps) estimatedDataRate=\(dataRate) " +
            "resolution=\(resolution) audioTimePitchAlgorithm=\(String(describing: item.audioTimePitchAlgorithm)) " +
            "canPlayFastForward=\(item.canPlayFastForward) automaticallyWaitsToMinimizeStalling=\(avPlayer.automaticallyWaitsToMinimizeStalling) " +
            "isPlaybackLikelyToKeepUp=\(item.isPlaybackLikelyToKeepUp) isPlaybackBufferEmpty=\(item.isPlaybackBufferEmpty)"
        )
    }

    public func setStartupExperimentMode(_ mode: PlaybackStartupExperiment) {
#if os(iOS)
        if #available(iOS 16.0, *), mode == .standardRate { return }
#endif
        guard mode != startupExperimentMode else { return }
        startupExperimentMode = mode
        recordPlaybackTelemetry("EXPERIMENT startupMode=\(mode.rawValue); affects iOS 15 new-item startup only")
    }

    public func setAudioPitchExperimentMode(_ mode: PlaybackAudioPitchExperiment) {
#if os(iOS)
        if #available(iOS 16.0, *) { return }
#endif
        guard mode != audioPitchExperimentMode else { return }
        audioPitchExperimentMode = mode
        if let item = avPlayer.currentItem { applyAudioPitchExperiment(to: item) }
        recordPlaybackTelemetry("EXPERIMENT audioPitchMode=\(mode.rawValue); changed current iOS 15 item immediately")

        // The SampleBuffer synchronizer's pitch algorithm is immutable after
        // construction. Rebuild the current MP4 engine so the A/B switch also
        // applies to AAC that is already playing, while preserving user state.
        guard customMP4Engine != nil,
              currentEpisode != nil,
              !isLoading else { return }
        let resumeAt = position
        let shouldResume = playbackIsActivelyPlaying
        let targetIndex = currentIndex
        Task { @MainActor [weak self] in
            guard let self,
                  !self.isLoading,
                  self.customMP4Engine != nil else { return }
            await self.loadEpisode(
                at: targetIndex,
                resumeAt: resumeAt,
                saveCurrentProgress: false,
                shouldAutoplay: shouldResume
            )
        }
    }

    private func applyAudioPitchExperiment(to item: AVPlayerItem) {
        if audioPitchExperimentItem !== item {
            audioPitchExperimentItem = item
            audioPitchBaselineAlgorithm = item.audioTimePitchAlgorithm
        }
#if os(iOS)
        if #available(iOS 16.0, *) { return }
#endif
        switch audioPitchExperimentMode {
        case .systemDefault: item.audioTimePitchAlgorithm = audioPitchBaselineAlgorithm
        case .spectral: item.audioTimePitchAlgorithm = .spectral
        case .varispeed: item.audioTimePitchAlgorithm = .varispeed
        }
    }

    private func handlePlaybackEnd(
        generation expectedGeneration: Int,
        episodeID: String,
        engine: CustomMP4Engine?,
        item: AVPlayerItem? = nil
    ) {
        guard generation == expectedGeneration,
              currentEpisode?.id == episodeID,
              !isLoading else { return }

        if let engine {
            guard customMP4Engine === engine else { return }
            let endSeconds = engine.duration.seconds
            if endSeconds.isFinite, endSeconds > 0 {
                duration = endSeconds
                position = endSeconds
            }
        } else {
            guard customMP4Engine == nil,
                  let item,
                  avPlayer.currentItem === item else { return }
            let itemDuration = item.duration.seconds
            if itemDuration.isFinite, itemDuration > 0 {
                duration = itemDuration
                position = itemDuration
            }
        }

        // AVPlayer notification and custom callback can race; latch before any timer/transition action.
        guard playbackEndHandledGeneration != expectedGeneration else { return }
        playbackEndHandledGeneration = expectedGeneration

        if stopAtEpisodeEnd {
            stopAtEpisodeEnd = false
            sleepTimerDidFire = true
            clearTransitionState(status: "播完本集定时已触发")
            pausePlayback()
            completionMessage = "本集播放结束，已按定时设置暂停"
            onDiagnostic?("本集结束定时已触发：episode=\(episodeID)，generation=\(expectedGeneration)")
            return
        }

        onDiagnostic?("当前分集已完整结束：episode=\(episodeID)，generation=\(expectedGeneration)")
        // Set the automatic-transition marker before publishing isPlaying=false;
        // SwiftUI must never observe the ended frame as an ordinary user pause.
        advanceAutomatically()
        isPlaying = false
    }

    private func installObservers(for item: AVPlayerItem) {
        let observedGeneration = generation
        let observedEpisodeID = currentEpisode?.id
        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == observedGeneration,
                      self.currentEpisode?.id == observedEpisodeID,
                      self.avPlayer.currentItem === item,
                      self.fallbackAVPlayerItem === item else { return }
                let secondsDuration = item.duration.seconds
                self.duration = secondsDuration.isFinite ? max(0, secondsDuration) : 0
                guard self.customMP4Engine == nil else { return }
                let seconds = time.seconds
                self.position = seconds.isFinite ? max(0, seconds) : 0
                self.isPlaying = self.avPlayer.timeControlStatus == .playing

                if self.position - self.lastProgressWriteSecond >= 8 {
                    self.saveProgress(at: self.position)
                }
            }
        }

        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == observedGeneration,
                      self.currentEpisode?.id == observedEpisodeID,
                      self.fallbackAVPlayerItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    if self.avPlayer.currentItem === item { self.logReadyItemMetadata(item) }
                    self.onDiagnostic?("AVPlayerItem 状态：readyToPlay")
                case .failed:
                    let detail = item.error?.localizedDescription ?? "AVPlayerItem 加载失败"
                    self.errorMessage = detail
                    self.onDiagnostic?("AVPlayerItem 失败：\(detail)")
                case .unknown:
                    self.onDiagnostic?("AVPlayerItem 状态：unknown")
                @unknown default:
                    self.onDiagnostic?("AVPlayerItem 状态：未知")
                }
            }
        }

        playerStatusObservation = avPlayer.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == observedGeneration,
                      self.currentEpisode?.id == observedEpisodeID,
                      self.fallbackAVPlayerItem === item,
                      self.avPlayer.currentItem === item,
                      self.customMP4Engine == nil else { return }
                self.isPlaying = player.timeControlStatus == .playing
                if player.timeControlStatus == .playing {
#if os(iOS)
                    if #available(iOS 16.0, *) {
                        let selectedRate = player.defaultRate
                        if selectedRate.isFinite, selectedRate > 0,
                           self.doubleSpeedState == .off,
                           abs(player.defaultRate - selectedRate) < 0.001,
                           abs(selectedRate - self.speed) > 0.001 {
                            self.selectSpeed(selectedRate)
                        }
                    } else if abs(player.rate - self.speed) > 0.001 {
                        player.rate = self.speed
                    }
#else
                    if abs(player.rate - self.speed) > 0.001 {
                        player.rate = self.speed
                    }
#endif
                    self.restartPrewarmIfNeeded()
                } else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate ||
                            player.timeControlStatus == .paused {
                    self.cancelPrewarmTask()
                    self.activeLoader?.cancelPreload()
                    self.prewarmStatus = "播放暂缓，已保留现有 RAM 缓存；恢复后继续"
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let observedEpisodeID else { return }
                self.handlePlaybackEnd(
                    generation: observedGeneration,
                    episodeID: observedEpisodeID,
                    engine: nil,
                    item: item
                )
            }
        }

        failureObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] note in
            let detail = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == observedGeneration,
                      self.currentEpisode?.id == observedEpisodeID,
                      self.fallbackAVPlayerItem === item,
                      self.avPlayer.currentItem === item else { return }
                self.errorMessage = detail ?? "视频播放失败，请检查网络或更换清晰度"
                self.isPlaying = false
                self.onDiagnostic?("播放结束失败：\(detail ?? "未知错误")")
            }
        }
    }

    private func saveProgress(at seconds: Double) {
        guard let series = currentSeries, let episode = currentEpisode else { return }
        onProgress?(ProgressSnapshot(
            seriesID: series.id,
            title: series.title,
            coverURL: series.coverUrl,
            episodeID: episode.id,
            episodeNumber: episode.number,
            position: seconds.isFinite ? max(0, seconds) : 0,
            duration: duration
        ))
        lastProgressWriteSecond = seconds
    }

    /// Records only meaningful overlay lifecycle changes; the display-link tick itself is never logged.
    public func reportDanmakuRenderDiagnostic(_ value: String) {
        guard danmakuRenderDiagnostic != value else { return }
        danmakuRenderDiagnostic = value
        recordPlaybackTelemetry("DANMAKU_RENDER \(value)")
        onDiagnostic?("DANMAKU_RENDER \(value)")
    }

    public func reportDanmakuRenderEvent(_ value: String) {
        recordPlaybackTelemetry(value)
        onDiagnostic?(value)
    }

    /// Records why SwiftUI did or did not mount the danmaku overlay.
    public func reportDanmakuOverlayGateDiagnostic(_ value: String) {
        let currentState = value.split(separator: ",").first(where: { $0.hasPrefix("state=") })
        guard let currentState else {
            // Layout/visibility context is not a Gate decision and must never
            // replace the single authoritative state stored in the snapshot.
            recordPlaybackTelemetry("DANMAKU_OVERLAY_CONTEXT \(value)")
            onDiagnostic?("DANMAKU_OVERLAY_CONTEXT \(value)")
            return
        }

        let previous = danmakuOverlayGateDiagnostic
        let previousState = previous.split(separator: ",").first(where: { $0.hasPrefix("state=") })
        danmakuOverlayGateDiagnostic = value
        recordPlaybackTelemetry("DANMAKU_GATE_EVALUATE \(value)")
        if previousState != currentState {
            recordPlaybackTelemetry(
                "DANMAKU_GATE_STATE_CHANGED previous=\(previousState.map(String.init) ?? "unknown") " +
                "current=\(currentState) trigger=\(value)"
            )
        }
        recordPlaybackTelemetry("DANMAKU_OVERLAY_GATE \(value)")
        onDiagnostic?("DANMAKU_GATE_EVALUATE \(value)")
    }

    private func recordDanmakuDiagnostic(_ message: String) {
        recordPlaybackTelemetry(message)
        onDiagnostic?(message)
    }

    private func loadDanmaku(seriesID: String, episodeID: String) {
        danmakuRequestID += 1
        let requestID = danmakuRequestID
        let requestGeneration = generation
        danmakuTask?.cancel()
        danmakuTask = nil

        guard showDanmaku else {
            danmakuLoadStatus = "disabled"
            recordDanmakuDiagnostic("DANMAKU_LOAD_SKIPPED reason=disabled seriesID=\(seriesID) episodeID=\(episodeID)")
            return
        }
        guard let client else {
            danmakuLoadStatus = "failed(no-client)"
            recordDanmakuDiagnostic("DANMAKU_LOAD_SKIPPED reason=no-client seriesID=\(seriesID) episodeID=\(episodeID)")
            return
        }

        danmaku = []
        danmakuGeneration += 1
        danmakuRevision += 1
        danmakuLoadStatus = "loading"
        recordDanmakuDiagnostic(
            "DANMAKU_LOAD_START requestID=\(requestID) generation=\(requestGeneration) " +
            "seriesID=\(seriesID) episodeID=\(episodeID)"
        )

        danmakuTask = Task { [weak self] in
            guard let self else { return }
            var cursor: String?
            var seen = Set<String>()
            var pageNumber = 0
            var serverItemCount = 0

            for _ in 0..<100 {
                guard !Task.isCancelled,
                      self.danmakuRequestID == requestID,
                      self.generation == requestGeneration,
                      self.currentEpisode?.id == episodeID else { return }
                do {
                    let page = try await client.listDanmaku(
                        seriesID,
                        episodeId: episodeID,
                        options: DanmakuOptions(cursor: cursor, pageSize: 200)
                    )
                    guard !Task.isCancelled,
                          self.danmakuRequestID == requestID,
                          self.generation == requestGeneration,
                          self.currentEpisode?.id == episodeID else { return }

                    pageNumber += 1
                    serverItemCount += page.items.count
                    let fresh = page.items.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
                    if !fresh.isEmpty {
                        self.danmaku.append(contentsOf: fresh)
                        self.danmakuRevision += 1
                    }
                    self.recordDanmakuDiagnostic(
                        "DANMAKU_PAGE requestID=\(requestID) page=\(pageNumber) " +
                        "serverItems=\(page.items.count) appended=\(fresh.count) " +
                        "total=\(self.danmaku.count) hasMore=\(page.hasMore)"
                    )
                    if !page.hasMore || page.cursor.isEmpty || page.cursor == cursor { break }
                    cursor = page.cursor
                } catch {
                    let nsError = error as NSError
                    let isCancelled = (error is CancellationError)
                        || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
                    if isCancelled || Task.isCancelled { return }
                    guard self.danmakuRequestID == requestID,
                          self.generation == requestGeneration,
                          self.currentEpisode?.id == episodeID else { return }
                    self.danmakuLoadStatus = "failed"
                    self.recordDanmakuDiagnostic(
                        "DANMAKU_LOAD_FAILED requestID=\(requestID) serverItems=\(serverItemCount) " +
                        "error=\(error.localizedDescription)"
                    )
                    self.danmakuTask = nil
                    return
                }
            }

            guard !Task.isCancelled,
                  self.danmakuRequestID == requestID,
                  self.generation == requestGeneration,
                  self.currentEpisode?.id == episodeID else { return }
            self.danmakuLoadStatus = "loaded"
            self.recordDanmakuDiagnostic(
                "DANMAKU_LOAD_COMPLETE requestID=\(requestID) pages=\(pageNumber) " +
                "serverItems=\(serverItemCount) visibleItems=\(self.danmaku.count) " +
                "generation=\(self.danmakuGeneration) revision=\(self.danmakuRevision)"
            )
            self.danmakuTask = nil
        }
    }

    private func cancelPrewarmTask() {
        prewarmTaskID = nil
        prewarmTask?.cancel()
        prewarmTask = nil
        activeLoader?.cancelPreload()
        for loader in prefetchLoaders.values { loader.cancelPreload() }
    }

    private func restartPrewarmIfNeeded() {
        guard PlaybackPrewarmPolicy.shouldRestart(
            sceneIsBackgrounded: sceneIsBackgrounded,
            pictureInPictureActive: isCustomSampleBufferPiPActive || isAVPlayerPiPActive,
            pictureInPictureStarting: isCustomSampleBufferPiPStarting,
            playbackIsActive: playbackIsActivelyPlaying,
            hasCurrentEpisode: currentEpisode != nil,
            prewarmEnabled: labConfig.prewarmEnabled || labConfig.mediaPrefetchEnabled,
            hasRunningTask: prewarmTaskID != nil
        ) else { return }
        schedulePrewarm()
    }

    private func schedulePrewarm() {
        recordPlaybackTelemetry(
            "PREWARM schedule episode=\(currentEpisode?.number ?? -1) index=\(currentIndex) " +
            "resourceEnabled=\(labConfig.prewarmEnabled) bodyEnabled=\(labConfig.mediaPrefetchEnabled) " +
            "budgetMiB=\(effectiveRamBudgetMiB) retained=\(retainedEpisodes) upcoming=\(prewarmEpisodes)"
        )
        cancelPrewarmTask()

        let resourcePrewarmEnabled = labConfig.prewarmEnabled
        let bodyPrefetchEnabled = labConfig.mediaPrefetchEnabled
        guard resourcePrewarmEnabled || bodyPrefetchEnabled, currentEpisode != nil else {
            prewarmStatus = "资源预热与正文预取均已关闭"
            recordPlaybackTelemetry("PREWARM skipped reason=disabled-or-no-current-episode status=\(prewarmStatus)")
            return
        }

        let depth = max(1, labConfig.resourceDepth)
        let sourceIndex = currentIndex
        let firstWanted = sourceIndex + 1
        let endWanted = min(episodeList.count, firstWanted + depth)

        if !resourcePrewarmEnabled {
            releaseUpcomingPrefetches()
        }
        pruneStandbyCachesForWindow()

        let hasUpcoming = firstWanted < episodeList.count
        prewarmStatus = resourcePrewarmEnabled
            ? (hasUpcoming ? "等待稳定播放" : "已经播放到最后一集")
            : "等待当前集 RAM 正文缓存"
        let requestGeneration = generation
        let runID = UUID()
        prewarmTaskID = runID

        recordPlaybackTelemetry(
            "PREWARM started runID=\(runID) generation=\(requestGeneration) firstWanted=\(firstWanted) endWanted=\(endWanted) status=\(prewarmStatus)"
        )
        prewarmTask = Task { @MainActor in
            defer {
                let wasCancelled = Task.isCancelled
                if self.prewarmTaskID == runID {
                    self.prewarmTask = nil
                    self.prewarmTaskID = nil
                    self.recordPlaybackTelemetry(
                        "PREWARM finished runID=\(runID) cancelled=\(wasCancelled) status=\(self.prewarmStatus) bytes=\(self.prewarmedBytes) retained=\(self.retainedEpisodes) upcoming=\(self.prewarmEpisodes)"
                    )
                }
            }

            let playbackDeadline = Date().addingTimeInterval(30)
            while !Task.isCancelled,
                  requestGeneration == self.generation,
                  !self.playbackIsActivelyPlaying {
                guard Date() < playbackDeadline else {
                    self.prewarmStatus = "等待稳定播放超时；恢复播放后会自动重试"
                    self.recordPlaybackTelemetry(
                        "PREWARM wait_timeout runID=\(runID) generation=\(requestGeneration) status=\(self.prewarmStatus)"
                    )
                    self.onDiagnostic?("RAM 预热等待超时：播放器 30 秒内没有进入稳定播放")
                    return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled,
                  requestGeneration == self.generation,
                  self.prewarmTaskID == runID,
                  self.playbackIsActivelyPlaying else { return }

            let delay = UInt64(self.labConfig.delaySeconds) * 1_000_000_000
            if delay > 0 {
                self.prewarmStatus = "正在稳定播放；\(self.labConfig.delaySeconds) 秒后启动预热"
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled,
                  requestGeneration == self.generation,
                  self.prewarmTaskID == runID,
                  self.playbackIsActivelyPlaying else { return }

            let effectiveBudgetMiB = PlaybackLabConfig.effectiveRuntimeBudgetMiB(
                configuredMiB: self.labConfig.ramLimitMiB
            )
            self.effectiveRamBudgetMiB = effectiveBudgetMiB
            let totalBudgetBytes = Int64(effectiveBudgetMiB) * 1024 * 1024
            let perEpisodeCapBytes = Int64(self.labConfig.prefetchLimitMiB) * 1024 * 1024
            self.onDiagnostic?("播放实验室 RAM 预取启动：有效上限 \(effectiveBudgetMiB) MiB（配置 \(self.labConfig.ramLimitMiB) MiB），已看保留 \(self.labConfig.retainedPreviousDepth) 集，后续 \(self.labConfig.resourceDepth) 集，单集上限 \(self.labConfig.prefetchLimitMiB) MiB")
            if bodyPrefetchEnabled, let loader = self.activeLoader, self.playbackIsActivelyPlaying {
                let activeTargetBytes = min(perEpisodeCapBytes, totalBudgetBytes)
                let activeCachedBytes = self.activeCacheProgress?.cachedBytes ?? 0
                let activeAdditionalBytes = max(Int64(0), activeTargetBytes - activeCachedBytes)
                // Give the current episode first claim on the budget. Drop farthest
                // upcoming body caches before evicting watched-episode retention.
                for futureIndex in PlaybackPrewarmPolicy.upcomingEvictionOrder(firstWanted..<endWanted)
                where self.totalCachedBytes() + activeAdditionalBytes > totalBudgetBytes {
                    guard self.episodeList.indices.contains(futureIndex) else { continue }
                    let episode = self.episodeList[futureIndex]
                    self.prefetchLoaders[futureIndex]?.releasePreload()
                    self.prewarmCacheProgress[episode.number] = nil
                    self.refreshPrewarmedByteCount()
                }
                self.evictOldestRetainedIfNeeded(
                    totalBudgetBytes: totalBudgetBytes,
                    reserveBytes: activeAdditionalBytes,
                    excludingUpcomingNumber: Int.min
                )
                if activeTargetBytes > 64 * 1024 {
                    let activeResult: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
                        loader.preload(
                            activeTargetBytes,
                            onProgress: { [weak self] progress in
                                Task { @MainActor [weak self] in
                                    guard let self,
                                          requestGeneration == self.generation,
                                          self.prewarmTaskID == runID else { return }
                                    self.activeCacheProgress = progress
                                    self.refreshPrewarmedByteCount()
                                }
                            },
                            completion: { result in continuation.resume(returning: result) }
                        )
                    }
                    guard !Task.isCancelled, requestGeneration == self.generation, self.prewarmTaskID == runID else { return }
                    switch activeResult {
                    case .success(let progress):
                        self.activeCacheProgress = progress
                        self.warmAssetMetadata(for: self.currentIndex, loader: loader)
                        self.onDiagnostic?("当前集 RAM 正文缓存：\(Self.mib(progress.cachedBytes)) / \(Self.mib(progress.totalBytes)) MiB")
                    case .failure(let error):
                        if !(error is CancellationError) {
                            self.onDiagnostic?("当前集后台 RAM 续缓存失败：\(error.localizedDescription)")
                        }
                    }
                }
            }


            if resourcePrewarmEnabled {
                guard let client = self.client else {
                    self.prewarmStatus = "SDK 未初始化，无法准备后续资源"
                    return
                }

                if hasUpcoming {
                    self.prewarmStatus = bodyPrefetchEnabled
                        ? "准备后续 \(endWanted - firstWanted) 集与 RAM 正文；上限 \(effectiveBudgetMiB) MiB"
                        : "只准备后续播放资源；媒体正文预取已关闭"

                    for nextIndex in firstWanted..<endWanted {
                        guard !Task.isCancelled,
                              requestGeneration == self.generation,
                              self.prewarmTaskID == runID,
                              self.playbackIsActivelyPlaying else { break }

                        if self.transitionPreparingTargetIndex == nextIndex ||
                           (self.preparedTransition?.isCrossSeason == false &&
                            self.preparedTransition?.targetIndex == nextIndex) {
                            continue
                        }
                        let episode = self.episodeList[nextIndex]
                        let episodeNumber = episode.number
                        do {
                            let result: PlaybackResult
                            if let cached = self.freshPrefetchedResult(for: nextIndex) {
                                result = cached
                            } else {
                                result = try await client.resolvePlayback(episode.id)
                                guard !Task.isCancelled, requestGeneration == self.generation, self.prewarmTaskID == runID else { break }
                                self.prefetchedResults[nextIndex] = result
                                self.prefetchedResultTimestamps[nextIndex] = Date()
                            }

                            guard let stream = selectPreferredStream(
                                result.playback.streams,
                                preferredDefinition: self.preferredQuality
                            ) else {
                                throw AppError("服务端没有返回可预热的 MP4 / HLS 流")
                            }

                            if stream.hls {
                                self.prewarmCacheProgress[episodeNumber] = nil
                                if !self.prewarmEpisodes.contains(episodeNumber) {
                                    self.prewarmEpisodes.append(episodeNumber)
                                }
                                self.onDiagnostic?("第 \(episodeNumber) 集播放地址已准备；HLS 正文仍按需加载")
                                continue
                            }

                            guard let url = URL(string: stream.url),
                                  url.scheme == "https" || url.scheme == "http" else {
                                throw AppError("预热集播放地址无效")
                            }

                            var key: [UInt8]?
                            if result.playback.protected || stream.protected {
                                guard let contentKey = result.contentKey else {
                                    if let error = result.contentKeyError { throw error }
                                    throw AppError("预热集缺少内容密钥")
                                }
                                key = try decodeHexKey(contentKey.key)
                            }
                            var sources = [url]
                            if let backup = URL(string: stream.backupUrl),
                               (backup.scheme == "https" || backup.scheme == "http"),
                               backup != url {
                                sources.append(backup)
                            }

                            var loader = self.prefetchLoaders[nextIndex]
                            if loader == nil || self.prefetchedStreamURLs[nextIndex] != canonicalMediaStreamKey(stream.url) {
                                self.prefetchedAssets.removeValue(forKey: nextIndex)?.cancelLoading()
                                loader?.invalidate()
                                loader = StreamLoader(sources: sources, key: key)
                                self.prefetchLoaders[nextIndex] = loader
                                self.prefetchedStreamURLs[nextIndex] = canonicalMediaStreamKey(stream.url)
                            }
                            guard let loader else { throw AppError("无法创建下一集媒体缓存") }

                            if !bodyPrefetchEnabled {
                                let resourceResult: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
                                    loader.preload(64 * 1024, completion: { result in continuation.resume(returning: result) })
                                }
                                guard !Task.isCancelled, requestGeneration == self.generation, self.prewarmTaskID == runID else { break }
                                switch resourceResult {
                                case .success:
                                    if !self.prewarmEpisodes.contains(episodeNumber) {
                                        self.prewarmEpisodes.append(episodeNumber)
                                    }
                                    self.onDiagnostic?("第 \(episodeNumber) 集资源已预热；媒体正文预取已关闭")
                                case .failure(let error):
                                    self.onDiagnostic?("第 \(episodeNumber) 集资源准备失败：\(error.localizedDescription)")
                                }
                                continue
                            }

                            // Current episode and watched retention outrank upcoming body caches.
                            let occupiedOtherBytes = self.totalCachedBytes(excludingUpcomingNumber: episodeNumber)
                            let remainingBudgetBytes = max(Int64(0), totalBudgetBytes - occupiedOtherBytes)
                            let targetBytes = min(perEpisodeCapBytes, remainingBudgetBytes)

                            if targetBytes <= 64 * 1024 {
                                let probeResult: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
                                    loader.preload(64 * 1024, completion: { result in continuation.resume(returning: result) })
                                }
                                guard !Task.isCancelled, requestGeneration == self.generation, self.prewarmTaskID == runID else { break }
                                if case .success = probeResult, !self.prewarmEpisodes.contains(episodeNumber) {
                                    self.prewarmEpisodes.append(episodeNumber)
                                }
                                continue
                            }

                            let preloadResult: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
                                loader.preload(
                                    targetBytes,
                                    onProgress: { [weak self] progress in
                                        Task { @MainActor [weak self] in
                                            guard let self,
                                                  requestGeneration == self.generation,
                                                  self.prewarmTaskID == runID else { return }
                                            self.prewarmCacheProgress[episodeNumber] = progress
                                            self.refreshPrewarmedByteCount()
                                        }
                                    },
                                    completion: { result in continuation.resume(returning: result) }
                                )
                            }
                            guard !Task.isCancelled, requestGeneration == self.generation, self.prewarmTaskID == runID else { break }

                            switch preloadResult {
                            case .success(let progress):
                                self.prewarmCacheProgress[episodeNumber] = progress
                                if !self.prewarmEpisodes.contains(episodeNumber) {
                                    self.prewarmEpisodes.append(episodeNumber)
                                }
                                // Warm container metadata for the immediate next 2 episodes (no video decoder slot allocated).
                                if nextIndex <= sourceIndex + 2 {
                                    self.warmAssetMetadata(for: nextIndex, loader: loader)
                                }
                                let cacheDescription = progress.isComplete
                                    ? "整集 \(Self.mib(progress.totalBytes)) MiB 已在 RAM"
                                    : "\(Self.mib(progress.cachedBytes)) / \(Self.mib(progress.totalBytes)) MiB"
                                self.onDiagnostic?("第 \(episodeNumber) 集预热完成：\(cacheDescription)，可用额度 \(Self.mib(targetBytes)) MiB")
                            case .failure(let error):
                                if !(error is CancellationError) {
                                    self.onDiagnostic?("第 \(episodeNumber) 集正文预缓存失败：\(error.localizedDescription)")
                                }
                            }
                            self.refreshPrewarmedByteCount()
                        } catch {
                            if !(error is CancellationError) {
                                self.onDiagnostic?("第 \(episodeNumber) 集预热失败：\(error.localizedDescription)")
                            }
                            if error is CancellationError { break }
                        }
                    }
                }
            }

            guard !Task.isCancelled, requestGeneration == self.generation, self.prewarmTaskID == runID else { return }



            self.refreshPrewarmedByteCount()
            if resourcePrewarmEnabled {
                if self.prewarmEpisodes.isEmpty && self.retainedEpisodes.isEmpty {
                    self.prewarmStatus = "没有可预热的后续集"
                } else if bodyPrefetchEnabled {
                    self.prewarmStatus = "已看保留 \(self.retainedEpisodes.count) 集 · 后续已备 \(self.prewarmEpisodes.count) 集"
                } else {
                    self.prewarmStatus = "已准备 \(self.prewarmEpisodes.count) 集资源；正文预取已关闭"
                }
            } else {
                self.prewarmStatus = bodyPrefetchEnabled
                    ? "当前集 RAM 正文缓存已更新"
                    : "资源预热与正文预取均已关闭"
            }

            // Start low-resolution preview decoding only after this run's media
            // byte-prefetch work has completed, avoiding competition for bandwidth.
            self.allowPreviewExtraction(for: requestGeneration)
        }
    }

    private static func mib(_ bytes: Int64) -> String {
        String(format: "%.1f", Double(max(0, bytes)) / 1_048_576)
    }

    private func warmAssetMetadata(for index: Int, loader: StreamLoader) {
        guard episodeList.indices.contains(index) else { return }
        let asset: AVURLAsset
        if index == currentIndex {
            asset = currentAsset ?? prefetchedAssets[index] ?? loader.makeAsset()
        } else {
            asset = prefetchedAssets[index] ?? loader.makeAsset()
            prefetchedAssets[index] = asset
        }
        let requestGeneration = generation
        asset.loadValuesAsynchronously(forKeys: ["playable", "tracks", "duration"]) { [weak self, weak asset] in
            guard let asset else { return }
            Task { @MainActor [weak self, weak asset] in
                guard let self, let asset,
                      requestGeneration == self.generation,
                      self.episodeList.indices.contains(index),
                      abs(index - self.currentIndex) <= 1 else { return }
                self.warmedPreviewAssets[index] = asset
                if self.previewExtractionAllowedGeneration == requestGeneration {
                    self.updatePreviewExtractionForSpeed()
                }
            }
        }
    }

    private func allowPreviewExtraction(for requestGeneration: Int) {
        guard requestGeneration == generation else { return }
        previewExtractionAllowedGeneration = requestGeneration
        updatePreviewExtractionForSpeed()
    }

    /// Only iOS 15 defers speculative neighbor decoding above 2x; iOS 16+ keeps v1.0.37 behavior.
    private var shouldDeferPreviewExtractionForHighRate: Bool {
        if #available(iOS 16.0, *) { return false }
        return speed > 2.0
    }

    private func updatePreviewExtractionForSpeed() {
        if shouldDeferPreviewExtractionForHighRate {
            for generator in previewGenerators.values {
                generator.cancelAllCGImageGeneration()
            }
            previewGenerators.removeAll()
            return
        }
        guard previewExtractionAllowedGeneration == generation else { return }
        let indices = Self.episodePreviewWindowIndices(
            currentIndex: currentIndex,
            episodeCount: episodeList.count
        )
        for index in indices {
            if let asset = warmedPreviewAssets[index] {
                extractFirstFramePreview(for: index, asset: asset, generation: generation)
            }
        }
    }

    private func extractFirstFramePreview(for index: Int, asset: AVURLAsset, generation requestGeneration: Int) {
        guard requestGeneration == generation,
              !shouldDeferPreviewExtractionForHighRate,
              episodeList.indices.contains(index),
              abs(index - currentIndex) <= 1,
              prefetchedPreviews[index] == nil,
              previewGenerators[index] == nil else { return }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 540, height: 960)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)
        previewGenerators[index] = generator

        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: .zero)]) { [weak self] _, cgImage, _, result, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.previewGenerators[index] === generator else { return }
                self.previewGenerators.removeValue(forKey: index)
                guard requestGeneration == self.generation,
                      self.episodeList.indices.contains(index),
                      abs(index - self.currentIndex) <= 1,
                      result == .succeeded,
                      let cgImage else { return }
                self.prefetchedPreviews[index] = cgImage
                self.syncNeighborPreviews()
            }
        }
    }

    private func cancelPreviewGenerationWork() {
        for generator in previewGenerators.values { generator.cancelAllCGImageGeneration() }
        previewGenerators.removeAll()
        warmedPreviewAssets.removeAll()
        previewExtractionAllowedGeneration = nil
    }

    private func pruneEpisodePreviews() {
        let keep = Set(Self.episodePreviewWindowIndices(
            currentIndex: currentIndex,
            episodeCount: episodeList.count
        ))
        for index in Array(prefetchedPreviews.keys) where !keep.contains(index) {
            prefetchedPreviews.removeValue(forKey: index)
        }
        for index in Array(previewGenerators.keys) where !keep.contains(index) {
            previewGenerators.removeValue(forKey: index)?.cancelAllCGImageGeneration()
        }
        for index in Array(warmedPreviewAssets.keys) where !keep.contains(index) {
            warmedPreviewAssets.removeValue(forKey: index)
        }
        syncNeighborPreviews()
    }

    private func syncNeighborPreviews() {
        previousEpisodePreview = currentIndex > 0 ? prefetchedPreviews[currentIndex - 1] : nil
        currentEpisodePreview = prefetchedPreviews[currentIndex]
        nextEpisodePreview = currentIndex + 1 < episodeList.count
            ? prefetchedPreviews[currentIndex + 1]
            : nil
    }

    private func totalCachedBytes(excludingUpcomingNumber excludedNumber: Int? = nil) -> Int64 {
        let active = activeCacheProgress?.cachedBytes ?? 0
        let retained = retainedCacheProgress.values.reduce(Int64(0)) { $0 + $1.cachedBytes }
        let upcoming = prewarmCacheProgress.reduce(Int64(0)) { partial, entry in
            entry.key == excludedNumber ? partial : partial + entry.value.cachedBytes
        }
        return active + retained + upcoming
    }

    private func evictOldestRetainedIfNeeded(
        totalBudgetBytes: Int64,
        reserveBytes: Int64,
        excludingUpcomingNumber excludedNumber: Int
    ) {
        while totalCachedBytes(excludingUpcomingNumber: excludedNumber) + reserveBytes > totalBudgetBytes {
            let retainedIndices = prefetchLoaders.keys.filter { $0 < currentIndex }.sorted()
            guard let oldestIndex = retainedIndices.first else { break }
            removeStandby(at: oldestIndex)
            if episodeList.indices.contains(oldestIndex) {
                let number = episodeList[oldestIndex].number
                retainedCacheProgress.removeValue(forKey: number)
                retainedEpisodes.removeAll { $0 == number }
            }
            refreshPrewarmedByteCount()
        }
    }

    private func freshPrefetchedResult(for index: Int) -> PlaybackResult? {
        guard let result = prefetchedResults[index] else {
            prefetchedResultTimestamps[index] = nil
            return nil
        }
        let age = Date().timeIntervalSince(prefetchedResultTimestamps[index] ?? .distantPast)
        guard age >= 0, age <= prefetchedResultTTL else {
            prefetchedResults[index] = nil
            prefetchedResultTimestamps[index] = nil
            onDiagnostic?("第 \(episodeList.indices.contains(index) ? episodeList[index].number : index + 1) 集解析缓存已超过 20 分钟，重新获取播放地址")
            return nil
        }
        return result
    }

    private func takeFreshPrefetchedResult(for index: Int) -> PlaybackResult? {
        let result = freshPrefetchedResult(for: index)
        if result != nil {
            prefetchedResults[index] = nil
            prefetchedResultTimestamps[index] = nil
        }
        return result
    }

    private func removeStandby(at index: Int) {
        prefetchedAssets.removeValue(forKey: index)?.cancelLoading()
        prefetchLoaders.removeValue(forKey: index)?.invalidate()
        prefetchedStreamURLs[index] = nil
        prefetchedResults[index] = nil
        prefetchedResultTimestamps[index] = nil
    }

    private func pruneStandbyCachesForWindow() {
        guard !episodeList.isEmpty else {
            releaseAllPrefetches(clearActive: false)
            return
        }
        let minKeep = max(0, currentIndex - labConfig.retainedPreviousDepth)
        let maxKeep = labConfig.prewarmEnabled
            ? min(episodeList.count - 1, currentIndex + max(1, labConfig.resourceDepth))
            : currentIndex

        let allKeys = Set(prefetchLoaders.keys)
            .union(prefetchedResults.keys)
            .union(prefetchedStreamURLs.keys)
            .union(prefetchedAssets.keys)

        for idx in allKeys where idx < minKeep || idx > maxKeep || idx == currentIndex {
            removeStandby(at: idx)
        }

        let retainedNumbers = Set((minKeep..<currentIndex).map { episodeList[$0].number })
        retainedEpisodes = retainedEpisodes.filter { retainedNumbers.contains($0) }.sorted()
        retainedCacheProgress = retainedCacheProgress.filter { retainedNumbers.contains($0.key) }

        let upcomingRange = (currentIndex + 1)..<min(episodeList.count, maxKeep + 1)
        let upcomingNumbers = Set(upcomingRange.map { episodeList[$0].number })
        prewarmEpisodes = prewarmEpisodes.filter { upcomingNumbers.contains($0) }.sorted()
        prewarmCacheProgress = prewarmCacheProgress.filter { upcomingNumbers.contains($0.key) }

        pruneEpisodePreviews()
        refreshPrewarmedByteCount()
    }

    private func refreshPrewarmedByteCount() {
        let headerBytes: Int64 = 64 * 1024
        let activeBytes = max(0, (activeCacheProgress?.cachedBytes ?? 0) - headerBytes)
        let retainedBytes = retainedCacheProgress.values.reduce(Int64(0)) {
            $0 + max(0, $1.cachedBytes - headerBytes)
        }
        let upcomingBytes = prewarmCacheProgress.values.reduce(Int64(0)) {
            $0 + max(0, $1.cachedBytes - headerBytes)
        }
        prewarmedBytes = activeBytes + retainedBytes + upcomingBytes
    }

    private func releaseUpcomingPrefetches() {
        let upcomingKeys = Set(prefetchLoaders.keys)
            .union(prefetchedResults.keys)
            .union(prefetchedStreamURLs.keys)
            .union(prefetchedAssets.keys)
            .filter { $0 > currentIndex }
        for idx in upcomingKeys {
            removeStandby(at: idx)
        }
        prewarmEpisodes = []
        prewarmCacheProgress = [:]
        refreshPrewarmedByteCount()
    }

    private func releaseAllPrefetches(clearActive: Bool) {
        cancelPreviewGenerationWork()
        let currentPreview = clearActive ? nil : prefetchedPreviews[currentIndex]
        prefetchedPreviews.removeAll()
        if let currentPreview { prefetchedPreviews[currentIndex] = currentPreview }
        syncNeighborPreviews()
        for asset in prefetchedAssets.values { asset.cancelLoading() }
        prefetchedAssets.removeAll()
        for loader in prefetchLoaders.values { loader.invalidate() }
        prefetchLoaders.removeAll()
        prefetchedResults.removeAll()
        prefetchedResultTimestamps.removeAll()
        prefetchedStreamURLs.removeAll()
        retainedEpisodes = []
        retainedCacheProgress = [:]
        prewarmEpisodes = []
        prewarmCacheProgress = [:]
        if clearActive {
            activeCacheProgress = nil
        }
        refreshPrewarmedByteCount()
    }

    private func clearObservers() {
        if let timeObserver {
            avPlayer.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
        itemStatusObservation = nil
        playerStatusObservation = nil
    }
}


private extension PlayerManager {
    func clearTransitionState(status: String, preserveLoaderToPrefetch: Bool = false) {
        transitionWatcherTask?.cancel()
        transitionWatcherTask = nil
        transitionPrepareGeneration &+= 1
        transitionPrepareInFlight = false
        transitionPreparingTargetIndex = nil
        transitionNoNextEpisodeID = nil
        transitionRetryAfterUptime = 0
        standbySampleBufferDisplayLayer = nil
        let prepared = preparedTransition
        preparedTransition = nil
        transitionStatus = status
        guard let prepared else { return }
        if let standby = prepared.standbyCustomEngine, standby !== customMP4Engine {
            standby.onFailure = nil
            standby.onPlaybackEnded = nil
            standby.onDiagnostic = nil
            standby.pause()
            standby.stop()
            Task { @MainActor in await standby.stopAndWait() }
        }
        let canReturnToPrefetch = preserveLoaderToPrefetch &&
            !prepared.isCrossSeason &&
            prepared.targetSeries.id == currentSeries?.id &&
            episodeList.indices.contains(prepared.targetIndex) &&
            episodeList[prepared.targetIndex].id == prepared.episode.id &&
            prepared.targetIndex != currentIndex &&
            prefetchLoaders[prepared.targetIndex] == nil
        if canReturnToPrefetch, let loader = prepared.loader, loader !== activeLoader {
            prefetchLoaders[prepared.targetIndex] = loader
            prefetchedResults[prepared.targetIndex] = prepared.result
            prefetchedResultTimestamps[prepared.targetIndex] = Date()
            prefetchedStreamURLs[prepared.targetIndex] = canonicalMediaStreamKey(prepared.stream.url)
            if let asset = prepared.asset, asset !== currentAsset {
                prefetchedAssets[prepared.targetIndex] = asset
            }
            return
        }
        if let loader = prepared.loader, loader !== activeLoader {
            loader.invalidate()
        }
        if let asset = prepared.asset, asset !== currentAsset {
            asset.cancelLoading()
        }
    }

    func consumePreparedTransition(_ prepared: PreparedEpisodeTransition) {
        guard preparedTransition === prepared else { return }
        transitionWatcherTask?.cancel()
        transitionWatcherTask = nil
        transitionPrepareGeneration &+= 1
        transitionPrepareInFlight = false
        transitionPreparingTargetIndex = nil
        standbySampleBufferDisplayLayer = nil
        preparedTransition = nil
        transitionStatus = "下集资源已交接"
        if let standby = prepared.standbyCustomEngine, standby !== customMP4Engine {
            standby.pause()
            standby.stop()
            Task { @MainActor in await standby.stopAndWait() }
        }
        if let loader = prepared.loader, loader !== activeLoader {
            loader.invalidate()
        }
        if let asset = prepared.asset, asset !== currentAsset {
            asset.cancelLoading()
        }
    }

    func startTransitionWatcher() {
        transitionWatcherTask?.cancel()
        transitionWatcherTask = nil
        guard labConfig.transitionMode != .classic, currentEpisode != nil else {
            transitionStatus = "经典模式（不提前衔接）"
            return
        }
        let watchedGeneration = generation
        let watchedEpisodeID = currentEpisode?.id ?? ""
        if transitionRelayDisabledForEpisodeID != watchedEpisodeID {
            transitionRelayDisabledForEpisodeID = nil
        }
        let dualRelayActive = labConfig.transitionMode == .dualRelay &&
            transitionRelayDisabledForEpisodeID != watchedEpisodeID &&
            labConfig.enginePolicy == .automatic &&
            customMP4Engine != nil &&
            currentStreamIsHLS == false &&
            !sceneIsBackgrounded &&
            !isCustomSampleBufferPiPActive &&
            !isCustomSampleBufferPiPStarting &&
            !isAVPlayerPiPActive
        if labConfig.transitionMode == .dualRelay &&
            transitionRelayDisabledForEpisodeID == watchedEpisodeID {
            transitionStatus = "方案 A 待命（距片尾 \(labConfig.queueLeadSeconds) 秒预排）"
        } else if dualRelayActive {
            transitionStatus = "双核待命（距片尾 \(labConfig.relayLeadSeconds) 秒热启）"
        } else {
            transitionStatus = "队列待命（距片尾 \(labConfig.queueLeadSeconds) 秒预排）"
        }

        transitionWatcherTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                guard self.generation == watchedGeneration,
                      (self.currentEpisode?.id ?? "") == watchedEpisodeID else { return }
                let config = self.labConfig
                if config.transitionMode == .classic || self.stopAtEpisodeEnd {
                    self.clearTransitionState(status: self.stopAtEpisodeEnd
                        ? "播完本集定时已开启，已取消提前衔接"
                        : "经典模式（不提前衔接）")
                    return
                }
                let remaining: Double
                if self.duration.isFinite, self.duration > 0,
                   self.position.isFinite, self.position >= 0 {
                    remaining = max(0, self.duration - self.position) / max(0.5, Double(self.speed))
                } else {
                    remaining = .infinity
                }

                if !self.isLoading, self.playbackIsActivelyPlaying, self.preparedTransition == nil,
                   !self.transitionPrepareInFlight,
                   self.transitionNoNextEpisodeID != watchedEpisodeID,
                   ProcessInfo.processInfo.systemUptime >= self.transitionRetryAfterUptime {
                    let canUseDualRelay = config.transitionMode == .dualRelay &&
                        self.transitionRelayDisabledForEpisodeID != watchedEpisodeID &&
                        self.labConfig.enginePolicy == .automatic &&
                        self.customMP4Engine != nil &&
                        self.currentStreamIsHLS == false &&
                        !self.sceneIsBackgrounded &&
                        !self.isCustomSampleBufferPiPActive &&
                        !self.isCustomSampleBufferPiPStarting &&
                        !self.isAVPlayerPiPActive
                    let effectiveMode: EpisodeTransitionMode = canUseDualRelay ? .dualRelay : .queue
                    let lead = effectiveMode == .dualRelay
                        ? Double(config.relayLeadSeconds)
                        : Double(config.queueLeadSeconds)
                    if lead == 0 || remaining <= lead {
                        await self.prepareNextTransition(mode: effectiveMode, expectedGeneration: watchedGeneration)
                        guard !Task.isCancelled,
                              self.generation == watchedGeneration,
                              (self.currentEpisode?.id ?? "") == watchedEpisodeID else { return }
                    }
                }

                let dualRelayStillSafe = config.transitionMode == .dualRelay &&
                    self.labConfig.enginePolicy == .automatic &&
                    self.customMP4Engine != nil &&
                    self.currentStreamIsHLS == false &&
                    !self.sceneIsBackgrounded &&
                    !self.isCustomSampleBufferPiPActive &&
                    !self.isCustomSampleBufferPiPStarting &&
                    !self.isAVPlayerPiPActive
                if let prepared = self.preparedTransition,
                   prepared.mode == .dualRelay,
                   !dualRelayStillSafe {
                    self.transitionRelayDisabledForEpisodeID = watchedEpisodeID
                    self.clearTransitionState(
                        status: "后台/PiP/内存保护：双核已释放，降级方案 A",
                        preserveLoaderToPrefetch: true
                    )
                    if !self.sceneIsBackgrounded ||
                        self.isCustomSampleBufferPiPActive ||
                        self.isCustomSampleBufferPiPStarting ||
                        self.isAVPlayerPiPActive {
                        self.startTransitionWatcher()
                    }
                    return
                }

                if let prepared = self.preparedTransition,
                   !self.isLoading,
                   prepared.sourceGeneration == watchedGeneration,
                   prepared.sourceEpisodeID == watchedEpisodeID,
                   prepared.mode == .dualRelay,
                   let standby = prepared.standbyCustomEngine {
                    if config.relayPrerenderFirstFrame && !prepared.standbyFirstFrameReady {
                        do {
                            _ = try standby.displayTick(refreshRate: 60)
                            prepared.standbyFirstFrameReady = standby.hasEnqueuedFirstFrame &&
                                (standby.audioPipeline?.isPrimed ?? true)
                        } catch {
                            self.transitionRelayDisabledForEpisodeID = watchedEpisodeID
                            self.onDiagnostic?("双核副核预热失败，降级为方案 A：\(error.localizedDescription)")
                            self.clearTransitionState(
                                status: "副核预热失败，已降级方案 A",
                                preserveLoaderToPrefetch: true
                            )
                            self.transitionRetryAfterUptime = ProcessInfo.processInfo.systemUptime + 2.0
                            self.startTransitionWatcher()
                            return
                        }
                    }
                    let ready = config.relayPrerenderFirstFrame
                        ? prepared.standbyFirstFrameReady
                        : true
                    let remainingMs = remaining * 1000.0
                    if ready,
                       config.relayPrerenderFirstFrame,
                       config.relayHandoffLeadMs > 0,
                       remainingMs <= Double(config.relayHandoffLeadMs) {
                        self.beginPreparedAutomaticTransition(prepared)
                        return
                    }
                }

                let delay: UInt64
                if !self.playbackIsActivelyPlaying {
                    delay = 250_000_000
                } else if let prepared = self.preparedTransition,
                   prepared.mode == .dualRelay,
                   config.relayPrerenderFirstFrame,
                   !prepared.standbyFirstFrameReady {
                    delay = 16_666_667
                } else if self.transitionNoNextEpisodeID == watchedEpisodeID {
                    delay = 1_000_000_000
                } else if remaining <= 1.5 {
                    delay = 35_000_000
                } else {
                    delay = 200_000_000
                }
                try? await Task.sleep(nanoseconds: delay)
            }
        }
    }

    func beginPreparedAutomaticTransition(_ prepared: PreparedEpisodeTransition) {
        guard preparedTransition === prepared,
              prepared.sourceGeneration == generation,
              prepared.sourceEpisodeID == (currentEpisode?.id ?? ""),
              !isLoading,
              !stopAtEpisodeEnd else { return }
        lastTransitionWasAuto = true
        transitionStartUptime = ProcessInfo.processInfo.systemUptime
        transitionStatus = prepared.mode == .dualRelay
            ? "双核接力交接第 \(prepared.episode.number) 集"
            : "队列预排交接第 \(prepared.episode.number) 集"
        transitionWatcherTask?.cancel()
        transitionWatcherTask = nil
        Task { @MainActor [weak self] in
            guard let self,
                  self.lastTransitionWasAuto,
                  self.generation == prepared.sourceGeneration,
                  (self.currentEpisode?.id ?? "") == prepared.sourceEpisodeID else { return }
            guard self.preparedTransition === prepared else {
                self.advanceAutomatically()
                return
            }
            await self.loadEpisode(at: prepared.targetIndex, resumeAt: 0, allowPreparedTransition: true)
        }
    }

    func advanceAutomatically() {
        lastTransitionWasAuto = true
        transitionStartUptime = ProcessInfo.processInfo.systemUptime
        if let prepared = preparedTransition,
           prepared.sourceGeneration == generation,
           prepared.sourceEpisodeID == (currentEpisode?.id ?? "") {
            beginPreparedAutomaticTransition(prepared)
            return
        }
        if currentIndex + 1 < episodeList.count {
            let nextIndex = currentIndex + 1
            let sourceGeneration = generation
            let sourceEpisodeID = currentEpisode?.id ?? ""
            Task { @MainActor [weak self] in
                guard let self,
                      self.lastTransitionWasAuto,
                      self.generation == sourceGeneration,
                      (self.currentEpisode?.id ?? "") == sourceEpisodeID else { return }
                await self.loadEpisode(at: nextIndex, resumeAt: 0, allowPreparedTransition: true)
            }
            return
        }
        guard labConfig.transitionMode != .classic, labConfig.queueCrossSeason else {
            saveProgress()
            completionMessage = "已经播放到最后一集"
            sampleBufferPiPSession?.invalidatePlaybackState()
            lastTransitionWasAuto = false
            transitionStartUptime = nil
            return
        }
        let expectedGeneration = generation
        let sourceEpisodeID = currentEpisode?.id ?? ""
        let requestedMode: EpisodeTransitionMode = labConfig.transitionMode == .dualRelay &&
            transitionRelayDisabledForEpisodeID != sourceEpisodeID &&
            customMP4Engine != nil &&
            currentStreamIsHLS == false &&
            !sceneIsBackgrounded &&
            !isCustomSampleBufferPiPActive &&
            !isCustomSampleBufferPiPStarting &&
            !isAVPlayerPiPActive &&
            labConfig.enginePolicy == .automatic ? .dualRelay : .queue
        Task { @MainActor [weak self] in
            guard let self,
                  self.lastTransitionWasAuto,
                  self.generation == expectedGeneration,
                  (self.currentEpisode?.id ?? "") == sourceEpisodeID else { return }
            while self.transitionPrepareInFlight && self.generation == expectedGeneration {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard self.lastTransitionWasAuto,
                      self.generation == expectedGeneration,
                      (self.currentEpisode?.id ?? "") == sourceEpisodeID else { return }
            }
            if self.preparedTransition == nil {
                await self.prepareNextTransition(
                    mode: requestedMode,
                    expectedGeneration: expectedGeneration,
                    force: true
                )
            }
            guard self.lastTransitionWasAuto,
                  !self.stopAtEpisodeEnd,
                  self.generation == expectedGeneration,
                  (self.currentEpisode?.id ?? "") == sourceEpisodeID else { return }
            guard let prepared = self.preparedTransition,
                  prepared.sourceEpisodeID == (self.currentEpisode?.id ?? "") else {
                self.saveProgress()
                self.completionMessage = "已经播放到最后一集"
                self.lastTransitionWasAuto = false
                self.transitionStartUptime = nil
                return
            }
            await self.loadEpisode(at: prepared.targetIndex, resumeAt: 0, allowPreparedTransition: true)
        }
    }

    func resolveNextEpisodeTarget(allowCrossSeason: Bool) async throws
        -> (series: Series, episodes: [Episode], album: Album?, index: Int, isCrossSeason: Bool)? {
        guard let series = currentSeries else { return nil }
        if currentIndex + 1 < episodeList.count {
            return (series, episodeList, currentAlbum, currentIndex + 1, false)
        }
        guard allowCrossSeason,
              (series.isMultiSeason || !series.relatedAlbumId.isEmpty),
              let client else { return nil }

        var album = currentAlbum
        if album == nil {
            if !series.relatedAlbumId.isEmpty {
                album = try await client.getAlbum(series.relatedAlbumId)
            } else {
                album = try await client.seasons(series.id)
            }
        }
        guard let album else { return nil }
        let activeSeasonIndex = series.seasonIndex > 0
            ? series.seasonIndex
            : (album.seasons.first(where: { $0.seriesId == series.id })?.index ?? 0)
        let nextSeasons = album.seasons
            .filter { $0.index > activeSeasonIndex }
            .sorted { $0.index < $1.index }
        for season in nextSeasons {
            let nextSeries = try await client.getSeries(season.seriesId)
            let page = try await client.listEpisodes(
                season.seriesId,
                options: EpisodeOptions(pageSize: 300)
            )
            let episodes = page.items.sorted { $0.number < $1.number }
            guard let targetIndex = episodes.firstIndex(where: { $0.number == 1 && $0.playable })
                    ?? episodes.firstIndex(where: { $0.playable }) else { continue }
            return (nextSeries, episodes, album, targetIndex, true)
        }
        return nil
    }

    func prepareNextTransition(
        mode requestedMode: EpisodeTransitionMode,
        expectedGeneration: Int,
        force: Bool = false
    ) async {
        guard !transitionPrepareInFlight,
              preparedTransition == nil,
              generation == expectedGeneration,
              let currentEpisodeID = currentEpisode?.id,
              transitionNoNextEpisodeID != currentEpisodeID,
              (force || ProcessInfo.processInfo.systemUptime >= transitionRetryAfterUptime),
              let currentSeries,
              let client else { return }
        transitionPrepareGeneration &+= 1
        let prepareGeneration = transitionPrepareGeneration
        transitionPrepareInFlight = true
        var candidateLoader: StreamLoader?
        var candidateAsset: AVURLAsset?
        var candidateStandby: CustomMP4Engine?
        var candidatePrefetchIndex: Int?
        var candidateEpisodeID: String?
        var candidateWasExistingPrefetch = false
        var candidateStreamKey: String?
        var candidatePlaybackResult: Openhongguo.PlaybackResult?
        func restoreOrDiscardCandidateResources() {
            if transitionPrepareGeneration == prepareGeneration {
                transitionPreparingTargetIndex = nil
            }
            guard let index = candidatePrefetchIndex,
                  self.currentSeries?.id == currentSeries.id,
                  self.episodeList.indices.contains(index),
                  self.episodeList[index].id == candidateEpisodeID,
                  self.currentIndex != index else {
                candidateAsset?.cancelLoading()
                candidateLoader?.invalidate()
                candidateAsset = nil
                candidateLoader = nil
                return
            }
            if let result = candidatePlaybackResult {
                self.prefetchedResults[index] = result
                self.prefetchedResultTimestamps[index] = Date()
            }
            if candidateWasExistingPrefetch,
               self.prefetchLoaders[index] == nil,
               let loader = candidateLoader {
                self.prefetchLoaders[index] = loader
                if let key = candidateStreamKey { self.prefetchedStreamURLs[index] = key }
                if let asset = candidateAsset { self.prefetchedAssets[index] = asset }
                candidateLoader = nil
                candidateAsset = nil
                return
            }
            candidateAsset?.cancelLoading()
            candidateLoader?.invalidate()
            candidateAsset = nil
            candidateLoader = nil
        }
        defer {
            if transitionPrepareGeneration == prepareGeneration {
                transitionPrepareInFlight = false
                transitionPreparingTargetIndex = nil
            }
            restartPrewarmIfNeeded()
        }

        do {
            let target = try await resolveNextEpisodeTarget(allowCrossSeason: labConfig.queueCrossSeason)
            guard generation == expectedGeneration,
                  transitionPrepareGeneration == prepareGeneration,
                  (self.currentEpisode?.id ?? "") == currentEpisodeID else { return }
            guard let target else {
                transitionNoNextEpisodeID = currentEpisodeID
                transitionStatus = "已是最后一集"
                return
            }
            transitionPreparingTargetIndex = target.isCrossSeason ? nil : target.index
            candidatePrefetchIndex = target.isCrossSeason ? nil : target.index
            if !force {
                let remaining = duration > 0 && duration.isFinite && position.isFinite
                    ? max(0, duration - position) / max(0.5, Double(speed))
                    : .infinity
                let lead = requestedMode == .dualRelay
                    ? Double(labConfig.relayLeadSeconds)
                    : Double(labConfig.queueLeadSeconds)
                guard lead == 0 || remaining <= lead else { return }
            }

            transitionStatus = requestedMode == .dualRelay
                ? "正在启动副核预热第 \(target.episodes[target.index].number) 集…"
                : "正在预排第 \(target.episodes[target.index].number) 集…"

            let episode = target.episodes[target.index]
            candidateEpisodeID = episode.id
            let result: Openhongguo.PlaybackResult
            if !target.isCrossSeason, let cached = takeFreshPrefetchedResult(for: target.index) {
                result = cached
            } else {
                result = try await client.resolvePlayback(episode.id)
            }
            candidatePlaybackResult = result
            guard generation == expectedGeneration,
                  transitionPrepareGeneration == prepareGeneration,
                  (self.currentEpisode?.id ?? "") == currentEpisodeID else {
                restoreOrDiscardCandidateResources()
                return
            }
            guard let stream = selectPreferredStream(result.playback.streams, preferredDefinition: preferredQuality) else {
                throw AppError("服务端没有返回可预热的 MP4 / HLS 流")
            }
            guard let url = URL(string: stream.url), url.scheme == "https" || url.scheme == "http" else {
                throw AppError("预热集播放地址无效")
            }

            let item: AVPlayerItem
            var loader: StreamLoader?
            var asset: AVURLAsset?
            if stream.hls {
                guard !result.playback.protected && !stream.protected else {
                    throw AppError("该 HLS 流带有额外内容保护，当前播放器无法安全处理")
                }
                item = AVPlayerItem(url: url)
                if !target.isCrossSeason {
                    prefetchLoaders.removeValue(forKey: target.index)?.invalidate()
                    prefetchedAssets.removeValue(forKey: target.index)?.cancelLoading()
                    prefetchedStreamURLs[target.index] = nil
                }
            } else {
                var key: [UInt8]?
                if result.playback.protected || stream.protected {
                    guard let contentKey = result.contentKey else {
                        if let keyError = result.contentKeyError { throw keyError }
                        throw AppError("预热集缺少内容密钥")
                    }
                    key = try decodeHexKey(contentKey.key)
                }
                var sources = [url]
                if let backup = URL(string: stream.backupUrl),
                   (backup.scheme == "https" || backup.scheme == "http"),
                   backup != url {
                    sources.append(backup)
                }
                candidateStreamKey = canonicalMediaStreamKey(stream.url)
                if !target.isCrossSeason,
                   let cachedLoader = prefetchLoaders.removeValue(forKey: target.index),
                   prefetchedStreamURLs[target.index] == candidateStreamKey {
                    loader = cachedLoader
                    candidateWasExistingPrefetch = true
                    asset = prefetchedAssets.removeValue(forKey: target.index)
                } else {
                    if !target.isCrossSeason {
                        prefetchLoaders.removeValue(forKey: target.index)?.invalidate()
                        prefetchedAssets.removeValue(forKey: target.index)?.cancelLoading()
                    }
                    loader = StreamLoader(sources: sources, key: key)
                }
                if !target.isCrossSeason { prefetchedStreamURLs[target.index] = nil }
                guard let loader else { throw AppError("无法创建下一集媒体加载器") }
                candidateLoader = loader
                asset = asset ?? loader.makeAsset()
                candidateAsset = asset
                item = AVPlayerItem(asset: asset!)
            }

            guard generation == expectedGeneration,
                  transitionPrepareGeneration == prepareGeneration,
                  (self.currentEpisode?.id ?? "") == currentEpisodeID else {
                restoreOrDiscardCandidateResources()
                return
            }

            var demuxer: MP4SampleTableDemuxer?
            var effectiveMode = requestedMode
            if !stream.hls, let loader, labConfig.enginePolicy == .automatic {
                do {
                    demuxer = try await MP4SampleTableDemuxer.open(
                        source: MP4ByteSourceWindowCache(source: loader)
                    )
                } catch {
                    onDiagnostic?("下集 MP4 样本表预开失败，交接时按常规初始化：\(error.localizedDescription)")
                }
            }

            guard generation == expectedGeneration,
                  transitionPrepareGeneration == prepareGeneration,
                  (self.currentEpisode?.id ?? "") == currentEpisodeID else {
                restoreOrDiscardCandidateResources()
                return
            }

            let pipActive = isCustomSampleBufferPiPActive || isCustomSampleBufferPiPStarting || isAVPlayerPiPActive
            let standbyPlan = StandbyTransitionPolicy.plan(
                prerenderFirstFrame: labConfig.relayPrerenderFirstFrame,
                isBackgrounded: sceneIsBackgrounded,
                isPiPActive: pipActive
            )
            let canStandby = requestedMode == .dualRelay &&
                demuxer != nil &&
                !stream.hls &&
                currentStreamIsHLS == false &&
                customMP4Engine != nil &&
                labConfig.enginePolicy == .automatic &&
                !sceneIsBackgrounded &&
                !pipActive
            if canStandby, let demuxer {
                let standby = try CustomMP4Engine(
                    demuxer: demuxer,
                    audioPitchAlgorithm: audioPitchExperimentMode.customEngineAlgorithm
                )
                try standby.start(rate: speed, initiallyPaused: !standbyPlan.playWhenReady)
                candidateStandby = standby
            } else {
                effectiveMode = .queue
                if requestedMode == .dualRelay {
                    onDiagnostic?("双核条件不满足（HLS/AVPlayer/PiP/后台或样本表未就绪），本集降级为方案 A")
                }
            }

            guard generation == expectedGeneration,
                  transitionPrepareGeneration == prepareGeneration,
                  (self.currentEpisode?.id ?? "") == currentEpisodeID else {
                if let candidateStandby {
                    candidateStandby.onFailure = nil
                    await candidateStandby.stopAndWait()
                }
                restoreOrDiscardCandidateResources()
                return
            }

            let prepared = PreparedEpisodeTransition(
                sourceGeneration: expectedGeneration,
                sourceEpisodeID: currentEpisodeID,
                sourceSeriesID: currentSeries.id,
                targetSeries: target.series,
                targetEpisodes: target.episodes,
                targetAlbum: target.album,
                targetIndex: target.index,
                episode: episode,
                result: result,
                stream: stream,
                loader: loader,
                asset: asset,
                avPlayerItem: item,
                demuxer: demuxer,
                mode: effectiveMode,
                isCrossSeason: target.isCrossSeason
            )
            prepared.standbyCustomEngine = candidateStandby
            preparedTransition = prepared
            if effectiveMode == .dualRelay,
               standbyPlan.attachStandbyLayer,
               standbyPlan.prerenderFirstFrame,
               !sceneIsBackgrounded,
               !isCustomSampleBufferPiPActive,
               !isCustomSampleBufferPiPStarting,
               !isAVPlayerPiPActive,
               let standby = candidateStandby {
                standbySampleBufferDisplayLayer = standby.videoDisplayLayer
            } else {
                standbySampleBufferDisplayLayer = nil
            }
            if let standby = candidateStandby {
                standby.onFailure = { [weak self, weak standby] error in
                    Task { @MainActor [weak self, weak standby] in
                        guard let self, let standby,
                              let prepared = self.preparedTransition,
                              prepared.standbyCustomEngine === standby else { return }
                        self.transitionRelayDisabledForEpisodeID = prepared.sourceEpisodeID
                        self.onDiagnostic?("双核副核预热失败，已降级方案 A：\(error.localizedDescription)")
                        self.clearTransitionState(
                            status: "副核预热失败，已降级方案 A",
                            preserveLoaderToPrefetch: true
                        )
                        self.transitionRetryAfterUptime = ProcessInfo.processInfo.systemUptime + 2.0
                        self.startTransitionWatcher()
                    }
                }
            }
            candidateLoader = nil
            candidateAsset = nil
            candidateStandby = nil
            transitionStatus = effectiveMode == .dualRelay
                ? "双核副核待命：第 \(episode.number) 集"
                : (demuxer == nil
                    ? "方案 A 资源已预排：第 \(episode.number) 集"
                    : "方案 A 样本表已就绪：第 \(episode.number) 集")
            onDiagnostic?("切集资源准备完成：模式=\(effectiveMode.title)，目标=\(target.series.title) 第\(episode.number)集，预开样本表=\(demuxer != nil)")
        } catch {
            if let standby = candidateStandby {
                standby.onFailure = nil
                await standby.stopAndWait()
            }
            restoreOrDiscardCandidateResources()
            guard generation == expectedGeneration,
                  transitionPrepareGeneration == prepareGeneration else { return }
            transitionRetryAfterUptime = ProcessInfo.processInfo.systemUptime + 1.5
            transitionStatus = "下集准备失败，稍后重试；届时回退常规切集"
            onDiagnostic?("切集预热失败，保留常规切集路径：\(error.localizedDescription)")
        }
    }
}
