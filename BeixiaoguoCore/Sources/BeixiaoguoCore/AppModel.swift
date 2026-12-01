import Combine
import Foundation
import Openhongguo

@MainActor
public final class AppModel: ObservableObject {
    @Published public private(set) var recommendations: [SeriesSummary] = []
    @Published public private(set) var rankingItems: [RankItem] = []
    @Published public private(set) var newReleases: [NewRelease] = []
    @Published public private(set) var hotSearch: HotSearch?
    @Published public private(set) var favorites: [LibraryItem]
    @Published public private(set) var history: [WatchRecord]
    @Published public private(set) var diagnostics: [String] = []
    @Published public private(set) var startupError: String?
    @Published public var lastError: String?
    @Published public private(set) var isLoadingHome = false
    @Published public private(set) var recommendationHasMore = true
    @Published public private(set) var rankingHasMore = true
    @Published public private(set) var rankContents: [RankContent] = []
    @Published public private(set) var rankContentID = ""
    @Published public private(set) var rankBoardID = ""
    @Published public private(set) var newDates: [String] = []
    @Published public private(set) var selectedNewDate = ""
    @Published public private(set) var newReleasesHasMore = true
    @Published public private(set) var isLoadingRanking = false
    @Published public private(set) var isLoadingNewReleases = false

    public let player: PlayerManager
    private let client: OpenhongguoClient?
    public let playbackLab: PlaybackLabStore
    private let storage: LocalLibraryStore
    private var recommendationCursor = ""
    private var rankingCursor = ""
    private var newReleasesCursor = ""
    private var seenRecommendations = Set<String>()
    private var seenRankings = Set<String>()
    private var seenNewReleases = Set<String>()

    public init() {
        let store = LocalLibraryStore()
        storage = store
        favorites = store.load([LibraryItem].self, name: "favorites.json") ?? []
        history = store.load([WatchRecord].self, name: "history.json") ?? []
        diagnostics = store.load([String].self, name: "diagnostics.json") ?? []
        playbackLab = PlaybackLabStore()

        var madeClient: OpenhongguoClient?
        var startFailure: String?
        do {
            // The official SDK stores an anonymous-device profile in
            // Application Support/openhongguo/anonymous.json by default.
            madeClient = try OpenhongguoClient.create()
        } catch {
            startFailure = error.localizedDescription
        }
        client = madeClient
        startupError = startFailure
        player = PlayerManager(client: madeClient)
        player.onProgress = { [weak self] progress in
            self?.recordProgress(progress)
        }
        player.onDiagnostic = { [weak self] message in self?.appendDiagnostic(message) }
        player.applyPlaybackLab(playbackLab.config)
        if let startFailure {
            appendDiagnostic("SDK 初始化失败：\(startFailure)")
        }
    }

    public func loadHome(force: Bool = false) async {
        if force {
            recommendations = []
            recommendationCursor = ""
            recommendationHasMore = true
            seenRecommendations.removeAll()
        }
        await loadMoreHome()
        if hotSearch == nil { await loadHotSearch() }
    }

    public func loadMoreHome() async {
        guard !isLoadingHome, recommendationHasMore else { return }
        guard let client else { lastError = startupError ?? "SDK 尚未初始化"; return }
        isLoadingHome = true
        let cursor = recommendationCursor
        appendDiagnostic("推荐请求开始：\(cursor.isEmpty ? "首屏" : "下一页")")
        defer { isLoadingHome = false }
        do {
            let page = try await client.discover(DiscoverOptions(cursor: cursor.isEmpty ? nil : cursor))
            let before = recommendations.count
            for item in page.items where !item.id.isEmpty && seenRecommendations.insert(item.id).inserted {
                recommendations.append(item)
            }
            recommendationCursor = page.cursor
            recommendationHasMore = page.hasMore && !page.cursor.isEmpty
            lastError = nil
            appendDiagnostic("推荐加载成功：返回 \(page.items.count)，新增 \(recommendations.count - before)，累计 \(recommendations.count)，hasMore=\(recommendationHasMore)")
        } catch {
            lastError = error.localizedDescription
            appendDiagnostic("推荐加载失败：\(error.localizedDescription)")
        }
    }

    public func loadHotSearch() async {
        guard hotSearch == nil, let client else { return }
        do {
            hotSearch = try await client.hotSearch()
            appendDiagnostic("热搜加载成功：猜测词 \(hotSearch?.guesses.count ?? 0)，榜单 \(hotSearch?.boards.count ?? 0)")
        } catch { appendDiagnostic("热搜加载失败：\(error.localizedDescription)") }
    }

    public var visibleRankContents: [RankContent] {
        rankContents.filter { !$0.id.isEmpty && !$0.boards.isEmpty && !$0.name.contains("演员") }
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
        guard let client else { lastError = startupError ?? "SDK 尚未初始化"; return }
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
                rankContentID = page.content.isEmpty ? (page.contents.first(where: { $0.selected })?.id ?? "") : page.content
            }
            if rankBoardID.isEmpty {
                let selected = page.contents.first(where: { $0.id == rankContentID })?.boards.first(where: { $0.selected })?.id ?? ""
                rankBoardID = page.board.isEmpty ? selected : page.board
            }
            let before = rankingItems.count
            for item in page.items where !item.seriesId.isEmpty && seenRankings.insert(item.seriesId).inserted {
                rankingItems.append(item)
            }
            rankingCursor = page.cursor
            rankingHasMore = page.hasMore && !page.cursor.isEmpty
            lastError = nil
            appendDiagnostic("排行榜加载成功：返回 \(page.items.count)，新增 \(rankingItems.count - before)，累计 \(rankingItems.count)")
        } catch {
            lastError = error.localizedDescription
            appendDiagnostic("排行榜加载失败：\(error.localizedDescription)")
        }
    }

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
        guard let client else { lastError = startupError ?? "SDK 尚未初始化"; return }
        isLoadingNewReleases = true
        let cursor = newReleasesCursor
        appendDiagnostic("新剧请求开始：date=\(selectedNewDate.isEmpty ? "默认日期" : selectedNewDate)")
        defer { isLoadingNewReleases = false }
        do {
            let page = try await client.newReleases(NewReleaseQuery(
                date: selectedNewDate.isEmpty ? nil : selectedNewDate,
                cursor: cursor.isEmpty ? nil : cursor
            ))
            if !page.dates.isEmpty { newDates = page.dates }
            let before = newReleases.count
            for item in page.items where !item.seriesId.isEmpty && seenNewReleases.insert(item.seriesId).inserted {
                newReleases.append(item)
            }
            newReleasesCursor = page.cursor
            newReleasesHasMore = page.hasMore && !page.cursor.isEmpty
            lastError = nil
            appendDiagnostic("新剧加载成功：返回 \(page.items.count)，新增 \(newReleases.count - before)，日期项 \(newDates.count)")
        } catch {
            lastError = error.localizedDescription
            appendDiagnostic("新剧加载失败：\(error.localizedDescription)")
        }
    }

    public func search(_ query: String) async throws -> [SeriesSummary] {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }
        let page = try await searchPage(normalized)
        return page.items
    }

    public func searchPage(_ query: String, cursor: String = "") async throws -> Page<SeriesSummary> {
        guard let client else { throw AppError(startupError ?? "SDK 尚未初始化") }
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return Page() }
        let page = try await client.search(normalized, options: SearchOptions(
            cursor: cursor.isEmpty ? nil : cursor, pageSize: 20, tab: "剧集"
        ))
        appendDiagnostic("搜索完成：\(normalized)，返回 \(page.items.count)，hasMore=\(page.hasMore)")
        return page
    }

    public func loadSuggestions(_ prefix: String) async {
        let value = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let client else { suggestions = []; return }
        do { suggestions = try await client.suggest(value).map { $0.text } }
        catch { suggestions = []; appendDiagnostic("搜索联想失败：\(error.localizedDescription)") }
    }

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

    public func toggleFavorite(_ item: LibraryItem) {
        if let index = favorites.firstIndex(where: { $0.seriesID == item.seriesID }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(item, at: 0)
        }
        storage.save(favorites, name: "favorites.json")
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

    public func diagnosticReport() -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "未知"
        let physicalMiB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024)
        return [
            "贝小果 iOS \(version) (\(build))",
            "系统：\(ProcessInfo.processInfo.operatingSystemVersionString)",
            "最低系统：iOS 15.0",
            "物理内存：\(physicalMiB) MiB（不代表应用可独占）",
            "Bundle ID：com.xiaobei206.beixiaoguo",
            "SDK：openhongguo 1.0.0（匿名设备）",
            "推荐：\(recommendations.count)，hasMore=\(recommendationHasMore)，loading=\(isLoadingHome)",
            "排行榜：\(rankingItems.count)，content=\(rankContentID)，board=\(rankBoardID)，hasMore=\(rankingHasMore)",
            "新剧：\(newReleases.count)，date=\(selectedNewDate)，hasMore=\(newReleasesHasMore)",
            "收藏：\(favorites.count)，历史：\(history.count)",
            "播放：\(player.currentTitle) \(player.currentEpisode.map { "第\\($0.number)集" } ?? "未播放")",
            "播放位置：\(Int(player.position))s / \(Int(player.duration))s，弹幕=\(player.showDanmaku ? "开" : "关")",
            "实验室：\(playbackLab.config.profile.title)，预热=\(player.prewarmStatus)，预取=\(player.prewarmedBytes) bytes",
            "启动状态：\(startupError ?? "正常")",
            "",
            "最近事件：",
            diagnostics.suffix(80).joined(separator: "\n")
        ].joined(separator: "\n")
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

    public func appendDiagnostic(_ message: String) {
        diagnostics.append("\(ISO8601DateFormatter().string(from: Date()))  \(message)")
        if diagnostics.count > 200 { diagnostics.removeFirst(diagnostics.count - 200) }
        storage.save(diagnostics, name: "diagnostics.json")
    }
}
