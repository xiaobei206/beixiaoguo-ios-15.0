import Combine
import Foundation
import Openhongguo
#if canImport(UIKit)
import UIKit
#endif

#if canImport(UIKit)
private final class PersistenceBackgroundTaskLease {
    var identifier: UIBackgroundTaskIdentifier = .invalid

    func finish() {
        guard identifier != .invalid else { return }
        let current = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(current)
    }
}
#endif

@MainActor
public final class AppModel: ObservableObject {
    @Published public private(set) var recommendations: [SeriesSummary] = []
    @Published public private(set) var recommendationHasMore = true
    @Published public private(set) var isLoadingHome = false
    @Published public private(set) var homeLoadFailed = false
    @Published public private(set) var homeError: String?

    @Published public private(set) var rankingItems: [RankItem] = []
    @Published public private(set) var rankingHasMore = true
    @Published public private(set) var rankContents: [RankContent] = []
    @Published public private(set) var rankContentID = ""
    @Published public private(set) var rankBoardID = ""
    @Published public private(set) var isLoadingRanking = false
    @Published public private(set) var rankingLoadFailed = false
    @Published public private(set) var rankingError: String?

    @Published public private(set) var newReleases: [NewRelease] = []
    @Published public private(set) var newDates: [String] = []
    @Published public private(set) var selectedNewDate = ""
    @Published public private(set) var newReleasesHasMore = true
    @Published public private(set) var isLoadingNewReleases = false
    @Published public private(set) var newReleasesLoadFailed = false
    @Published public private(set) var newReleasesError: String?

    @Published public private(set) var hotSearch: HotSearch?
    @Published public private(set) var suggestions: [String] = []
    @Published public private(set) var followUps: [FollowUp]
    @Published public private(set) var followUpNotices: [FollowUpNotice]
    @Published public private(set) var activeFollowUpNotice: FollowUpNotice?
    @Published public private(set) var isScanningFollowUps = false
    @Published public private(set) var favorites: [LibraryItem]
    @Published public private(set) var history: [WatchRecord]
    @Published public private(set) var resumingHistoryID: String?
    @Published public var historyResumeError: String?
    public private(set) var diagnostics: [String] = []
    @Published public private(set) var startupError: String?
    @Published public var lastError: String?
    public var handoffReceiverStatus = "未开启"

    public let diagnosticCenter = DiagnosticCenter()
    public let player: PlayerManager
    public let playbackLab: PlaybackLabStore
    private let client: OpenhongguoClient?
    private let storage: LocalLibraryStore
    private let diagnosticsDateFormatter = ISO8601DateFormatter()
    private var handoffEvents: [String] = []
    private var diagnosticsFlushTask: Task<Void, Never>?
    private var danmakuGateTimingRing: [String] = []

    private var recommendationCursor = ""
    private var rankingCursor = ""
    private var newReleasesCursor = ""
    private var seenRecommendations = Set<String>()
    private var seenRankings = Set<String>()
    private var seenNewReleases = Set<String>()
    private var suggestionTask: Task<Void, Never>?
    private var inboundHandoffGeneration = 0
    private var activeInboundHandoffToken: Int?
    private var inboundHandoffCancelReason: String?

    // AppModel owns feed requests so a SwiftUI tab disappearing cannot cancel
    // the underlying first-page network operation.
    private var homeRequestTask: Task<Void, Never>?
    private var homeRequestID: UUID?
    private var rankingRequestTask: Task<Void, Never>?
    private var rankingRequestID: UUID?
    private var newReleasesRequestTask: Task<Void, Never>?
    private var newReleasesRequestID: UUID?
    private var hotSearchRequestTask: Task<Void, Never>?
    private var hotSearchRequestID: UUID?
    private var followUpSeenNoticeKeys: [String] = []
    private var followUpLastAnnouncementScanAt: Date?
    private var followUpLastScanStartedAt = Date.distantPast
    private var followUpScanRunning = false
    private var followUpForegroundActive = false

    public init() {
        let store = LocalLibraryStore()
        storage = store
        let followUpSnapshot = store.load(FollowUpSnapshot.self, name: "follow-ups.json") ?? FollowUpSnapshot()
        followUps = followUpSnapshot.items
        followUpNotices = followUpSnapshot.notices
        followUpSeenNoticeKeys = Array(followUpSnapshot.seenNoticeKeys.suffix(500))
        followUpLastAnnouncementScanAt = followUpSnapshot.lastAnnouncementScanAt
        favorites = store.load([LibraryItem].self, name: "favorites.json") ?? []
        history = store.load([WatchRecord].self, name: "history.json") ?? []
        diagnostics = store.load([String].self, name: "diagnostics.json") ?? []
        handoffEvents = store.load([String].self, name: "handoff-events.json") ?? []
        if handoffEvents.count > 30 { handoffEvents = Array(handoffEvents.suffix(30)) }
        playbackLab = PlaybackLabStore()

        var madeClient: OpenhongguoClient?
        var failure: String?
        do {
            // The SDK keeps its anonymous-device profile under Application Support.
            madeClient = try OpenhongguoClient.create()
        } catch {
            failure = error.localizedDescription
        }
        client = madeClient
        startupError = failure

        player = PlayerManager(client: madeClient)
        player.onProgress = { [weak self] progress in self?.recordProgress(progress) }
        player.onDiagnostic = { [weak self] message in self?.appendDiagnostic(message) }
        player.onTelemetry = { [weak self] event in self?.diagnosticCenter.recordLegacyMessage(event) }
        for line in diagnostics.suffix(200) { diagnosticCenter.recordLegacyMessage(line) }
        player.applyPlaybackLab(playbackLab.config)

        if let failure { appendDiagnostic("SDK 初始化失败：\(failure)") }
        appendDiagnostic("应用初始化完成：最低系统 iOS 15.0")
    }

    // MARK: - 推荐

    public func loadHome(force: Bool = false) async {
        if !force && !recommendations.isEmpty {
            if hotSearch == nil { await loadHotSearch() }
            return
        }
        if force {
            await runHomeRequest(reset: true)
        } else {
            await loadMoreHome()
        }
        if hotSearch == nil { await loadHotSearch() }
    }

    public func loadMoreHome() async {
        if let active = homeRequestTask {
            await active.value
            return
        }
        await runHomeRequest(reset: false)
    }

    private func runHomeRequest(reset: Bool) async {
        if reset {
            while let active = homeRequestTask { await active.value }
        } else if let active = homeRequestTask {
            await active.value
            return
        }
        guard reset || recommendationHasMore else { return }
        guard let client else {
            homeLoadFailed = !reset
            homeError = startupError ?? "SDK 尚未初始化"
            return
        }

        isLoadingHome = true
        homeLoadFailed = false
        homeError = nil
        let cursor = reset ? "" : recommendationCursor
        let requestID = UUID()
        homeRequestID = requestID
        appendDiagnostic("推荐请求开始：\(reset ? "刷新首屏" : (cursor.isEmpty ? "首屏" : "下一页"))")

        let request = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.homeRequestID == requestID {
                    self.homeRequestTask = nil
                    self.homeRequestID = nil
                    self.isLoadingHome = false
                }
            }
            do {
                let page = try await client.discover(
                    DiscoverOptions(cursor: cursor.isEmpty ? nil : cursor)
                )
                var nextSeen = reset ? Set<String>() : self.seenRecommendations
                var newItems: [SeriesSummary] = []
                for item in page.items {
                    guard !item.id.isEmpty else { continue }
                    guard nextSeen.insert(item.id).inserted else { continue }
                    newItems.append(item)
                }

                if reset {
                    // Keep the old list visible while refreshing; replace it only after success.
                    self.recommendations = newItems
                } else {
                    self.recommendations.append(contentsOf: newItems)
                }
                self.seenRecommendations = nextSeen
                self.recommendationCursor = page.cursor
                self.recommendationHasMore = page.hasMore && !page.cursor.isEmpty
                self.homeLoadFailed = false
                self.homeError = nil
                self.appendDiagnostic("推荐成功：返回 \(page.items.count)，新增 \(newItems.count)，累计 \(self.recommendations.count)，hasMore=\(self.recommendationHasMore)")
            } catch {
                if Self.isRequestCancellation(error) {
                    self.appendDiagnostic("推荐请求被取消；保留现有内容，不显示为业务错误")
                    return
                }
                self.homeLoadFailed = !reset
                self.homeError = error.localizedDescription
                self.appendDiagnostic("推荐失败：\(error.localizedDescription)，reset=\(reset)")
            }
        }
        homeRequestTask = request
        await request.value
    }

    public func loadHotSearch() async {
        if hotSearch != nil { return }
        if let active = hotSearchRequestTask {
            await active.value
            return
        }
        guard let client else { return }

        let requestID = UUID()
        hotSearchRequestID = requestID
        let request = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.hotSearchRequestID == requestID {
                    self.hotSearchRequestTask = nil
                    self.hotSearchRequestID = nil
                }
            }
            do {
                let result = try await client.hotSearch()
                self.hotSearch = result
                self.appendDiagnostic("热搜成功：猜测词 \(result.guesses.count)，榜单 \(result.boards.count)")
            } catch {
                if Self.isRequestCancellation(error) {
                    self.appendDiagnostic("热搜请求被取消；等待后续进入时重试")
                } else {
                    self.appendDiagnostic("热搜失败：\(error.localizedDescription)")
                }
            }
        }
        hotSearchRequestTask = request
        await request.value
    }

    // MARK: - 排行榜

    public var visibleRankContents: [RankContent] {
        rankContents.filter {
            !$0.id.isEmpty && !$0.boards.isEmpty && !$0.name.contains("演员")
        }
    }

    public var visibleRankBoards: [RankBoard] {
        visibleRankContents.first(where: { $0.id == rankContentID })?.boards ?? []
    }

    public func selectRankContent(_ id: String) async {
        guard id != rankContentID else { return }
        rankingRequestTask?.cancel()
        rankingRequestTask = nil
        rankingRequestID = nil
        isLoadingRanking = false
        rankContentID = id
        rankBoardID = ""
        rankingItems = []
        rankingCursor = ""
        rankingHasMore = true
        rankingLoadFailed = false
        rankingError = nil
        seenRankings.removeAll()
        await runRankingRequest(reset: true)
    }

    public func selectRankBoard(_ id: String) async {
        guard id != rankBoardID else { return }
        rankingRequestTask?.cancel()
        rankingRequestTask = nil
        rankingRequestID = nil
        isLoadingRanking = false
        rankBoardID = id
        rankingItems = []
        rankingCursor = ""
        rankingHasMore = true
        rankingLoadFailed = false
        rankingError = nil
        seenRankings.removeAll()
        await runRankingRequest(reset: true)
    }

    public func loadRanking(force: Bool = false) async {
        if !force && !rankingItems.isEmpty { return }
        if force {
            await runRankingRequest(reset: true)
        } else {
            await loadMoreRanking()
        }
    }

    public func loadMoreRanking() async {
        if let active = rankingRequestTask {
            await active.value
            return
        }
        await runRankingRequest(reset: false)
    }

    private func runRankingRequest(reset: Bool) async {
        if reset {
            while let active = rankingRequestTask { await active.value }
        } else if let active = rankingRequestTask {
            await active.value
            return
        }
        guard reset || rankingHasMore else { return }
        guard let client else {
            rankingLoadFailed = !reset
            rankingError = startupError ?? "SDK 尚未初始化"
            return
        }

        isLoadingRanking = true
        rankingLoadFailed = false
        rankingError = nil
        let cursor = reset ? "" : rankingCursor
        let contentID = rankContentID
        let boardID = rankBoardID
        let requestID = UUID()
        rankingRequestID = requestID
        appendDiagnostic("排行榜请求开始：content=\(contentID)，board=\(boardID)，\(reset ? "刷新首屏" : (cursor.isEmpty ? "首屏" : "下一页"))")

        let request = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.rankingRequestID == requestID {
                    self.rankingRequestTask = nil
                    self.rankingRequestID = nil
                    self.isLoadingRanking = false
                }
            }
            do {
                let page = try await client.shortRank(ShortRankQuery(
                    content: contentID.isEmpty ? nil : contentID,
                    board: boardID.isEmpty ? nil : boardID,
                    cursor: cursor.isEmpty ? nil : cursor
                ))
                guard !Task.isCancelled, self.rankingRequestID == requestID else { return }
                if !page.contents.isEmpty { self.rankContents = page.contents }
                if self.rankContentID.isEmpty {
                    self.rankContentID = page.content.isEmpty
                        ? (page.contents.first(where: { $0.selected })?.id ?? "")
                        : page.content
                }
                if self.rankBoardID.isEmpty {
                    let selected = page.contents.first(where: { $0.id == self.rankContentID })?
                        .boards.first(where: { $0.selected })?.id ?? ""
                    self.rankBoardID = page.board.isEmpty ? selected : page.board
                }

                var nextSeen = reset ? Set<String>() : self.seenRankings
                var newItems: [RankItem] = []
                for item in page.items {
                    guard !item.seriesId.isEmpty else { continue }
                    guard nextSeen.insert(item.seriesId).inserted else { continue }
                    newItems.append(item)
                }
                if reset {
                    // A refresh swaps the list only after the replacement page succeeds.
                    self.rankingItems = newItems
                } else {
                    self.rankingItems.append(contentsOf: newItems)
                }
                self.seenRankings = nextSeen
                self.rankingCursor = page.cursor
                self.rankingHasMore = page.hasMore && !page.cursor.isEmpty
                self.rankingLoadFailed = false
                self.rankingError = nil
                self.appendDiagnostic("排行榜成功：返回 \(page.items.count)，新增 \(newItems.count)，累计 \(self.rankingItems.count)，reset=\(reset)")
            } catch {
                guard !Task.isCancelled, self.rankingRequestID == requestID else { return }
                if Self.isRequestCancellation(error) {
                    self.appendDiagnostic("排行榜请求被取消；保留现有内容，不显示为业务错误")
                    return
                }
                self.rankingLoadFailed = !reset
                self.rankingError = error.localizedDescription
                self.appendDiagnostic("排行榜失败：\(error.localizedDescription)，reset=\(reset)")
            }
        }
        rankingRequestTask = request
        await request.value
    }

    // MARK: - 新剧日历

    public func selectNewDate(_ date: String) async {
        guard date != selectedNewDate else { return }
        newReleasesRequestTask?.cancel()
        newReleasesRequestTask = nil
        newReleasesRequestID = nil
        isLoadingNewReleases = false
        selectedNewDate = date
        newReleases = []
        newReleasesCursor = ""
        newReleasesHasMore = true
        newReleasesLoadFailed = false
        newReleasesError = nil
        seenNewReleases.removeAll()
        await runNewReleasesRequest(reset: true)
    }

    public func loadNewReleases(force: Bool = false) async {
        if !force && !newReleases.isEmpty { return }
        if force {
            await runNewReleasesRequest(reset: true)
        } else {
            await loadMoreNewReleases()
        }
    }

    public func loadMoreNewReleases() async {
        if let active = newReleasesRequestTask {
            await active.value
            return
        }
        await runNewReleasesRequest(reset: false)
    }

    private func runNewReleasesRequest(reset: Bool) async {
        if reset {
            while let active = newReleasesRequestTask { await active.value }
        } else if let active = newReleasesRequestTask {
            await active.value
            return
        }
        guard reset || newReleasesHasMore else { return }
        guard let client else {
            newReleasesLoadFailed = !reset
            newReleasesError = startupError ?? "SDK 尚未初始化"
            return
        }

        isLoadingNewReleases = true
        newReleasesLoadFailed = false
        newReleasesError = nil
        let cursor = reset ? "" : newReleasesCursor
        let date = selectedNewDate
        let requestID = UUID()
        newReleasesRequestID = requestID
        appendDiagnostic("新剧请求开始：date=\(date.isEmpty ? "服务端默认" : date)，\(reset ? "刷新首屏" : (cursor.isEmpty ? "首屏" : "下一页"))")

        let request = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.newReleasesRequestID == requestID {
                    self.newReleasesRequestTask = nil
                    self.newReleasesRequestID = nil
                    self.isLoadingNewReleases = false
                }
            }
            do {
                let page = try await client.newReleases(NewReleaseQuery(
                    date: date.isEmpty ? nil : date,
                    cursor: cursor.isEmpty ? nil : cursor
                ))
                guard !Task.isCancelled, self.newReleasesRequestID == requestID else { return }
                if !page.dates.isEmpty { self.newDates = page.dates }
                if self.selectedNewDate.isEmpty, !page.date.isEmpty { self.selectedNewDate = page.date }

                var nextSeen = reset ? Set<String>() : self.seenNewReleases
                var newItems: [NewRelease] = []
                for item in page.items {
                    guard !item.seriesId.isEmpty else { continue }
                    guard nextSeen.insert(item.seriesId).inserted else { continue }
                    newItems.append(item)
                }
                if reset {
                    // Keep existing items visible until a refresh response succeeds.
                    self.newReleases = newItems
                } else {
                    self.newReleases.append(contentsOf: newItems)
                }
                self.seenNewReleases = nextSeen
                self.newReleasesCursor = page.cursor
                self.newReleasesHasMore = page.hasMore && !page.cursor.isEmpty
                self.newReleasesLoadFailed = false
                self.newReleasesError = nil
                self.appendDiagnostic("新剧成功：返回 \(page.items.count)，新增 \(newItems.count)，累计 \(self.newReleases.count)，日期数 \(self.newDates.count)，reset=\(reset)")
            } catch {
                guard !Task.isCancelled, self.newReleasesRequestID == requestID else { return }
                if Self.isRequestCancellation(error) {
                    self.appendDiagnostic("新剧请求被取消；保留现有内容，不显示为业务错误")
                    return
                }
                self.newReleasesLoadFailed = !reset
                self.newReleasesError = error.localizedDescription
                self.appendDiagnostic("新剧失败：\(error.localizedDescription)，reset=\(reset)")
            }
        }
        newReleasesRequestTask = request
        await request.value
    }

    // MARK: - 搜索

    public func loadSuggestions(_ prefix: String) async {
        let value = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        suggestionTask?.cancel()
        guard !value.isEmpty, let client else {
            suggestions = []
            return
        }
        suggestionTask = Task { [weak self] in
            do {
                let result = try await client.suggest(value)
                guard !Task.isCancelled else { return }
                self?.suggestions = result.map(\.text).filter { !$0.isEmpty }
            } catch {
                guard !Task.isCancelled else { return }
                self?.suggestions = []
            }
        }
        await suggestionTask?.value
    }

    public func searchPage(_ query: String, cursor: String = "") async throws -> Page<SeriesSummary> {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return Page() }
        let page: Page<SeriesSummary>
        do {
            page = try await client.search(keyword, options: SearchOptions(
                cursor: cursor.isEmpty ? nil : cursor,
                pageSize: 20,
                tab: "剧集"
            ))
        } catch let error as OpenhongguoError where error.code == .paramInvalid && !Task.isCancelled {
            appendDiagnostic("搜索标签参数不兼容，回退默认搜索：\(keyword)")
            page = try await client.search(keyword, options: SearchOptions(
                cursor: cursor.isEmpty ? nil : cursor,
                pageSize: 20,
                tab: nil
            ))
        } catch {
            throw error
        }
        appendDiagnostic("搜索完成：\(keyword)，返回 \(page.items.count)，hasMore=\(page.hasMore)")
        return page
    }

    public func search(_ query: String) async throws -> [SeriesSummary] {
        try await searchPage(query).items
    }

    // MARK: - 剧集详情

    public func fetchSeries(_ id: String) async throws -> Series {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        return try await client.getSeries(id)
    }

    public func fetchEpisodes(_ id: String) async throws -> [Episode] {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        let page = try await client.listEpisodes(id, options: EpisodeOptions(pageSize: 300))
        return page.items
    }

    public func fetchSeasons(_ id: String) async throws -> Album {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        return try await client.seasons(id)
    }

    /// Resolve incoming handoff metadata through the local SDK; no URL or key is accepted.
    public func cancelActiveInboundHandoff(reason: String) {
        guard activeInboundHandoffToken != nil else { return }
        inboundHandoffCancelReason = reason
        inboundHandoffGeneration &+= 1
        activeInboundHandoffToken = nil
        player.dismiss()
        appendDiagnostic("接力播放已中止：\(reason)")
    }

    public func receiveHandoff(seriesID: String, episode: Int, positionMs: Int64) async -> (Bool, String) {
        guard !Task.isCancelled,
              !seriesID.isEmpty, seriesID.count <= 256, (1...100_000).contains(episode),
              (0...HandoffProtocolV1.maxPositionMs).contains(positionMs) else {
            return (false, "接力任务参数无效")
        }

        if activeInboundHandoffToken != nil {
            cancelActiveInboundHandoff(reason: "本机已有新的接力任务，旧任务已取消")
        }
        inboundHandoffGeneration &+= 1
        let token = inboundHandoffGeneration
        activeInboundHandoffToken = token
        inboundHandoffCancelReason = nil
        defer {
            if activeInboundHandoffToken == token {
                activeInboundHandoffToken = nil
            }
        }

        func cancelledMessage() -> String? {
            if Task.isCancelled || inboundHandoffGeneration != token {
                return inboundHandoffCancelReason ?? "本机接力播放已中止"
            }
            return nil
        }

        do {
            async let seriesRequest = fetchSeries(seriesID)
            async let episodesRequest = fetchEpisodes(seriesID)
            let (series, episodes) = try await (seriesRequest, episodesRequest)
            if let reason = cancelledMessage() { return (false, reason) }

            guard let index = episodes.firstIndex(where: { $0.number == episode }) else {
                return (false, "本机片库中找不到第 \(episode) 集")
            }
            guard episodes[index].playable else {
                return (false, "第 \(episode) 集当前不可播放")
            }
            let album: Album? = (series.isMultiSeason || !series.relatedAlbumId.isEmpty)
                ? (try? await fetchSeasons(seriesID)) : nil
            if let reason = cancelledMessage() { return (false, reason) }

            player.dismissOverlaysForHandoff()
            let deadline = Date().addingTimeInterval(34)
            await player.play(
                series: series,
                episodes: episodes,
                at: index,
                resumeAt: Double(positionMs) / 1000.0,
                album: album
            )
            if let reason = cancelledMessage() { return (false, reason) }

            if let playError = player.errorMessage, !playError.isEmpty {
                player.dismiss()
                appendDiagnostic("接力任务播放失败：series=\(seriesID)，episode=\(episode)，error=\(playError)")
                return (false, playError)
            }

            guard player.currentSeriesID == seriesID,
                  player.currentEpisode?.id == episodes[index].id else {
                return (false, "本机接力播放已被其他操作取消或替换")
            }

            while Date() < deadline {
                if let reason = cancelledMessage() { return (false, reason) }
                guard player.isPresented,
                      player.currentSeriesID == seriesID,
                      player.currentEpisode?.id == episodes[index].id else {
                    return (false, "本机接力播放已被其他操作取消或替换")
                }
                if let playError = player.errorMessage, !playError.isEmpty {
                    player.dismiss()
                    return (false, playError)
                }
                let confirmed = player.firstFrameCommitted ||
                    (!player.isUsingCustomMP4Engine && player.isPlaying && !player.isLoading)
                if confirmed && player.playbackIsActivelyPlaying {
                    appendDiagnostic("收到接力任务并已起播：series=\(seriesID)，episode=\(episode)，positionMs=\(positionMs)")
                    return (true, "\(HandoffDeviceIdentity.currentModelName) 已开始播放《\(series.title)》第 \(episode) 集")
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }

            if activeInboundHandoffToken == token,
               player.currentSeriesID == seriesID,
               player.currentEpisode?.id == episodes[index].id {
                player.dismiss()
            }
            return (false, "本机加载视频超时，请检查网络或重试")
        } catch {
            if let reason = cancelledMessage() { return (false, reason) }
            appendDiagnostic("接力任务加载失败：series=\(seriesID)，episode=\(episode)，error=\(error.localizedDescription)")
            return (false, error.localizedDescription)
        }
    }

    // MARK: - 本地追更预约

    public func isFollowing(_ seriesID: String) -> Bool {
        followUps.contains { item in
            item.seriesID == seriesID || item.seasons.contains { $0.seriesID == seriesID }
        }
    }

    /// Adds a local follow-up for the whole drama, including known grey seasons.
    /// Returns false when it is already tracked or the local list has reached its cap.
    @discardableResult
    public func addFollowUp(for series: Series, album: Album?) -> Bool {
        guard !isFollowing(series.id), followUps.count < 200 else {
            appendDiagnostic("追更预约未添加：已存在或本地上限 200 部")
            return false
        }

        var known = (album?.seasons ?? []).map { season in
            FollowUpSeason(
                seriesID: season.seriesId,
                title: season.title,
                number: season.index > 0 ? season.index : (followUpSeasonNumber(season.title) ?? 1),
                episodeCount: season.episodeCount
            )
        }
        if !known.contains(where: { $0.seriesID == series.id }) {
            known.append(FollowUpSeason(
                seriesID: series.id,
                title: series.title,
                number: series.seasonIndex > 0
                    ? series.seasonIndex
                    : (followUpSeasonNumber(series.title) ?? 1),
                episodeCount: series.episodeCount
            ))
        }
        known = Dictionary(known.map { ($0.seriesID, $0) }, uniquingKeysWith: { first, _ in first })
            .values
            .sorted { $0.number == $1.number ? $0.seriesID < $1.seriesID : $0.number < $1.number }

        let item = FollowUp(
            seriesID: series.id,
            title: series.title,
            coverURL: series.coverUrl,
            seasons: known,
            initialized: false
        )
        followUps.insert(item, at: 0)
        persistFollowUpSnapshot()
        appendDiagnostic("新增追更预约：\(series.title)，当前已预约 \(followUps.count) 部")
        if followUpForegroundActive {
            Task { @MainActor [weak self] in await self?.scanFollowUps(force: true) }
        }
        return true
    }

    public func removeFollowUp(seriesID: String) {
        guard let item = followUps.first(where: {
            $0.seriesID == seriesID || $0.seasons.contains { $0.seriesID == seriesID }
        }) else { return }
        followUps.removeAll { $0.seriesID == item.seriesID }
        followUpNotices.removeAll { $0.rootSeriesID == item.seriesID }
        if activeFollowUpNotice?.rootSeriesID == item.seriesID {
            activeFollowUpNotice = nil
        }
        persistFollowUpSnapshot()
        appendDiagnostic("取消追更预约：\(item.title)")
        presentNextFollowUpNotice()
    }

    /// Scanning and alerts are enabled only while the app is in the foreground.
    public func setFollowUpForegroundActive(_ active: Bool) {
        followUpForegroundActive = active
        if active {
            presentNextFollowUpNotice()
        } else {
            // Keep undismissed notices queued so they can be shown on the next foreground.
            activeFollowUpNotice = nil
        }
    }

    public func dismissActiveFollowUpNotice() {
        guard let active = activeFollowUpNotice else { return }
        activeFollowUpNotice = nil
        followUpNotices.removeAll { $0.key == active.key }
        persistFollowUpSnapshot()
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.presentNextFollowUpNotice()
        }
    }

    /// The app calls this immediately on foreground and then roughly every 15 minutes.
    /// Season lists are checked in small batches; title search and release-calendar
    /// queries are deliberately less frequent to avoid hammering the anonymous API.
    public func scanFollowUps(force: Bool = false) async {
        guard followUpForegroundActive,
              !followUpScanRunning,
              !followUps.isEmpty,
              let client else { return }

        let startedAt = Date()
        if !force && startedAt.timeIntervalSince(followUpLastScanStartedAt) < 120 { return }
        followUpLastScanStartedAt = startedAt
        followUpScanRunning = true
        isScanningFollowUps = true
        var discovered: [FollowUpNotice] = []
        defer {
            isScanningFollowUps = false
            followUpScanRunning = false
        }

        let batch = followUps.sorted { $0.lastCheckedAt < $1.lastCheckedAt }.prefix(5)
        for stored in batch {
            guard followUpForegroundActive, !Task.isCancelled else { return }
            guard var current = followUps.first(where: { $0.seriesID == stored.seriesID }) else { continue }
            let checkedAt = Date()
            let deepSearchDue = current.lastDeepSearchAt == .distantPast ||
                checkedAt.timeIntervalSince(current.lastDeepSearchAt) >= 6 * 60 * 60
            var deepSearchSucceeded = false
            var observed: [FollowUpSeason] = []

            if let album = try? await client.seasons(current.seriesID), !album.seasons.isEmpty {
                observed.append(contentsOf: album.seasons.map { season in
                    FollowUpSeason(
                        seriesID: season.seriesId,
                        title: season.title,
                        number: season.index > 0 ? season.index : (followUpSeasonNumber(season.title) ?? 1),
                        episodeCount: season.episodeCount
                    )
                })
            }
            if observed.isEmpty, !Task.isCancelled,
               let series = try? await client.getSeries(current.seriesID) {
                observed.append(FollowUpSeason(
                    seriesID: series.id,
                    title: series.title,
                    number: series.seasonIndex > 0
                        ? series.seasonIndex
                        : (followUpSeasonNumber(series.title) ?? 1),
                    episodeCount: series.episodeCount
                ))
            }

            if deepSearchDue, !Task.isCancelled {
                let root = followUpRootTitle(current.title)
                if root.isEmpty {
                    deepSearchSucceeded = true
                } else if let page = try? await client.search(root, options: SearchOptions(
                    cursor: nil, pageSize: 20, tab: "剧集"
                )) {
                    deepSearchSucceeded = true
                    for summary in page.items {
                        guard let number = followUpSeasonNumber(summary.title),
                              number > 0,
                              followUpSameSeriesTitle(current.title, summary.title) else { continue }
                        observed.append(FollowUpSeason(
                            seriesID: summary.id,
                            title: summary.title,
                            number: number,
                            episodeCount: summary.episodeCount
                        ))
                    }
                }
            }
            guard followUpForegroundActive, !Task.isCancelled else { return }

            if observed.isEmpty {
                current.lastCheckedAt = checkedAt
                if deepSearchSucceeded { current.lastDeepSearchAt = checkedAt }
                replaceFollowUp(current)
                continue
            }

            // Merge entries returned by seasons() and search() before comparing with the last snapshot.
            var aggregatedObserved: [String: FollowUpSeason] = [:]
            var observedOrder: [String] = []
            for candidate in observed where !candidate.seriesID.isEmpty {
                if let existing = aggregatedObserved[candidate.seriesID] {
                    aggregatedObserved[candidate.seriesID] = FollowUpSeason(
                        seriesID: candidate.seriesID,
                        title: existing.title.isEmpty ? candidate.title : existing.title,
                        number: max(existing.number, candidate.number),
                        episodeCount: max(existing.episodeCount, candidate.episodeCount)
                    )
                } else {
                    aggregatedObserved[candidate.seriesID] = candidate
                    observedOrder.append(candidate.seriesID)
                }
            }

            var previous: [String: FollowUpSeason] = [:]
            for season in current.seasons where previous[season.seriesID] == nil {
                previous[season.seriesID] = season
            }
            var merged = previous
            for seriesID in observedOrder {
                guard let candidate = aggregatedObserved[seriesID] else { continue }
                let old = previous[candidate.seriesID]
                if !current.initialized {
                    if let old {
                        merged[candidate.seriesID] = FollowUpSeason(
                            seriesID: candidate.seriesID,
                            title: candidate.title.isEmpty ? old.title : candidate.title,
                            number: candidate.number > 0 ? candidate.number : old.number,
                            episodeCount: max(old.episodeCount, candidate.episodeCount)
                        )
                    } else {
                        merged[candidate.seriesID] = candidate
                    }
                    continue
                }

                guard let old else {
                    if candidate.number > current.maxSeasonNumber {
                        let seasonLabel = "第 \(candidate.number) 季"
                        let message = candidate.episodeCount > 0
                            ? "\(seasonLabel)已上线，共 \(candidate.episodeCount) 集"
                            : "发现\(seasonLabel)，目前还没有可播放集数"
                        discovered.append(FollowUpNotice(
                            key: candidate.episodeCount > 0
                                ? "online:\(candidate.seriesID)"
                                : "season:\(candidate.seriesID):appeared",
                            rootSeriesID: current.seriesID,
                            targetSeriesID: candidate.seriesID,
                            title: candidate.title.isEmpty ? current.title : candidate.title,
                            message: message,
                            createdAt: checkedAt
                        ))
                    }
                    merged[candidate.seriesID] = candidate
                    continue
                }

                if candidate.episodeCount > old.episodeCount {
                    let seasonLabel = "第 \(candidate.number) 季"
                    let key: String
                    let message: String
                    if old.episodeCount <= 0 && candidate.episodeCount > 0 {
                        key = "online:\(candidate.seriesID)"
                        message = "\(seasonLabel)已上线，共 \(candidate.episodeCount) 集"
                    } else {
                        key = "episodes:\(candidate.seriesID):\(candidate.episodeCount)"
                        message = "\(seasonLabel)新增剧集，目前共 \(candidate.episodeCount) 集"
                    }
                    discovered.append(FollowUpNotice(
                        key: key,
                        rootSeriesID: current.seriesID,
                        targetSeriesID: candidate.seriesID,
                        title: candidate.title.isEmpty ? old.title : candidate.title,
                        message: message,
                        createdAt: checkedAt
                    ))
                }
                merged[candidate.seriesID] = FollowUpSeason(
                    seriesID: candidate.seriesID,
                    title: candidate.title.isEmpty ? old.title : candidate.title,
                    number: candidate.number > 0 ? candidate.number : old.number,
                    episodeCount: max(old.episodeCount, candidate.episodeCount)
                )
            }

            current.seasons = merged.values.sorted {
                $0.number == $1.number ? $0.seriesID < $1.seriesID : $0.number < $1.number
            }
            current.initialized = true
            current.lastCheckedAt = checkedAt
            if deepSearchSucceeded { current.lastDeepSearchAt = checkedAt }
            replaceFollowUp(current)
        }

        guard followUpForegroundActive, !Task.isCancelled else { return }
        let announcementAge = followUpLastAnnouncementScanAt.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        let hasNewSubscription = followUpLastAnnouncementScanAt.map { last in
            followUps.contains { $0.initialized && $0.addedAt > last }
        } ?? true
        if followUps.contains(where: \.initialized),
           (followUpLastAnnouncementScanAt == nil ||
            announcementAge >= 6 * 60 * 60 ||
            (hasNewSubscription && announcementAge >= 10 * 60)) {
            discovered.append(contentsOf: await scanFollowUpReleaseCalendar(client: client))
        }

        let announcedTargets = Set(discovered.filter { $0.key.hasPrefix("preannounce:") }.map(\.targetSeriesID))
        let deliver = discovered.filter {
            !($0.key.hasSuffix(":appeared") && announcedTargets.contains($0.targetSeriesID))
        }
        queueFollowUpNotices(deliver)
        appendDiagnostic("追更扫描完成：本轮检查 \(batch.count) 部，发现 \(deliver.count) 条新变化")
    }

    private func scanFollowUpReleaseCalendar(client: OpenhongguoClient) async -> [FollowUpNotice] {
        guard followUpForegroundActive, !Task.isCancelled,
              followUps.contains(where: \.initialized),
              let firstPage = try? await client.newReleases(NewReleaseQuery(date: nil, cursor: nil)) else {
            return []
        }
        var pages = [firstPage]
        let today = followUpTodayKey()
        var futureDates = Array(Set(firstPage.dates.filter { $0 > today })).sorted().prefix(7).map { $0 }
        if futureDates.isEmpty {
            futureDates = (1...7).compactMap { offset in
                Calendar.current.date(byAdding: .day, value: offset, to: Date()).map { Self.followUpDateFormatter.string(from: $0) }
            }
        }
        for date in futureDates {
            guard followUpForegroundActive, !Task.isCancelled else { return [] }
            if let page = try? await client.newReleases(NewReleaseQuery(date: date, cursor: nil)) {
                pages.append(page)
            }
        }

        var found: [FollowUpNotice] = []
        let followed = followUps.filter(\.initialized)
        for release in pages.flatMap(\.items).reduce(into: [NewRelease]()) { items, release in
            if !items.contains(where: { $0.seriesId == release.seriesId }) { items.append(release) }
        } {
            for item in followed {
                let known = item.seasons.first { $0.seriesID == release.seriesId }
                if let known, known.episodeCount > 0 { continue }
                guard known != nil || followUpSameSeriesTitle(item.title, release.title) else { continue }
                guard let number = followUpSeasonNumber(release.title) ?? known?.number,
                      known != nil || number > item.maxSeasonNumber else { continue }
                let seasonLabel = "第 \(number) 季"
                if release.online {
                    found.append(FollowUpNotice(
                        key: "online:\(release.seriesId)",
                        rootSeriesID: item.seriesID,
                        targetSeriesID: release.seriesId,
                        title: release.title.isEmpty ? item.title : release.title,
                        message: "\(seasonLabel)已上线，可以开始观看",
                        createdAt: Date()
                    ))
                } else if !release.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            !release.heat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    var details: [String] = []
                    let note = release.note.trimmingCharacters(in: .whitespacesAndNewlines)
                    let heat = release.heat.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !note.isEmpty { details.append(note) } else { details.append("官方已发布上线预告") }
                    if !heat.isEmpty { details.append(heat) }
                    found.append(FollowUpNotice(
                        key: "preannounce:\(release.seriesId):\(note)",
                        rootSeriesID: item.seriesID,
                        targetSeriesID: release.seriesId,
                        title: release.title.isEmpty ? item.title : release.title,
                        message: "\(seasonLabel)：\(details.joined(separator: " · "))",
                        createdAt: Date()
                    ))
                }
            }
        }
        followUpLastAnnouncementScanAt = Date()
        persistFollowUpSnapshot()
        return found
    }

    private func replaceFollowUp(_ item: FollowUp) {
        guard let index = followUps.firstIndex(where: { $0.seriesID == item.seriesID }) else { return }
        followUps[index] = item
        persistFollowUpSnapshot()
    }

    private func queueFollowUpNotices(_ incoming: [FollowUpNotice]) {
        let activeRootIDs = Set(followUps.map(\.seriesID))
        var seen = Set(followUpSeenNoticeKeys)
        let additions = incoming.reduce(into: [FollowUpNotice]()) { result, notice in
            guard !notice.key.isEmpty,
                  activeRootIDs.contains(notice.rootSeriesID),
                  seen.insert(notice.key).inserted else { return }
            result.append(notice)
            followUpSeenNoticeKeys.append(notice.key)
        }
        guard !additions.isEmpty else { return }
        followUpSeenNoticeKeys = Array(followUpSeenNoticeKeys.suffix(500))
        followUpNotices = Array((followUpNotices + additions).suffix(100))
        persistFollowUpSnapshot()
        presentNextFollowUpNotice()
    }

    public func presentPendingFollowUpNoticeIfNeeded() {
        presentNextFollowUpNotice()
    }

    private func presentNextFollowUpNotice() {
        guard followUpForegroundActive,
              !player.isPresented,
              activeFollowUpNotice == nil else { return }
        activeFollowUpNotice = followUpNotices.first
    }

    private func persistFollowUpSnapshot() {
        storage.save(
            FollowUpSnapshot(
                items: followUps,
                notices: followUpNotices,
                seenNoticeKeys: followUpSeenNoticeKeys,
                lastAnnouncementScanAt: followUpLastAnnouncementScanAt
            ),
            name: "follow-ups.json"
        )
    }

    private func followUpTodayKey() -> String {
        Self.followUpDateFormatter.string(from: Date())
    }

    private static let followUpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    // MARK: - 本地收藏和历史

    public func toggleFavorite(_ item: LibraryItem) {
        if let index = favorites.firstIndex(where: { $0.seriesID == item.seriesID }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(item, at: 0)
        }
        storage.save(favorites, name: "favorites.json")
        appendDiagnostic("收藏变更：\(item.seriesID)")
    }

    public func isFavorite(_ seriesID: String) -> Bool {
        favorites.contains { $0.seriesID == seriesID }
    }

    public func removeHistory(_ seriesID: String) {
        history.removeAll { $0.seriesID == seriesID }
        storage.save(history, name: "history.json")
    }

    public func clearHistory() {
        history.removeAll()
        storage.save(history, name: "history.json")
    }

    /// Continue directly from the saved episode and timestamp instead of merely opening details.
    public func resumeHistory(_ record: WatchRecord) async {
        guard resumingHistoryID == nil else { return }
        resumingHistoryID = record.seriesID
        historyResumeError = nil
        defer {
            if resumingHistoryID == record.seriesID { resumingHistoryID = nil }
        }

        do {
            async let seriesRequest = fetchSeries(record.seriesID)
            async let episodesRequest = fetchEpisodes(record.seriesID)
            let (series, episodes) = try await (seriesRequest, episodesRequest)
            guard let index = episodes.firstIndex(where: { $0.id == record.episodeID })
                    ?? episodes.firstIndex(where: { $0.number == record.episodeNumber }) else {
                throw AppError("找不到历史记录对应的第 \(record.episodeNumber) 集，请进入剧集详情重新选择")
            }
            guard episodes[index].playable else {
                throw AppError("历史记录对应的第 \(record.episodeNumber) 集暂时不可播放")
            }

            let resumeAt = max(0, record.position.isFinite ? record.position : 0)
            appendDiagnostic("从观看历史恢复：\(record.title)，第 \(episodes[index].number) 集，\(Int(resumeAt)) 秒")
            var album: Album?
            if series.isMultiSeason || !series.relatedAlbumId.isEmpty {
                album = try? await fetchSeasons(record.seriesID)
            }
            await player.play(
                series: series,
                episodes: episodes,
                at: index,
                resumeAt: resumeAt,
                album: album
            )
        } catch {
            historyResumeError = error.localizedDescription
            appendDiagnostic("观看历史恢复失败：\(record.seriesID)，\(error.localizedDescription)")
        }
    }

    public func clearHistoryResumeError() {
        historyResumeError = nil
    }

    // MARK: - 播放实验室和诊断

    public func applyPlaybackLab(_ config: PlaybackLabConfig) {
        playbackLab.update(config)
        player.applyPlaybackLab(playbackLab.config)
        appendDiagnostic("播放实验室参数已应用：\(playbackLab.config.profile.title)，RAM目标 \(playbackLab.config.ramLimitMiB)MiB，已看保留 \(playbackLab.config.retainedPreviousDepth) 集，预热后续 \(playbackLab.config.resourceDepth) 集，单集 \(playbackLab.config.prefetchLimitMiB)MiB")
    }

    public func resetAnonymousDevice() async throws {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        do {
            try await client.resetDevice()
            player.invalidatePlaybackCacheAfterDeviceReset()
            appendDiagnostic("手动更换匿名设备成功")
        } catch {
            appendDiagnostic("手动更换匿名设备失败：\(error.localizedDescription)")
            throw error
        }
    }

    public func diagnosticReport(fallbackPlaybackReport: String? = nil) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "未知"
        let build = info["CFBundleVersion"] as? String ?? "未知"
        let snapshotLines = player.playbackDiagnosticSnapshot()
        let detailed = diagnosticCenter.config.verbosity == .detailed
        let networkLines: [String] = [
            "stream=\(player.currentStreamIsHLS.map { $0 ? "HLS" : "Range/MP4" } ?? "UNKNOWN") definition=\(player.currentDefinition.isEmpty ? "自动" : player.currentDefinition)",
            player.activeCacheProgress.map {
                "active_cache=\($0.cachedBytes)/\($0.totalBytes)B complete=\($0.isComplete)"
            } ?? "active_cache=none"
        ]
        let danmakuLines = snapshotLines.filter {
            $0.localizedCaseInsensitiveContains("danmaku") || $0.contains("DANMAKU")
        }
        let snapshots: [(DiagnosticDomain, [String])] = [
            (.handoff, [
                "receiver_status=\(handoffReceiverStatus)",
                "local_device_id=\(PhoneHandoffReceiver.stableDeviceID())"
            ] + handoffEvents.suffix(30).map { "event=\($0)" }),
            (.playback, [
                "title=\(player.currentTitle) ep=\(player.currentEpisode.map { String($0.number) } ?? "none") pos=\(Int(player.position))/\(Int(player.duration))s playing=\(player.isPlaying) err=\(player.errorMessage ?? "none")",
                "engine=\(player.playbackEngineDiagnostic)",
                "transition=\(playbackLab.config.transitionMode.rawValue) status=\(player.transitionStatus) lastSwitchMs=\(player.lastSwitchLatencyMs.map { String($0) } ?? "UNKNOWN")"
            ] + (detailed ? snapshotLines : [])),
            (.decode, snapshotLines.filter {
                $0.contains("customCodec=") || $0.contains("hardwareCodecSupported=") ||
                $0.contains("audioRendererStatus=") || $0.contains("displayLayerStatus=") ||
                $0.contains("VT_FRAME_DROPPED") || $0.contains("VideoToolbox")
            }),
            (.network, networkLines),
            (.cache, [
                "lab=\(playbackLab.config.profile.title) target=\(playbackLab.config.ramLimitMiB)MiB effective=\(player.effectiveRamBudgetMiB)MiB prewarmed=\(player.prewarmedBytes)B",
                "status=\(player.prewarmStatus) retained=\(player.retainedEpisodes.map(String.init).joined(separator: ",")) upcoming=\(player.prewarmEpisodes.map(String.init).joined(separator: ","))"
            ]),
            (.danmaku, danmakuLines),
            (.feed, [
                "home=\(recommendations.count)(more=\(recommendationHasMore),loading=\(isLoadingHome)) rank=\(rankingItems.count)(more=\(rankingHasMore),loading=\(isLoadingRanking)) new=\(newReleases.count)(more=\(newReleasesHasMore),loading=\(isLoadingNewReleases))",
                "fav=\(favorites.count) followUp=\(followUps.count) history=\(history.count)",
                "startup=\(startupError ?? "ok")"
            ])
        ]
        var reportSnapshots = snapshots
        if let fallbackPlaybackReport, detailed,
           diagnosticCenter.config.isEnabled(.playback), snapshotLines.isEmpty {
            reportSnapshots.append((.playback, fallbackPlaybackReport.components(separatedBy: "\n")))
        }
        return diagnosticCenter.exportReport(appVersion: version, buildNumber: build, snapshots: reportSnapshots)
    }

    private static func isRequestCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let value = error as NSError
        return value.domain == NSURLErrorDomain && value.code == NSURLErrorCancelled
    }

    public func recordDiagnostic(
        domain: DiagnosticDomain,
        level: DiagnosticLevel = .info,
        code: String,
        message: String,
        foldIdentical: Bool = false
    ) {
        diagnosticCenter.record(domain: domain, level: level, code: code, message: message, foldIdentical: foldIdentical)
    }


    public func appendHandoffEvent(_ message: String) {
        let line = "\(diagnosticsDateFormatter.string(from: Date()))  \(message)"
        handoffEvents.append(line)
        if handoffEvents.count > 30 {
            handoffEvents.removeFirst(handoffEvents.count - 30)
        }
        storage.save(handoffEvents, name: "handoff-events.json")
        appendDiagnostic("HANDOFF_EVENT \(message)")
    }

    public func clearDiagnosticLogs() {
        diagnosticsFlushTask?.cancel()
        diagnosticsFlushTask = nil
        diagnostics.removeAll(keepingCapacity: true)
        danmakuGateTimingRing.removeAll(keepingCapacity: true)
        handoffEvents.removeAll(keepingCapacity: true)
        diagnosticCenter.clearAll()
        player.clearPlaybackTelemetry()
        storage.save(diagnostics, name: "diagnostics.json")
        storage.save(handoffEvents, name: "handoff-events.json")
    }

    public func appendDiagnostic(_ message: String) {
        diagnosticCenter.recordLegacyMessage(message)
        let line = "\(diagnosticsDateFormatter.string(from: Date()))  \(message)"
        if message.contains("DANMAKU_GATE_EVALUATE") {
            danmakuGateTimingRing.append(line)
            if danmakuGateTimingRing.count > 100 {
                danmakuGateTimingRing.removeFirst(danmakuGateTimingRing.count - 100)
            }
            return
        }
        diagnostics.append(line)
        if diagnostics.count > 200 {
            diagnostics.removeFirst(diagnostics.count - 200)
        }
        scheduleDiagnosticsFlush()
    }

    private func scheduleDiagnosticsFlush() {
        diagnosticsFlushTask?.cancel()
        diagnosticsFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            self.storage.save(self.diagnostics, name: "diagnostics.json")
            self.diagnosticsFlushTask = nil
        }
    }

    /// Persists the latest diagnostic snapshot and drains the serial library queue.
    /// On iOS, hold a background-task lease until the serial writer drains, while
    /// keeping file I/O and the queue barrier off MainActor.
    public func flushPersistence() {
        diagnosticsFlushTask?.cancel()
        diagnosticsFlushTask = nil
        storage.save(diagnostics, name: "diagnostics.json")
#if canImport(UIKit)
        let lease = PersistenceBackgroundTaskLease()
        lease.identifier = UIApplication.shared.beginBackgroundTask(
            withName: "BeixiaoguoPersistenceFlush"
        ) {
            DispatchQueue.main.async { lease.finish() }
        }
        storage.flush {
            DispatchQueue.main.async { lease.finish() }
        }
#else
        storage.flush()
#endif
    }

    private func recordProgress(_ progress: ProgressSnapshot) {
        let record = WatchRecord(
            seriesID: progress.seriesID,
            title: progress.title,
            coverURL: progress.coverURL,
            episodeID: progress.episodeID,
            episodeNumber: progress.episodeNumber,
            position: progress.position,
            duration: progress.duration
        )
        history.removeAll { $0.seriesID == progress.seriesID }
        history.insert(record, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        storage.save(history, name: "history.json")
    }
}
