import Foundation
import Openhongguo

private let transientMediaQueryNames: Set<String> = [
    "token", "access_token", "refresh_token", "signature", "sign", "sig",
    "expires", "expire", "auth", "auth_key", "authorization", "credential",
    "security-token", "hdnea", "__gda__",
    "x-amz-signature", "x-amz-expires", "x-amz-credential", "x-amz-date", "x-amz-security-token",
    "x-oss-signature", "x-oss-expires", "x-oss-credential", "x-oss-date", "x-oss-security-token",
    "x-tos-signature", "x-tos-expires", "x-tos-credential", "x-tos-date", "x-tos-security-token",
    "x-goog-signature", "x-goog-expires", "x-goog-credential", "x-goog-date", "x-goog-security-token"
]

/// Stable identity for cache matching when a CDN rotates signed query parameters.
/// This value is never used to issue a media request; callers must keep the original URL.
public func canonicalMediaStreamKey(_ raw: String) -> String {
    guard var components = URLComponents(string: raw) else {
        return raw.components(separatedBy: "#").first ?? raw
    }
    components.fragment = nil
    if let items = components.queryItems {
        let kept = items
            .filter { !transientMediaQueryNames.contains($0.name.lowercased()) }
            .sorted { lhs, rhs in
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return (lhs.value ?? "") < (rhs.value ?? "")
            }
        components.queryItems = kept.isEmpty ? nil : kept
    }
    return components.string ?? (raw.components(separatedBy: "#").first ?? raw)
}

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
        let a = streamQualityScore(definition: $0.definition, width: $0.width, height: $0.height)
        let b = streamQualityScore(definition: $1.definition, width: $1.width, height: $1.height)
        return a == b ? $0.bitrate < $1.bitrate : a < b
    }
}

/// Returns a comparable pixel-area rank. Actual dimensions always take priority;
/// normalized labels are a fallback for SDK responses without dimensions.
public func streamQualityScore(definition: String, width: Int, height: Int) -> Int64 {
    if width > 0, height > 0 {
        let result = Int64(width).multipliedReportingOverflow(by: Int64(height))
        return result.overflow ? Int64.max : result.partialValue
    }

    let label = definition.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    let digits = label.prefix(while: { $0.isNumber })
    guard let number = Int(digits), number > 0 else { return 0 }
    let vertical: Int64
    if label.hasSuffix("K") {
        switch number {
        case 8: vertical = 4320
        case 6: vertical = 3240
        case 4: vertical = 2160
        case 2: vertical = 1440
        default: return 0
        }
    } else if label.hasSuffix("P") || number >= 240 {
        vertical = Int64(number)
    } else {
        return 0
    }
    let width16x9 = vertical.multipliedReportingOverflow(by: 16)
    guard !width16x9.overflow else { return Int64.max }
    let widthPixels = width16x9.partialValue / 9
    let area = vertical.multipliedReportingOverflow(by: widthPixels)
    return area.overflow ? Int64.max : area.partialValue
}
