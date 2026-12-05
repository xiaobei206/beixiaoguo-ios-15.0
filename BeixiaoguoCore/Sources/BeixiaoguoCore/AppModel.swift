import Combine
import Foundation
import Openhongguo

@MainActor
public final class AppModel: ObservableObject {
    @Published public private(set) var recommendations: [SeriesSummary] = []
    @Published public private(set) var recommendationHasMore = true
    @Published public private(set) var isLoadingHome = false
    @Published public private(set) var homeLoadFailed = false

    @Published public private(set) var rankingItems: [RankItem] = []
    @Published public private(set) var rankingHasMore = true
    @Published public private(set) var rankContents: [RankContent] = []
    @Published public private(set) var rankContentID = ""
    @Published public private(set) var rankBoardID = ""
    @Published public private(set) var isLoadingRanking = false

    @Published public private(set) var newReleases: [NewRelease] = []
    @Published public private(set) var newDates: [String] = []
    @Published public private(set) var selectedNewDate = ""
    @Published public private(set) var newReleasesHasMore = true
    @Published public private(set) var isLoadingNewReleases = false

    @Published public private(set) var hotSearch: HotSearch?
    @Published public private(set) var suggestions: [String] = []
    @Published public private(set) var favorites: [LibraryItem]
    @Published public private(set) var history: [WatchRecord]
    @Published public private(set) var resumingHistoryID: String?
    @Published public var historyResumeError: String?
    @Published public private(set) var diagnostics: [String] = []
    @Published public private(set) var startupError: String?
    @Published public var lastError: String?

    public let player: PlayerManager
    public let playbackLab: PlaybackLabStore
    private let client: OpenhongguoClient?
    private let storage: LocalLibraryStore

    private var recommendationCursor = ""
    private var rankingCursor = ""
    private var newReleasesCursor = ""
    private var seenRecommendations = Set<String>()
    private var seenRankings = Set<String>()
    private var seenNewReleases = Set<String>()
    private var suggestionTask: Task<Void, Never>?

    public init() {
        let store = LocalLibraryStore()
        storage = store
        favorites = store.load([LibraryItem].self, name: "favorites.json") ?? []
        history = store.load([WatchRecord].self, name: "history.json") ?? []
        diagnostics = store.load([String].self, name: "diagnostics.json") ?? []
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
        player.applyPlaybackLab(playbackLab.config)

        if let failure { appendDiagnostic("SDK 初始化失败：\(failure)") }
        appendDiagnostic("应用初始化完成：最低系统 iOS 15.0")
    }

    // MARK: - 推荐

    public func loadHome(force: Bool = false) async {
        if force {
            recommendations = []
            recommendationCursor = ""
            recommendationHasMore = true
            homeLoadFailed = false
            seenRecommendations.removeAll()
        }
        await loadMoreHome()
        if hotSearch == nil { await loadHotSearch() }
    }

    public func loadMoreHome() async {
        guard !isLoadingHome, recommendationHasMore else { return }
        guard let client else {
            homeLoadFailed = true
            lastError = startupError ?? "SDK 尚未初始化"
            return
        }

        isLoadingHome = true
        homeLoadFailed = false
        let cursor = recommendationCursor
        appendDiagnostic("推荐请求开始：\(cursor.isEmpty ? "首屏" : "下一页")")
        defer { isLoadingHome = false }

        do {
            let page = try await client.discover(
                DiscoverOptions(cursor: cursor.isEmpty ? nil : cursor)
            )
            let before = recommendations.count
            var newItems: [SeriesSummary] = []
            for item in page.items {
                guard !item.id.isEmpty else { continue }
                guard seenRecommendations.insert(item.id).inserted else { continue }
                newItems.append(item)
            }
            // Publish one collection change per page rather than one per poster.
            recommendations.append(contentsOf: newItems)
            recommendationCursor = page.cursor
            recommendationHasMore = page.hasMore && !page.cursor.isEmpty
            homeLoadFailed = false
            lastError = nil
            appendDiagnostic("推荐成功：返回 \(page.items.count)，新增 \(recommendations.count - before)，累计 \(recommendations.count)，hasMore=\(recommendationHasMore)")
        } catch {
            homeLoadFailed = true
            lastError = error.localizedDescription
            appendDiagnostic("推荐失败：\(error.localizedDescription)")
        }
    }

    public func loadHotSearch() async {
        guard hotSearch == nil, let client else { return }
        do {
            hotSearch = try await client.hotSearch()
            appendDiagnostic("热搜成功：猜测词 \(hotSearch?.guesses.count ?? 0)，榜单 \(hotSearch?.boards.count ?? 0)")
        } catch {
            appendDiagnostic("热搜失败：\(error.localizedDescription)")
        }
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
        rankContentID = id
        rankBoardID = ""
        rankingItems = []
        rankingCursor = ""
        rankingHasMore = true
        seenRankings.removeAll()
        await loadMoreRanking()
    }

    public func selectRankBoard(_ id: String) async {
        guard id != rankBoardID else { return }
        rankBoardID = id
        rankingItems = []
        rankingCursor = ""
        rankingHasMore = true
        seenRankings.removeAll()
        await loadMoreRanking()
    }

    public func loadRanking(force: Bool = false) async {
        if force {
            rankingItems = []
            rankingCursor = ""
            rankingHasMore = true
            seenRankings.removeAll()
        }
        await loadMoreRanking()
    }

    public func loadMoreRanking() async {
        guard !isLoadingRanking, rankingHasMore else { return }
        guard let client else {
            lastError = startupError ?? "SDK 尚未初始化"
            return
        }

        isLoadingRanking = true
        let cursor = rankingCursor
        appendDiagnostic("排行榜请求开始：content=\(rankContentID)，board=\(rankBoardID)，\(cursor.isEmpty ? "首屏" : "下一页")")
        defer { isLoadingRanking = false }

        do {
            let page = try await client.shortRank(ShortRankQuery(
                content: rankContentID.isEmpty ? nil : rankContentID,
                board: rankBoardID.isEmpty ? nil : rankBoardID,
                cursor: cursor.isEmpty ? nil : cursor
            ))

            if !page.contents.isEmpty { rankContents = page.contents }
            if rankContentID.isEmpty {
                rankContentID = page.content.isEmpty
                    ? (page.contents.first(where: { $0.selected })?.id ?? "")
                    : page.content
            }
            if rankBoardID.isEmpty {
                let selected = page.contents
                    .first(where: { $0.id == rankContentID })?
                    .boards.first(where: { $0.selected })?.id ?? ""
                rankBoardID = page.board.isEmpty ? selected : page.board
            }

            let before = rankingItems.count
            for item in page.items where !item.seriesId.isEmpty && seenRankings.insert(item.seriesId).inserted {
                rankingItems.append(item)
            }
            rankingCursor = page.cursor
            rankingHasMore = page.hasMore && !page.cursor.isEmpty
            lastError = nil
            appendDiagnostic("排行榜成功：返回 \(page.items.count)，新增 \(rankingItems.count - before)，累计 \(rankingItems.count)")
        } catch {
            lastError = error.localizedDescription
            appendDiagnostic("排行榜失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 新剧日历

    public func selectNewDate(_ date: String) async {
        guard date != selectedNewDate else { return }
        selectedNewDate = date
        await loadNewReleases(force: true)
    }

    public func loadNewReleases(force: Bool = false) async {
        if force {
            newReleases = []
            newReleasesCursor = ""
            newReleasesHasMore = true
            seenNewReleases.removeAll()
        }
        await loadMoreNewReleases()
    }

    public func loadMoreNewReleases() async {
        guard !isLoadingNewReleases, newReleasesHasMore else { return }
        guard let client else {
            lastError = startupError ?? "SDK 尚未初始化"
            return
        }

        isLoadingNewReleases = true
        let cursor = newReleasesCursor
        appendDiagnostic("新剧请求开始：date=\(selectedNewDate.isEmpty ? "服务端默认" : selectedNewDate)，\(cursor.isEmpty ? "首屏" : "下一页")")
        defer { isLoadingNewReleases = false }

        do {
            let page = try await client.newReleases(NewReleaseQuery(
                date: selectedNewDate.isEmpty ? nil : selectedNewDate,
                cursor: cursor.isEmpty ? nil : cursor
            ))
            if !page.dates.isEmpty { newDates = page.dates }
            if selectedNewDate.isEmpty, !page.date.isEmpty { selectedNewDate = page.date }

            let before = newReleases.count
            for item in page.items where !item.seriesId.isEmpty && seenNewReleases.insert(item.seriesId).inserted {
                newReleases.append(item)
            }
            newReleasesCursor = page.cursor
            newReleasesHasMore = page.hasMore && !page.cursor.isEmpty
            lastError = nil
            appendDiagnostic("新剧成功：返回 \(page.items.count)，新增 \(newReleases.count - before)，累计 \(newReleases.count)，日期数 \(newDates.count)")
        } catch {
            lastError = error.localizedDescription
            appendDiagnostic("新剧失败：\(error.localizedDescription)")
        }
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
        let page = try await client.search(keyword, options: SearchOptions(
            cursor: cursor.isEmpty ? nil : cursor,
            pageSize: 20,
            tab: "剧集"
        ))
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
        appendDiagnostic("播放实验室参数已应用：\(playbackLab.config.profile.title)，RAM目标 \(playbackLab.config.ramLimitMiB)MiB，预热 \(playbackLab.config.resourceDepth) 集，单集 \(playbackLab.config.prefetchLimitMiB)MiB")
    }

    public func resetAnonymousDevice() async throws {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        do {
            try await client.resetDevice()
            appendDiagnostic("手动更换匿名设备成功")
        } catch {
            appendDiagnostic("手动更换匿名设备失败：\(error.localizedDescription)")
            throw error
        }
    }

    public func diagnosticReport() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "未知"
        let build = info["CFBundleVersion"] as? String ?? "未知"
        let physicalMiB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024)
        return [
            "贝小果 iOS \(version) (\(build))",
            "系统：\(ProcessInfo.processInfo.operatingSystemVersionString)",
            "最低系统：iOS 15.0",
            "设备物理内存：\(physicalMiB) MiB（不是应用可独占内存）",
            "Bundle ID：com.xiaobei206.beixiaoguo",
            "SDK：openhongguo 1.0.5（匿名设备）",
            "自动身份轮换：播放故障时按 SDK 策略；手动更换事件见最近事件",
            "推荐：\(recommendations.count)，hasMore=\(recommendationHasMore)，loading=\(isLoadingHome)",
            "排行榜：\(rankingItems.count)，content=\(rankContentID)，board=\(rankBoardID)，hasMore=\(rankingHasMore)",
            "新剧：\(newReleases.count)，date=\(selectedNewDate)，hasMore=\(newReleasesHasMore)",
            "收藏：\(favorites.count)，历史：\(history.count)",
            "播放：\(player.currentTitle) \(player.currentEpisode.map { "第\($0.number)集" } ?? "未播放")",
            "播放位置：\(Int(player.position))s / \(Int(player.duration))s，弹幕=\(player.showDanmaku ? "开" : "关")",
            "播放状态：\(player.isPlaying ? "播放中" : "暂停/缓冲")，错误=\(player.errorMessage ?? "无")",
            "实验室：\(playbackLab.config.profile.title)，RAM目标 \(playbackLab.config.ramLimitMiB)MiB，预热状态=\(player.prewarmStatus)，预取 \(player.prewarmedBytes) bytes",
            "已准备集数：\(player.prewarmEpisodes.map(String.init).joined(separator: ","))",
            "启动状态：\(startupError ?? "正常")",
            "",
            "最近事件：",
            diagnostics.suffix(80).joined(separator: "\n")
        ].joined(separator: "\n")
    }

    public func appendDiagnostic(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \(message)"
        diagnostics.append(line)
        if diagnostics.count > 200 {
            diagnostics.removeFirst(diagnostics.count - 200)
        }
        storage.save(diagnostics, name: "diagnostics.json")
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
