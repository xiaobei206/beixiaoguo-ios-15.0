import Foundation

/// A season remembered by the local follow-up tracker, including grey/unplayable seasons.
public struct FollowUpSeason: Codable, Hashable, Identifiable, Sendable {
    public var seriesID: String
    public var title: String
    public var number: Int
    public var episodeCount: Int
    public var id: String { seriesID }

    public init(seriesID: String, title: String, number: Int, episodeCount: Int) {
        self.seriesID = seriesID
        self.title = title
        self.number = max(1, number)
        self.episodeCount = max(0, episodeCount)
    }
}

/// A local follow-up request; it is independent of any official reservation feature.
public struct FollowUp: Codable, Hashable, Identifiable, Sendable {
    public var seriesID: String
    public var title: String
    public var coverURL: String
    public var seasons: [FollowUpSeason]
    /// The first successful scan only establishes a baseline and does not generate alerts.
    public var initialized: Bool
    public var addedAt: Date
    public var lastCheckedAt: Date
    public var lastDeepSearchAt: Date
    public var id: String { seriesID }

    public var maxSeasonNumber: Int {
        seasons.map(\.number).max() ?? followUpSeasonNumber(title) ?? 1
    }

    public init(
        seriesID: String,
        title: String,
        coverURL: String = "",
        seasons: [FollowUpSeason] = [],
        initialized: Bool = false,
        addedAt: Date = Date(),
        lastCheckedAt: Date = .distantPast,
        lastDeepSearchAt: Date = .distantPast
    ) {
        self.seriesID = seriesID
        self.title = title
        self.coverURL = coverURL
        self.seasons = seasons
        self.initialized = initialized
        self.addedAt = addedAt
        self.lastCheckedAt = lastCheckedAt
        self.lastDeepSearchAt = lastDeepSearchAt
    }
}

/// One actionable change discovered by a foreground scan. These are in-app alerts only.
public struct FollowUpNotice: Codable, Hashable, Identifiable, Sendable {
    public var key: String
    public var rootSeriesID: String
    public var targetSeriesID: String
    public var title: String
    public var message: String
    public var createdAt: Date
    public var id: String { key }

    public init(
        key: String,
        rootSeriesID: String,
        targetSeriesID: String,
        title: String,
        message: String,
        createdAt: Date = Date()
    ) {
        self.key = key
        self.rootSeriesID = rootSeriesID
        self.targetSeriesID = targetSeriesID
        self.title = title
        self.message = message
        self.createdAt = createdAt
    }
}

/// Stored as one atomic JSON snapshot so subscriptions and deduplication survive relaunches.
struct FollowUpSnapshot: Codable, Sendable {
    var items: [FollowUp] = []
    var notices: [FollowUpNotice] = []
    var seenNoticeKeys: [String] = []
    var lastAnnouncementScanAt: Date?
}

private let followUpSeasonSuffix = try! NSRegularExpression(
    pattern: "(?:[（(]\\s*(?:第\\s*([0-9]+|[一二两三四五六七八九十百零〇]+)|([0-9]+))\\s*(?:季|部)\\s*[）)]|(?:第\\s*([0-9]+|[一二两三四五六七八九十百零〇]+)|([0-9]+))\\s*(?:季|部))\\s*$"
)

private func followUpTrimOuterQuotes(_ title: String) -> String {
    title.trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "《》〈〉「」『』【】"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Finds season suffixes such as “第三季”, “（第二季）” and “持械入宋(2季)”.
/// Chinese numerals must have 第 to avoid misreading titles such as “长安四季”.
func followUpSeasonNumber(_ title: String) -> Int? {
    let clean = followUpTrimOuterQuotes(title)
    let range = NSRange(clean.startIndex..<clean.endIndex, in: clean)
    guard let match = followUpSeasonSuffix.firstMatch(in: clean, range: range) else { return nil }
    for group in 1...4 {
        let captured = match.range(at: group)
        if captured.location != NSNotFound,
           let numberRange = Range(captured, in: clean) {
            return followUpChineseNumber(String(clean[numberRange]))
        }
    }
    return nil
}

private func followUpChineseNumber(_ value: String) -> Int? {
    if let number = Int(value) { return number > 0 ? number : nil }
    let digits: [Character: Int] = [
        "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
        "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
    ]
    if value.allSatisfy({ digits[$0] != nil }) {
        let result = value.reduce(0) { $0 * 10 + (digits[$1] ?? 0) }
        return result > 0 ? result : nil
    }
    var total = 0
    var current = 0
    for character in value {
        if let digit = digits[character] {
            current = digit
        } else if character == "十" {
            total += (current == 0 ? 1 : current) * 10
            current = 0
        } else if character == "百" {
            total += (current == 0 ? 1 : current) * 100
            current = 0
        } else {
            return nil
        }
    }
    let result = total + current
    return result > 0 ? result : nil
}

/// Removes a final season number while preserving the actual drama title.
func followUpRootTitle(_ title: String) -> String {
    let clean = followUpTrimOuterQuotes(title)
    let range = NSRange(clean.startIndex..<clean.endIndex, in: clean)
    guard let match = followUpSeasonSuffix.firstMatch(in: clean, range: range),
          let matchRange = Range(match.range, in: clean) else { return clean }
    let candidate = String(clean[..<matchRange.lowerBound])
        .trimmingCharacters(in: CharacterSet(charactersIn: "：: -—_·|"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return candidate.isEmpty ? clean : candidate
}

/// Exact normalized title comparison, ignoring season suffixes and common punctuation.
func followUpSameSeriesTitle(_ first: String, _ second: String) -> Bool {
    func normalize(_ value: String) -> String {
        followUpRootTitle(value).lowercased().filter {
            !$0.isWhitespace && !"《》〈〉「」『』【】()（）:：-_—·|".contains($0)
        }
    }
    let lhs = normalize(first)
    return !lhs.isEmpty && lhs == normalize(second)
}
