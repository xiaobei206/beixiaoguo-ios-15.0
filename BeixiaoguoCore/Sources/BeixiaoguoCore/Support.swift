import Foundation
import Openhongguo


// Public SDK model surface for the UI layer. The app imports only
// BeixiaoguoCore; SDK details remain behind this adapter module.
public typealias SeriesSummary = Openhongguo.SeriesSummary
public typealias Series = Openhongguo.Series
public typealias Episode = Openhongguo.Episode
public typealias Album = Openhongguo.Album
public typealias NewRelease = Openhongguo.NewRelease
public typealias RankItem = Openhongguo.RankItem
public typealias RankContent = Openhongguo.RankContent
public typealias RankBoard = Openhongguo.RankBoard
public typealias Danmaku = Openhongguo.Danmaku
public typealias HotSearch = Openhongguo.HotSearch

/// Captures the playback identity owned by one asynchronous danmaku transition wait.
/// A delayed callback is valid only while every identity component still matches.
public struct DanmakuTransitionWaitIdentity: Equatable {
    public let token: UInt64
    public let sessionID: Int
    public let episodeID: String
    public let danmakuGeneration: Int

    public init(token: UInt64, sessionID: Int, episodeID: String, danmakuGeneration: Int) {
        self.token = token
        self.sessionID = sessionID
        self.episodeID = episodeID
        self.danmakuGeneration = danmakuGeneration
    }

    public func matches(
        currentToken: UInt64,
        currentSessionID: Int,
        currentEpisodeID: String?,
        currentDanmakuGeneration: Int
    ) -> Bool {
        token == currentToken &&
        sessionID == currentSessionID &&
        episodeID == currentEpisodeID &&
        danmakuGeneration == currentDanmakuGeneration
    }

    public func isPendingBeforeFirstFrame(
        currentToken: UInt64,
        currentSessionID: Int,
        currentEpisodeID: String?,
        currentDanmakuGeneration: Int,
        waitingForCommittedFrame: Bool,
        firstFrameCommitted: Bool
    ) -> Bool {
        matches(
            currentToken: currentToken,
            currentSessionID: currentSessionID,
            currentEpisodeID: currentEpisodeID,
            currentDanmakuGeneration: currentDanmakuGeneration
        ) && waitingForCommittedFrame && !firstFrameCommitted
    }
}

/// Timing policy shared by the danmaku scheduler and its regression tests.
public enum DanmakuSchedulePolicy {
    public static let crossingSeconds = 7.0
    public static let retainedCrossingMultiplier = 2.3

    public static func schedulingLead(forRate rate: Double) -> Double {
        let finiteRate = rate.isFinite ? max(0, rate) : 1.0
        return max(0.5, 0.4 * max(1.0, finiteRate))
    }

    public static func oldestRetainedEntry(mediaTime: Double) -> Double {
        let finiteTime = mediaTime.isFinite ? max(0, mediaTime) : 0
        return max(0, finiteTime - crossingSeconds * retainedCrossingMultiplier)
    }

    public static func shouldSchedule(enteredAt: Double, mediaTime: Double, rate: Double) -> Bool {
        enteredAt.isFinite && mediaTime.isFinite &&
            enteredAt <= mediaTime + schedulingLead(forRate: rate)
    }
}

struct AppError: Error, LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func debugLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    NSLog("[贝小果] %@", message())
    #endif
}

public func decodeHexKey(_ hex: String) throws -> [UInt8] {
    let value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    guard value.count > 0, value.count.isMultiple(of: 2) else {
        throw AppError("播放密钥格式无效")
    }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(value.count / 2)
    var index = value.startIndex
    while index < value.endIndex {
        let next = value.index(index, offsetBy: 2)
        guard let byte = UInt8(value[index..<next], radix: 16) else {
            throw AppError("播放密钥不是有效的十六进制")
        }
        bytes.append(byte)
        index = next
    }
    guard [16, 24, 32].contains(bytes.count) else {
        throw AppError("不支持的 AES 密钥长度：\(bytes.count) 字节")
    }
    return bytes
}

/// AVPlayer supports HLS and progressive MP4, not MPEG-DASH manifests.
/// Qualify the SDK type to avoid Foundation.NSStream name ambiguity.
public func selectPreferredStream(
    _ streams: [Openhongguo.Stream],
    preferredDefinition: String? = nil
) -> Openhongguo.Stream? {
    let candidates = streams.filter {
        !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.dash
    }
    if let preferredDefinition,
       let match = candidates.first(where: { $0.definition == preferredDefinition }) {
        return match
    }
    return candidates.max {
        let a = streamLines($0), b = streamLines($1)
        return a == b ? $0.bitrate < $1.bitrate : a < b
    }
}

private func streamLines(_ stream: Openhongguo.Stream) -> Int {
    let number = Int(stream.definition.prefix(while: { $0.isNumber })) ?? 0
    if number > 0 { return number }
    let shortSide = min(stream.width, stream.height)
    return shortSide > 0 ? shortSide : max(stream.width, stream.height)
}


/// Immutable identity tuple for one renderer event. Playback session, view presentation,
/// and danmaku data revisions are deliberately separate so a comment-page append cannot
/// make a current playback session look like a new presentation session.
public struct DanmakuRenderIdentity: Equatable {
    public let sessionID: Int
    public let episodeID: String
    public let engineID: String
    public let playbackGeneration: Int
    public let presentationGeneration: Int
    public let danmakuGeneration: Int
    public let danmakuRevision: Int

    public init(
        sessionID: Int,
        episodeID: String,
        engineID: String,
        playbackGeneration: Int,
        presentationGeneration: Int,
        danmakuGeneration: Int,
        danmakuRevision: Int
    ) {
        self.sessionID = sessionID
        self.episodeID = episodeID
        self.engineID = engineID
        self.playbackGeneration = playbackGeneration
        self.presentationGeneration = presentationGeneration
        self.danmakuGeneration = danmakuGeneration
        self.danmakuRevision = danmakuRevision
    }

    public func matches(
        sessionID: Int,
        episodeID: String?,
        engineID: String,
        playbackGeneration: Int,
        presentationGeneration: Int,
        danmakuGeneration: Int,
        danmakuRevision: Int
    ) -> Bool {
        self.sessionID == sessionID &&
        self.episodeID == episodeID &&
        self.engineID == engineID &&
        self.playbackGeneration == playbackGeneration &&
        self.presentationGeneration == presentationGeneration &&
        self.danmakuGeneration == danmakuGeneration &&
        self.danmakuRevision == danmakuRevision
    }
}

/// Pure lifecycle gate used immediately before renderer scheduling and output.
public enum DanmakuRendererLifecyclePolicy {
    public static func canRender(
        windowAttached: Bool,
        appActive: Bool,
        enabled: Bool,
        identityMatches: Bool
    ) -> Bool {
        windowAttached && appActive && enabled && identityMatches
    }
}

/// Stable key for the orchestration task. Engine fallback alone does not change this key,
/// so repeated scheduling requests reuse the in-flight task instead of cancelling RAM work.
public struct PlaybackPrewarmIdentity: Equatable {
    public let playbackGeneration: Int
    public let episodeID: String
    public let episodeIndex: Int
    public let resourcePrewarmEnabled: Bool
    public let bodyPrefetchEnabled: Bool
    public let delaySeconds: Int
    public let retainedPreviousDepth: Int
    public let resourceDepth: Int
    public let ramLimitMiB: Int
    public let prefetchLimitMiB: Int

    public init(
        playbackGeneration: Int,
        episodeID: String,
        episodeIndex: Int,
        resourcePrewarmEnabled: Bool,
        bodyPrefetchEnabled: Bool,
        delaySeconds: Int,
        retainedPreviousDepth: Int,
        resourceDepth: Int,
        ramLimitMiB: Int,
        prefetchLimitMiB: Int
    ) {
        self.playbackGeneration = playbackGeneration
        self.episodeID = episodeID
        self.episodeIndex = episodeIndex
        self.resourcePrewarmEnabled = resourcePrewarmEnabled
        self.bodyPrefetchEnabled = bodyPrefetchEnabled
        self.delaySeconds = delaySeconds
        self.retainedPreviousDepth = retainedPreviousDepth
        self.resourceDepth = resourceDepth
        self.ramLimitMiB = ramLimitMiB
        self.prefetchLimitMiB = prefetchLimitMiB
    }
}
