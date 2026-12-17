import CoreMedia
import Foundation

/// Errors are deliberately back-pressure oriented: a full reorder queue must
/// stop accepting decoded output rather than silently discard a frame.
public enum PlaybackSchedulingError: Error, Equatable, LocalizedError {
    case invalidTimestamp
    case capacityExceeded(limit: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidTimestamp:
            return "A decoded video frame has an invalid presentation timestamp."
        case let .capacityExceeded(limit):
            return "Decoded-frame presentation queue capacity exceeded (limit=\(limit)); decoded output could not be queued."
        }
    }
}

/// Identity for one uninterrupted playback timeline. Media positions from
/// different episodes or engine instances must never be used in one rate delta.
public struct PlaybackRateSampleIdentity: Equatable {
    public let sessionID: Int
    public let episodeID: String
    public let engineID: String

    public init(sessionID: Int, episodeID: String, engineID: String) {
        self.sessionID = sessionID
        self.episodeID = episodeID
        self.engineID = engineID
    }
}

public enum PlaybackRateSampleResult: Equatable {
    case firstSample
    case invalidSample
    case measured(wallDelta: Double, mediaDelta: Double, rate: Double)
    case timelineReset(wallDelta: Double, mediaDelta: Double)
}

/// Stateful rate sampler that discards its baseline whenever timeline identity
/// changes, and treats a backward media-time jump as a timeline reset.
public struct PlaybackRateSampler {
    private var identity: PlaybackRateSampleIdentity?
    private var previousWallTime: TimeInterval?
    private var previousMediaTime: Double?

    public init() {}

    public mutating func reset() {
        identity = nil
        previousWallTime = nil
        previousMediaTime = nil
    }

    public mutating func sample(
        identity newIdentity: PlaybackRateSampleIdentity,
        wallTime: TimeInterval,
        mediaTime: Double
    ) -> PlaybackRateSampleResult {
        guard wallTime.isFinite, mediaTime.isFinite else {
            return .invalidSample
        }

        guard identity == newIdentity,
              let previousWallTime,
              let previousMediaTime else {
            identity = newIdentity
            self.previousWallTime = wallTime
            self.previousMediaTime = mediaTime
            return .firstSample
        }

        guard wallTime > previousWallTime else {
            self.previousWallTime = wallTime
            self.previousMediaTime = mediaTime
            return .firstSample
        }

        let wallDelta = wallTime - previousWallTime
        let mediaDelta = mediaTime - previousMediaTime
        self.previousWallTime = wallTime
        self.previousMediaTime = mediaTime

        if mediaDelta < -0.25 {
            return .timelineReset(wallDelta: wallDelta, mediaDelta: mediaDelta)
        }
        return .measured(wallDelta: wallDelta, mediaDelta: mediaDelta, rate: mediaDelta / wallDelta)
    }
}

/// A bounded, stable presentation-time reorder queue.
///
/// VideoToolbox input must remain in decode/DTS order. Its asynchronous output
/// is inserted here by PTS; callers release frames only after advancing a
/// codec-informed safe watermark. This type never drops entries on overflow.
public struct PlaybackPTSReorderBuffer<Payload> {
    public struct Entry {
        public let presentationTime: CMTime
        public let sequence: UInt64
        public let payload: Payload

        fileprivate init(presentationTime: CMTime, sequence: UInt64, payload: Payload) {
            self.presentationTime = presentationTime
            self.sequence = sequence
            self.payload = payload
        }
    }

    public let capacity: Int
    private var entries: [Entry] = []
    private var nextSequence: UInt64 = 0

    public init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }
    public var isAtCapacity: Bool { entries.count >= capacity }

    /// Inserts one decoded frame in ascending PTS order. Equal PTS values keep
    /// their callback arrival order for deterministic behavior.
    @discardableResult
    public mutating func insert(_ payload: Payload, presentationTime: CMTime) throws -> Entry {
        guard presentationTime.isNumeric else {
            throw PlaybackSchedulingError.invalidTimestamp
        }
        guard entries.count < capacity else {
            throw PlaybackSchedulingError.capacityExceeded(limit: capacity)
        }

        let entry = Entry(
            presentationTime: presentationTime,
            sequence: nextSequence,
            payload: payload
        )
        nextSequence &+= 1

        let index = entries.firstIndex { existing in
            let comparison = CMTimeCompare(existing.presentationTime, presentationTime)
            return comparison > 0 || (comparison == 0 && existing.sequence > entry.sequence)
        } ?? entries.endIndex
        entries.insert(entry, at: index)
        return entry
    }

    /// Releases only frames at or below the caller-provided safe watermark.
    /// The watermark must account for the codec's actual reorder depth and
    /// in-flight decode state; the initial queue capacity is not that watermark.
    public mutating func removeReady(through safeWatermark: CMTime) -> [Entry] {
        guard safeWatermark.isNumeric else { return [] }
        let readyCount = entries.prefix {
            CMTimeCompare($0.presentationTime, safeWatermark) <= 0
        }.count
        guard readyCount > 0 else { return [] }

        let ready = Array(entries.prefix(readyCount))
        entries.removeFirst(readyCount)
        return ready
    }

    /// Releases entries strictly earlier than the earliest PTS which may still
    /// be produced by an in-flight or not-yet-submitted compressed sample.
    /// Positive infinity is accepted to drain the queue after decoder EOF.
    public mutating func removeReady(before exclusiveBoundary: CMTime) -> [Entry] {
        guard exclusiveBoundary.isValid, !exclusiveBoundary.isIndefinite else { return [] }
        let readyCount = entries.prefix {
            CMTimeCompare($0.presentationTime, exclusiveBoundary) < 0
        }.count
        guard readyCount > 0 else { return [] }

        let ready = Array(entries.prefix(readyCount))
        entries.removeFirst(readyCount)
        return ready
    }

    public mutating func removeAll(keepingCapacity: Bool = true) {
        entries.removeAll(keepingCapacity: keepingCapacity)
    }
}

/// Precomputed decode-order lookahead for a progressive MP4 track.
///
/// For each next decode-order sample, this stores the minimum PTS among that
/// sample and every later compressed sample. The minimum (not the current
/// sample's PTS) is the correct pacing key when B-frames follow a high-PTS
/// reference sample. The maximum decode-order distance to that suffix minimum
/// bounds how many decoded frames may need to wait behind a lower-PTS sample.
public struct PlaybackDecodeOrderWindowPlan {
    public let maximumRequiredReorderFrames: Int
    public let sampleCount: Int

    private let suffixMinimumPresentationTimes: [CMTime]

    public init(presentationTimes: [CMTime]) throws {
        guard presentationTimes.allSatisfy({ $0.isNumeric }) else {
            throw PlaybackSchedulingError.invalidTimestamp
        }
        sampleCount = presentationTimes.count

        var minimumTimes = Array(
            repeating: CMTime.positiveInfinity,
            count: presentationTimes.count + 1
        )
        var minimumIndices = Array(
            repeating: presentationTimes.count,
            count: presentationTimes.count + 1
        )
        var maximumRequired = 0

        if !presentationTimes.isEmpty {
            for index in stride(from: presentationTimes.count - 1, through: 0, by: -1) {
                let nextMinimum = minimumTimes[index + 1]
                if CMTimeCompare(presentationTimes[index], nextMinimum) <= 0 {
                    minimumTimes[index] = presentationTimes[index]
                    minimumIndices[index] = index
                } else {
                    minimumTimes[index] = nextMinimum
                    minimumIndices[index] = minimumIndices[index + 1]
                }
                let required = minimumIndices[index] - index + 1
                maximumRequired = max(maximumRequired, required)
            }
        }

        suffixMinimumPresentationTimes = minimumTimes
        maximumRequiredReorderFrames = maximumRequired
    }

    /// Earliest presentation timestamp at or after this decode-order index.
    /// The sampleCount index returns positive infinity (end of stream).
    public func minimumRemainingPresentationTime(fromDecodeOrderIndex index: Int) -> CMTime {
        guard (0...sampleCount).contains(index) else { return .invalid }
        return suffixMinimumPresentationTimes[index]
    }

    /// Whether another compressed sample can be submitted without allowing
    /// the decode task to get more than maximumAhead ahead of the shared clock.
    /// Pacing uses the suffix minimum so it can submit a P-frame needed to
    /// reach a future lower-PTS B-frame.
    public func canSubmit(
        nextDecodeOrderIndex index: Int,
        mediaTime: CMTime,
        maximumAhead: CMTime
    ) -> Bool {
        guard index >= 0, index < sampleCount,
              mediaTime.isNumeric, maximumAhead.isNumeric,
              CMTimeCompare(maximumAhead, .zero) >= 0 else {
            return false
        }
        let earliestRemaining = suffixMinimumPresentationTimes[index]
        return CMTimeCompare(earliestRemaining, CMTimeAdd(mediaTime, maximumAhead)) <= 0
    }
}

/// Result of choosing at most one already-decoded frame for the next display
/// opportunity. Dropped entries are presentation frames only; this scheduler
/// must never be used to discard compressed reference samples before decode.
public struct PlaybackDisplaySelection<Payload> {
    public let selected: PlaybackPTSReorderBuffer<Payload>.Entry?
    public let skippedDecodedFrameCount: Int
    public let deferredFrames: [PlaybackPTSReorderBuffer<Payload>.Entry]
}

/// Selects the latest frame due for the current display opportunity.
///
/// At 60 Hz, the horizon is one 1/60-second display interval after the shared
/// media clock. Older due frames are skipped before enqueueing to the display
/// layer; later frames remain queued. The scheduler does not claim that an
/// enqueue is a physically presented frame.
public struct PlaybackDisplayScheduler {
    public let refreshRate: Int32

    public init(refreshRate: Int32 = 60) {
        self.refreshRate = min(240, max(1, refreshRate))
    }

    public func select<Payload>(
        from presentationOrderedFrames: [PlaybackPTSReorderBuffer<Payload>.Entry],
        mediaClock: CMTime,
        playbackRate: Double = 1.0,
        refreshRate: Int32? = nil
    ) -> PlaybackDisplaySelection<Payload> {
        guard mediaClock.isNumeric, !presentationOrderedFrames.isEmpty else {
            return PlaybackDisplaySelection(
                selected: nil,
                skippedDecodedFrameCount: 0,
                deferredFrames: presentationOrderedFrames
            )
        }

        let validRate = playbackRate.isFinite ? min(5.0, max(0.5, playbackRate)) : 1.0
        let effectiveRefreshRate = min(240, max(1, refreshRate ?? self.refreshRate))
        let interval = CMTime(
            seconds: validRate / Double(effectiveRefreshRate),
            preferredTimescale: 60_000
        )
        let horizon = CMTimeAdd(mediaClock, interval)
        guard let selectedIndex = presentationOrderedFrames.lastIndex(where: {
            CMTimeCompare($0.presentationTime, horizon) <= 0
        }) else {
            return PlaybackDisplaySelection(
                selected: nil,
                skippedDecodedFrameCount: 0,
                deferredFrames: presentationOrderedFrames
            )
        }

        return PlaybackDisplaySelection(
            selected: presentationOrderedFrames[selectedIndex],
            skippedDecodedFrameCount: selectedIndex,
            deferredFrames: Array(presentationOrderedFrames.dropFirst(selectedIndex + 1))
        )
    }
}

public enum PlaybackClockStartAction: Equatable {
    case none
    case start
    case resume
}


/// Independent conditions required before a custom MP4 timeline may emit EOS.
/// Submission and decoder drain are deliberately separate facts.
public struct PlaybackEndOfStreamReadiness: Equatable {
    public let videoSamplesSubmitted: Bool
    public let videoDecoderDrained: Bool
    public let decodedVideoQueueDrained: Bool
    public let finalVideoFrameEnqueued: Bool
    public let audioSamplesSubmitted: Bool
    public let mediaClockReachedEnd: Bool
    public let playbackClockAdvancing: Bool

    public init(
        videoSamplesSubmitted: Bool,
        videoDecoderDrained: Bool,
        decodedVideoQueueDrained: Bool,
        finalVideoFrameEnqueued: Bool,
        audioSamplesSubmitted: Bool,
        mediaClockReachedEnd: Bool,
        playbackClockAdvancing: Bool
    ) {
        self.videoSamplesSubmitted = videoSamplesSubmitted
        self.videoDecoderDrained = videoDecoderDrained
        self.decodedVideoQueueDrained = decodedVideoQueueDrained
        self.finalVideoFrameEnqueued = finalVideoFrameEnqueued
        self.audioSamplesSubmitted = audioSamplesSubmitted
        self.mediaClockReachedEnd = mediaClockReachedEnd
        self.playbackClockAdvancing = playbackClockAdvancing
    }

    public var isReady: Bool {
        videoSamplesSubmitted && videoDecoderDrained &&
        decodedVideoQueueDrained && finalVideoFrameEnqueued &&
        audioSamplesSubmitted && mediaClockReachedEnd && playbackClockAdvancing
    }
}

/// Latches EOS once per engine timeline. A successful seek/rebuild resets it.
public struct PlaybackEndOfStreamGate {
    public private(set) var didEmit = false
    public init() {}

    @discardableResult
    public mutating func shouldEmit(for readiness: PlaybackEndOfStreamReadiness) -> Bool {
        guard !didEmit, readiness.isReady else { return false }
        didEmit = true
        return true
    }

    public mutating func reset() { didEmit = false }
}

/// Separates first-frame availability from whether the shared clock has started.
public struct PlaybackClockStartState: Equatable {
    public private(set) var hasEnqueuedFirstFrame = false
    public private(set) var isClockStarted = false
    public private(set) var isUserPaused: Bool

    public init(initiallyPaused: Bool = false) {
        isUserPaused = initiallyPaused
    }

    public mutating func firstFrameEnqueued() -> PlaybackClockStartAction {
        hasEnqueuedFirstFrame = true
        guard !isUserPaused, !isClockStarted else { return .none }
        return .start
    }

    public mutating func pause() { isUserPaused = true }

    public mutating func resume() -> PlaybackClockStartAction {
        isUserPaused = false
        guard hasEnqueuedFirstFrame else { return .none }
        return isClockStarted ? .resume : .start
    }

    public mutating func markClockStarted() { isClockStarted = true }
}


/// Video decode-ahead policy uses robust track timing and an explicit memory
/// budget. Its target is a wall-clock lead converted to media time at the
/// requested playback rate.
public enum PlaybackDecodeAheadPolicy {
    public static func medianPositiveFrameInterval(_ durations: [CMTime]) -> CMTime? {
        let valid = durations.filter {
            $0.isNumeric && CMTimeCompare($0, .zero) > 0
        }.sorted { CMTimeCompare($0, $1) < 0 }
        guard !valid.isEmpty else { return nil }
        let middle = valid.count / 2
        if valid.count.isMultiple(of: 2) {
            return CMTimeMultiplyByRatio(
                CMTimeAdd(valid[middle - 1], valid[middle]),
                multiplier: 1,
                divisor: 2
            )
        }
        return valid[middle]
    }

    public static func mediaLead(wallClockSeconds: Double, playbackRate: Float) -> CMTime? {
        guard wallClockSeconds.isFinite, wallClockSeconds > 0,
              playbackRate.isFinite, (0.5...5.0).contains(playbackRate) else { return nil }
        return CMTime(
            seconds: wallClockSeconds * Double(playbackRate),
            preferredTimescale: 60_000
        )
    }

    /// Caps requested decode-ahead to the frame slots remaining after reserving
    /// reorder depth, decoder-in-flight slots, and a small safety margin.
    public static func boundedMediaLead(
        wallClockSeconds: Double,
        playbackRate: Float,
        nominalFrameInterval: CMTime,
        effectiveQueueCapacity: Int,
        reorderDepth: Int,
        decoderInFlightLimit: Int,
        safetyMargin: Int = 2
    ) -> CMTime? {
        guard let requestedLead = mediaLead(
            wallClockSeconds: wallClockSeconds,
            playbackRate: playbackRate
        ),
        nominalFrameInterval.isNumeric,
        CMTimeCompare(nominalFrameInterval, .zero) > 0,
        effectiveQueueCapacity >= 1,
        reorderDepth >= 0,
        decoderInFlightLimit >= 1,
        safetyMargin >= 0 else { return nil }

        let availableFrameSlots = max(
            2,
            effectiveQueueCapacity - reorderDepth - decoderInFlightLimit - safetyMargin
        )
        guard availableFrameSlots <= Int(Int32.max) else { return nil }
        let queueBound = CMTimeMultiply(
            nominalFrameInterval,
            multiplier: Int32(availableFrameSlots)
        )
        guard queueBound.isNumeric, CMTimeCompare(queueBound, .zero) > 0 else { return nil }
        return CMTimeCompare(requestedLead, queueBound) <= 0 ? requestedLead : queueBound
    }

    /// Returns nil instead of silently under-buffering when the target exceeds
    /// the hard queue bound or the available decoded-frame memory budget.
    public static func recommendedQueueCapacity(
        requestedMinimum: Int,
        reorderDepth: Int,
        decoderInFlightLimit: Int,
        safetyMargin: Int,
        nominalFrameInterval: CMTime,
        targetWallClockSeconds: Double,
        maximumPlaybackRate: Float,
        bytesPerFrame: Int64,
        memoryBudgetBytes: Int64,
        hardLimit: Int = 64
    ) -> Int? {
        guard requestedMinimum >= 2, reorderDepth >= 0,
              decoderInFlightLimit > 0, safetyMargin >= 1,
              nominalFrameInterval.isNumeric,
              CMTimeCompare(nominalFrameInterval, .zero) > 0,
              targetWallClockSeconds.isFinite, targetWallClockSeconds > 0,
              maximumPlaybackRate.isFinite, (0.5...5.0).contains(maximumPlaybackRate),
              bytesPerFrame > 0, memoryBudgetBytes > 0, hardLimit >= 2 else { return nil }

        let frameInterval = CMTimeGetSeconds(nominalFrameInterval)
        guard frameInterval.isFinite, frameInterval > 0 else { return nil }
        let rawLeadFrames = targetWallClockSeconds * Double(maximumPlaybackRate) / frameInterval
        guard rawLeadFrames.isFinite, rawLeadFrames <= Double(Int.max / 2) else { return nil }
        let nearestFrameCount = rawLeadFrames.rounded()
        let requiredLeadFrames = abs(rawLeadFrames - nearestFrameCount) < 0.000_001
            ? Int(nearestFrameCount)
            : Int(ceil(rawLeadFrames))

        let structuralMinimum = reorderDepth + decoderInFlightLimit + safetyMargin
        let desired = max(
            requestedMinimum,
            structuralMinimum,
            requiredLeadFrames + structuralMinimum
        )
        guard desired <= hardLimit else { return nil }

        let totalFrameBudget = memoryBudgetBytes / bytesPerFrame
        let queueFrameBudget = totalFrameBudget - Int64(decoderInFlightLimit)
        guard queueFrameBudget >= Int64(desired) else { return nil }
        return desired
    }
}

/// Watchdog phases are explicit so user intent, startup, buffering, EOF and a
/// genuine run-time clock stall cannot be collapsed into one generic failure.
public enum PlaybackWatchdogPhase: String, Equatable {
    case startup
    case playback
    case suspendedUserPause
    case suspendedSeek
    case suspendedBuffering
    case endOfFile
    case stopped
}

public enum PlaybackStartupWatchdogPolicy {
    public static func shouldFailStartup(
        elapsed: TimeInterval,
        timeout: TimeInterval = 15,
        userPaused: Bool,
        seeking: Bool,
        requestedRate: Float,
        playbackExpected: Bool,
        firstFrameCommitted: Bool,
        audioPrimed: Bool
    ) -> Bool {
        guard elapsed.isFinite, timeout.isFinite, timeout > 0, elapsed >= timeout,
              !userPaused, !seeking, requestedRate.isFinite, requestedRate > 0,
              playbackExpected else { return false }
        return !(firstFrameCommitted && audioPrimed)
    }

    /// Backwards-compatible helper retained for existing tests and call sites.
    /// New runtime monitoring must use PlaybackStallWatchdogPolicy.
    public static func shouldFailStalledPlayback(
        elapsed: TimeInterval,
        timeout: TimeInterval = 3.0,
        userPaused: Bool,
        seeking: Bool,
        mediaProgressed: Bool
    ) -> Bool {
        PlaybackStallWatchdogPolicy.shouldFailStalledPlayback(
            elapsed: elapsed, timeout: timeout, userPaused: userPaused,
            seeking: seeking, requestedRate: 1, playbackExpected: true,
            buffering: false, endOfFile: false, mediaProgressed: mediaProgressed
        )
    }
}

public enum PlaybackStallWatchdogPolicy {
    public static func shouldFailStalledPlayback(
        elapsed: TimeInterval,
        timeout: TimeInterval = 3.0,
        userPaused: Bool,
        seeking: Bool,
        requestedRate: Float,
        playbackExpected: Bool,
        buffering: Bool,
        endOfFile: Bool,
        mediaProgressed: Bool
    ) -> Bool {
        guard elapsed.isFinite, timeout.isFinite, timeout > 0, elapsed >= timeout,
              !userPaused, !seeking, !buffering, !endOfFile,
              requestedRate.isFinite, requestedRate > 0, playbackExpected else { return false }
        return !mediaProgressed
    }
}

/// Separate watchdog for a network/range wait that never resolves. This is
/// intentionally independent from the 3-second post-buffer playback-stall rule.
public enum PlaybackBufferingWatchdogPolicy {
    public static func shouldFailBuffering(
        elapsed: TimeInterval,
        timeout: TimeInterval = 18,
        userPaused: Bool,
        seeking: Bool,
        requestedRate: Float,
        playbackExpected: Bool,
        endOfFile: Bool
    ) -> Bool {
        guard elapsed.isFinite, timeout.isFinite, timeout > 0, elapsed >= timeout,
              !userPaused, !seeking, !endOfFile,
              requestedRate.isFinite, requestedRate > 0, playbackExpected else { return false }
        return true
    }
}

/// A previously-started clock at rate zero must resume after explicit play intent.
public enum PlaybackClockResumePolicy {
    public static func shouldResume(
        hasEnqueuedFirstFrame: Bool,
        audioPrimed: Bool,
        requestedRate: Float,
        clockStarted: Bool,
        synchronizerRate: Float,
        userPaused: Bool,
        seeking: Bool,
        endOfFile: Bool
    ) -> Bool {
        guard hasEnqueuedFirstFrame, audioPrimed,
              requestedRate.isFinite, requestedRate > 0, !userPaused, !seeking, !endOfFile else {
            return false
        }
        return !clockStarted || !synchronizerRate.isFinite || synchronizerRate <= 0
    }
}

public struct PlaybackFirstFrameCommitReadiness: Equatable {
    public let sampleEnqueued: Bool
    public let displayLayerRendering: Bool
    public let displayLayerHasError: Bool
    public let viewAttached: Bool
    public let boundsValid: Bool
    public let layoutTransactionCommitted: Bool

    public init(
        sampleEnqueued: Bool,
        displayLayerRendering: Bool,
        displayLayerHasError: Bool,
        viewAttached: Bool,
        boundsValid: Bool,
        layoutTransactionCommitted: Bool
    ) {
        self.sampleEnqueued = sampleEnqueued
        self.displayLayerRendering = displayLayerRendering
        self.displayLayerHasError = displayLayerHasError
        self.viewAttached = viewAttached
        self.boundsValid = boundsValid
        self.layoutTransactionCommitted = layoutTransactionCommitted
    }

    public var isCommitted: Bool {
        sampleEnqueued && displayLayerRendering && !displayLayerHasError &&
        viewAttached && boundsValid && layoutTransactionCommitted
    }
}

public struct DanmakuOverlayGateConditions: Equatable {
    public let enabled: Bool
    public let firstFrameCommitted: Bool
    public let viewAttached: Bool
    public let boundsValid: Bool
    public let layoutCommitted: Bool
    public let loading: Bool
    public let episodeTransitioning: Bool
    public let sessionMatches: Bool
    public let episodeMatches: Bool
    public let generationMatches: Bool

    public init(
        enabled: Bool,
        firstFrameCommitted: Bool,
        viewAttached: Bool,
        boundsValid: Bool,
        layoutCommitted: Bool,
        loading: Bool,
        episodeTransitioning: Bool,
        sessionMatches: Bool,
        episodeMatches: Bool,
        generationMatches: Bool
    ) {
        self.enabled = enabled
        self.firstFrameCommitted = firstFrameCommitted
        self.viewAttached = viewAttached
        self.boundsValid = boundsValid
        self.layoutCommitted = layoutCommitted
        self.loading = loading
        self.episodeTransitioning = episodeTransitioning
        self.sessionMatches = sessionMatches
        self.episodeMatches = episodeMatches
        self.generationMatches = generationMatches
    }
}

public enum DanmakuOverlayGateDecision: Equatable {
    case open
    case closed(String)
}

public enum DanmakuOverlayGatePolicy {
    public static func evaluate(_ conditions: DanmakuOverlayGateConditions) -> DanmakuOverlayGateDecision {
        guard conditions.enabled else { return .closed("disabled") }
        guard conditions.sessionMatches else { return .closed("session-mismatch") }
        guard conditions.episodeMatches else { return .closed("episode-mismatch") }
        guard conditions.generationMatches else { return .closed("generation-mismatch") }
        guard !conditions.episodeTransitioning else { return .closed("episode-transition") }
        guard !conditions.loading else { return .closed("loading") }
        guard conditions.firstFrameCommitted else { return .closed("waiting-for-committed-frame") }
        guard conditions.viewAttached else { return .closed("view-detached") }
        guard conditions.boundsValid else { return .closed("video-bounds-invalid") }
        guard conditions.layoutCommitted else { return .closed("layout-transaction-pending") }
        return .open
    }
}

/// The automatic strategy is intentionally limited to progressive MP4.
/// HLS, AirPlay video routing, unsupported containers and any custom-engine
/// initialization failure remain on AVPlayer.
public enum PlaybackEnginePolicy: String, Codable, CaseIterable, Hashable {
    case automatic
    case avPlayerOnly
}

public enum PlaybackContentType: String, Codable {
    case progressiveMP4
    case hls
    case airPlayVideo
    case unsupported
}

public enum PlaybackEngineKind: String, Codable {
    case beixiaoguoPlaybackCore
    case avPlayer
}

public enum PlaybackFallbackReason: String, Codable {
    case userSelectedAVPlayer
    case hlsRequiresAVPlayer
    case airPlayVideoRequiresAVPlayer
    case pictureInPictureRequiresAVPlayer
    case unsupportedContainer
    case customEngineUnavailable
    case customEngineInitializationFailed
    case customEngineStartupFailed
    case customEnginePlaybackStalled
    case unsupportedCodec
    case unsupportedEncryption
}

public struct PlaybackEngineRouteDecision: Equatable {
    public let engine: PlaybackEngineKind
    public let fallbackReason: PlaybackFallbackReason?

    public init(engine: PlaybackEngineKind, fallbackReason: PlaybackFallbackReason? = nil) {
        self.engine = engine
        self.fallbackReason = fallbackReason
    }
}

public enum PlaybackEngineRouter {
    public static func route(
        contentType: PlaybackContentType,
        policy: PlaybackEnginePolicy = .automatic,
        customEngineEligible: Bool = false,
        failureReason: PlaybackFallbackReason? = nil
    ) -> PlaybackEngineRouteDecision {
        guard policy == .automatic else {
            return PlaybackEngineRouteDecision(
                engine: .avPlayer,
                fallbackReason: .userSelectedAVPlayer
            )
        }

        switch contentType {
        case .hls:
            return PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .hlsRequiresAVPlayer)
        case .airPlayVideo:
            return PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .airPlayVideoRequiresAVPlayer)
        case .unsupported:
            return PlaybackEngineRouteDecision(engine: .avPlayer, fallbackReason: .unsupportedContainer)
        case .progressiveMP4:
            guard failureReason == nil, customEngineEligible else {
                return PlaybackEngineRouteDecision(
                    engine: .avPlayer,
                    fallbackReason: failureReason ?? .customEngineUnavailable
                )
            }
            return PlaybackEngineRouteDecision(engine: .beixiaoguoPlaybackCore)
        }
    }
}


/// Episode transition behavior. Older saved Playback Lab settings default to .classic.
public enum EpisodeTransitionMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case classic
    case queue
    case dualRelay = "dual_relay"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classic: return "经典切集（默认）"
        case .queue: return "队列预排（方案 A）"
        case .dualRelay: return "双核接力（方案 B）"
        }
    }

    public var summary: String {
        switch self {
        case .classic: return "播完当前集再准备下一集，兼容性最好，资源占用最低。"
        case .queue: return "提前解析下集并预开 MP4 样本表；交接时仍只使用一套活动解码器。"
        case .dualRelay: return "前台自研 MP4 核提前预热首帧；PiP、后台、非自研核或内存警告时自动降级。"
        }
    }
}

/// Pure policy used to test the safety gates before a standby decoder can be warmed.
public struct StandbyTransitionPolicy: Equatable {
    public let playWhenReady: Bool
    public let attachStandbyLayer: Bool
    public let prerenderFirstFrame: Bool

    public static func plan(
        prerenderFirstFrame: Bool,
        isBackgrounded: Bool,
        isPiPActive: Bool,
        isMemoryWarning: Bool = false
    ) -> StandbyTransitionPolicy {
        let safeForStandby = !isBackgrounded && !isPiPActive && !isMemoryWarning
        let mayPrerender = prerenderFirstFrame && safeForStandby
        return StandbyTransitionPolicy(
            playWhenReady: false,
            attachStandbyLayer: mayPrerender,
            prerenderFirstFrame: mayPrerender
        )
    }
}


/// Prevents a paused timeline from consuming more decoded frames after its first
/// frame has been enqueued. A standby decoder is still allowed to enqueue frame one.
public enum PlaybackFrameAdvancePolicy {
    public static func shouldHoldAfterFirstFrame(
        hasEnqueuedFirstFrame: Bool,
        isUserPaused: Bool,
        rate: Double
    ) -> Bool {
        hasEnqueuedFirstFrame && (isUserPaused || !rate.isFinite || rate <= 0)
    }
}
