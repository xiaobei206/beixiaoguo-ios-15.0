import AVFoundation
import Combine
import Foundation
import Openhongguo

public enum PlayerDoubleSpeedState: Equatable {
    case off
    case held
    case locked
}

/// Direction sampled while a temporary/locked 2x hold is active.
public enum PlayerDoubleSpeedHoldDirection: Equatable {
    case none
    case up
    case down
}

@MainActor
public final class PlayerManager: ObservableObject {
    @Published public private(set) var isPresented = false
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
    @Published public private(set) var availableDefinitions: [String] = []
    @Published public private(set) var currentDefinition = ""
    @Published public private(set) var completionMessage: String?
    @Published public private(set) var position: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var isPlaying = false
    @Published public private(set) var danmaku: [Danmaku] = []
    @Published public private(set) var danmakuGeneration = 0
    @Published public private(set) var danmakuRevision = 0
    @Published public private(set) var showDanmaku = UserDefaults.standard.object(forKey: "beixiaoguo.player.danmaku") as? Bool ?? true
    @Published public private(set) var prewarmStatus = "待命"
    @Published public private(set) var prewarmEpisodes: [Int] = []
    @Published public private(set) var prewarmedBytes: Int64 = 0
    @Published public private(set) var activeCacheProgress: StreamCacheProgress?
    @Published public private(set) var prewarmCacheProgress: [Int: StreamCacheProgress] = [:]
    /// Effective playback rate; during temporary/locked hold this is 2x.
    /// baseSpeed independently retains the user's normal speed-menu selection.
    @Published public private(set) var speed: Float = 1.0
    @Published public private(set) var baseSpeed: Float = 1.0
    @Published public private(set) var doubleSpeedState: PlayerDoubleSpeedState = .off
    private var holdStartedFromLock = false

    public let avPlayer = AVPlayer()
    public var onProgress: ((ProgressSnapshot) -> Void)?
    public var onDiagnostic: ((String) -> Void)?
    public var currentSeriesID: String? { currentSeries?.id }

    private let client: OpenhongguoClient?
    private var currentSeries: Series?
    private var episodeList: [Episode] = []
    private var activeLoader: StreamLoader?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var playerStatusObservation: NSKeyValueObservation?
    private var defaultRateObservation: NSKeyValueObservation?
    private var preferredQuality: String?
    private var generation = 0
    private var danmakuTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var prewarmTaskID: UUID?
    private var prefetchLoaders: [Int: StreamLoader] = [:]
    private var prefetchedResults: [Int: PlaybackResult] = [:]
    private var prefetchedStreamURLs: [Int: String] = [:]
    private var labConfig = PlaybackLabConfig.preset(.balanced)
    private var lastProgressWriteSecond: Double = -Double.infinity

    init(client: OpenhongguoClient?) {
        self.client = client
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
    }

    public func play(
        series: Series,
        episodes: [Episode],
        at index: Int,
        resumeAt: Double = 0,
        album: Album? = nil
    ) async {
        guard episodes.indices.contains(index), episodes[index].playable else {
            errorMessage = "这一集暂时不可播放"
            onDiagnostic?("播放请求拒绝：index=\(index)，集数不存在或不可播放")
            return
        }
        // Save the previous session before replacing the series context, or the
        // previous episode can be recorded under the newly selected series ID.
        if currentEpisode != nil { saveProgress() }
        avPlayer.pause()
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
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

    public func nextEpisode() {
        guard currentIndex + 1 < episodeList.count else {
            saveProgress()
            completionMessage = "已经播放到最后一集"
            return
        }
        Task { await loadEpisode(at: currentIndex + 1, resumeAt: 0) }
    }

    public func previousEpisode() {
        guard currentIndex > 0 else { return }
        Task { await loadEpisode(at: currentIndex - 1, resumeAt: 0) }
    }

    public func playEpisode(at index: Int) {
        guard episodeList.indices.contains(index) else { return }
        let resume = currentEpisode?.id == episodeList[index].id ? position : 0
        Task { await loadEpisode(at: index, resumeAt: resume) }
    }

    public func changeQuality(to definition: String) {
        guard currentDefinition != definition, currentSeries != nil else { return }
        preferredQuality = definition
        Task { await loadEpisode(at: currentIndex, resumeAt: position) }
    }

    public func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        avPlayer.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600))
    }

    public func togglePlayback() {
        if avPlayer.rate > 0 { avPlayer.pause() }
        else { resumeAtSelectedSpeed() }
    }

    /// Explicit speed-menu selection (and genuine external rate selection).
    public func selectSpeed(_ rate: Float) {
        guard rate.isFinite, rate > 0 else { return }
        baseSpeed = rate
        holdStartedFromLock = false
        doubleSpeedState = .off
        applyEffectiveSpeed(rate)
    }

    /// Start temporary 2x and remember whether this hold started from a lock.
    public func beginHold() {
        guard !isLoading, doubleSpeedState == .off || doubleSpeedState == .locked else { return }
        holdStartedFromLock = doubleSpeedState == .locked
        if !holdStartedFromLock { baseSpeed = speed }
        doubleSpeedState = .held
        applyEffectiveSpeed(2.0)
        if avPlayer.rate <= 0 { resumeAtSelectedSpeed() }
    }

    /// Down locks 2x; when already locked, up unlocks and restores baseSpeed.
    /// A repeated hold released without upward movement keeps the existing lock.
    public func endHold(direction: PlayerDoubleSpeedHoldDirection = .none) {
        guard doubleSpeedState == .held else { return }
        if holdStartedFromLock {
            if direction == .up {
                doubleSpeedState = .off
                applyEffectiveSpeed(baseSpeed)
            } else {
                doubleSpeedState = .locked
                applyEffectiveSpeed(2.0)
            }
        } else if direction == .down {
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
        speed = rate
#if os(iOS)
        if #available(iOS 16.0, *), abs(avPlayer.defaultRate - speed) > 0.001 {
            avPlayer.defaultRate = speed
        }
#endif
        if avPlayer.rate > 0, abs(avPlayer.rate - rate) > 0.001 {
            avPlayer.rate = rate
        }
    }

    public func chooseDanmaku(_ enabled: Bool) {
        showDanmaku = enabled
        UserDefaults.standard.set(enabled, forKey: "beixiaoguo.player.danmaku")
        if enabled, let series = currentSeries, let episode = currentEpisode {
            loadDanmaku(seriesID: series.id, episodeID: episode.id)
        } else {
            danmakuTask?.cancel()
            danmakuTask = nil
            danmaku = []
            danmakuGeneration += 1
            danmakuRevision += 1
        }
        onDiagnostic?("弹幕开关：\(enabled ? "开启" : "关闭")")
    }

    public func applyPlaybackLab(_ config: PlaybackLabConfig) {
        labConfig = config.normalized()
        refreshPrewarmSettings()
    }

    public func refreshPrewarmSettings() {
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
        for loader in prefetchLoaders.values { loader.cancelPreload() }

        // Resource preparation and body caching are independent:
        // keep the current loader when only upcoming-resource prewarm is disabled.
        if !labConfig.prewarmEnabled {
            releasePrefetches()
        }
        if !labConfig.mediaPrefetchEnabled {
            activeLoader?.releasePreload()
            for loader in prefetchLoaders.values { loader.releasePreload() }
            activeCacheProgress = nil
            prewarmCacheProgress = [:]
            refreshPrewarmedByteCount()
        }

        guard currentEpisode != nil,
              avPlayer.timeControlStatus == .playing,
              avPlayer.rate > 0 else {
            prewarmStatus = (labConfig.prewarmEnabled || labConfig.mediaPrefetchEnabled)
                ? "参数已保存，等待稳定播放"
                : "资源预热与正文预取均已关闭"
            return
        }
        schedulePrewarm()
    }

    public func handleMemoryWarning() {
        onDiagnostic?("iOS 内存警告：取消预热并释放非当前集缓存")
        cancelPrewarmTask()
        releasePrefetches()
        activeLoader?.releasePreload()
        prewarmStatus = "系统内存紧张，已释放预热缓存"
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

    public func dismiss() {
        clearDoubleSpeedStateForDismissal()
        generation += 1
        saveProgress()
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
        danmakuTask?.cancel()
        releasePrefetches()
        clearObservers()
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        activeLoader?.invalidate()
        activeLoader = nil
        isPresented = false
        isLoading = false
        isPlaying = false
        currentEpisode = nil
        currentStreamIsHLS = nil
        currentSeries = nil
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
        prewarmCacheProgress = [:]
        prewarmedBytes = 0
    }

    private func loadEpisode(at index: Int, resumeAt: Double, saveCurrentProgress: Bool = true) async {
        guard episodeList.indices.contains(index), let series = currentSeries else { return }
        guard let client else {
            errorMessage = "SDK 未初始化，无法获取播放地址"
            onDiagnostic?(errorMessage ?? "SDK 未初始化")
            return
        }

        generation += 1
        let requestGeneration = generation
        cancelPrewarmTask()
        activeLoader?.cancelPreload()
        avPlayer.pause()
        isPlaying = false
        activeCacheProgress = nil
        currentStreamIsHLS = nil
        isLoading = true
        errorMessage = nil
        completionMessage = nil
        if saveCurrentProgress, currentEpisode != nil { saveProgress() }
        onDiagnostic?("播放请求开始：series=\(series.id)，episode=\(episodeList[index].number)")

        defer {
            if requestGeneration == generation { isLoading = false }
        }

        do {
            let episode = episodeList[index]
            let result: PlaybackResult
            if let cached = prefetchedResults.removeValue(forKey: index) {
                result = cached
            } else {
                result = try await client.resolvePlayback(episode.id)
            }
            guard requestGeneration == generation else { return }

            guard let stream = selectPreferredStream(result.playback.streams, preferredDefinition: preferredQuality) else {
                throw AppError("服务端没有返回 AVFoundation 可播放的 MP4 / HLS 流")
            }
            guard let url = URL(string: stream.url),
                  url.scheme == "https" || url.scheme == "http" else {
                throw AppError("播放地址格式无效")
            }

            let item: AVPlayerItem
            var newLoader: StreamLoader?
            if stream.hls {
                guard !result.playback.protected && !stream.protected else {
                    throw AppError("该 HLS 流带有额外内容保护，当前播放器无法安全处理")
                }
                item = AVPlayerItem(url: url)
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

                if let cached = prefetchLoaders[index], prefetchedStreamURLs[index] == stream.url {
                    newLoader = cached
                    prefetchLoaders[index] = nil
                    prefetchedStreamURLs[index] = nil
                } else {
                    prefetchLoaders[index]?.invalidate()
                    prefetchLoaders[index] = nil
                    prefetchedStreamURLs[index] = nil
                    newLoader = StreamLoader(sources: sources, key: key)
                }
                guard let loader = newLoader else { throw AppError("无法创建媒体加载器") }
                item = AVPlayerItem(asset: loader.makeAsset())
            }

            let oldLoader = activeLoader
            clearObservers()
            activeLoader = newLoader
            activeCacheProgress = prewarmCacheProgress.removeValue(forKey: episode.number)
            refreshPrewarmedByteCount()
            avPlayer.replaceCurrentItem(with: item)
            oldLoader?.invalidate()

            currentIndex = index
            currentEpisode = episode
            currentStreamIsHLS = stream.hls
            currentTitle = series.title
            currentDefinition = stream.definition.isEmpty ? "自动" : stream.definition
            availableDefinitions = Array(Set(result.playback.streams
                .filter { !$0.url.isEmpty && !$0.dash }
                .map { $0.definition }
                .filter { !$0.isEmpty }
            )).sorted {
                (Int($0.filter(\.isNumber)) ?? 0) > (Int($1.filter(\.isNumber)) ?? 0)
            }

            position = max(0, resumeAt)
            duration = 0
            lastProgressWriteSecond = -Double.infinity
            installObservers(for: item)
            try await waitUntilReadyToPlay(item, generation: requestGeneration)
            guard requestGeneration == generation else { return }

            if resumeAt > 0 {
                await avPlayer.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600))
            }
            guard requestGeneration == generation else { return }

            resumeAtSelectedSpeed()
            onDiagnostic?("播放资源就绪：类型=\(stream.hls ? "HLS" : "Range/MP4")，清晰度=\(currentDefinition)，加密=\(result.playback.protected || stream.protected)")
            saveProgress()
            loadDanmaku(seriesID: series.id, episodeID: episode.id)
            schedulePrewarm()
        } catch {
            guard requestGeneration == generation else { return }
            errorMessage = error.localizedDescription
            onDiagnostic?("播放失败：\(error.localizedDescription)")
        }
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
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw AppError("等待视频资源就绪超时")
    }

    private func resumeAtSelectedSpeed() {
        applyEffectiveSpeed(speed)
#if os(iOS)
        if #available(iOS 16.0, *) {
            avPlayer.play()
        } else {
            avPlayer.playImmediately(atRate: speed)
        }
#else
        avPlayer.playImmediately(atRate: speed)
#endif
    }

    private func installObservers(for item: AVPlayerItem) {
        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let seconds = time.seconds
                self.position = seconds.isFinite ? max(0, seconds) : 0
                let secondsDuration = item.duration.seconds
                self.duration = secondsDuration.isFinite ? max(0, secondsDuration) : 0
                self.isPlaying = self.avPlayer.timeControlStatus == .playing

                if self.position - self.lastProgressWriteSecond >= 8 {
                    self.saveProgress(at: self.position)
                }
            }
        }

        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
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
                guard let self else { return }
                self.isPlaying = player.timeControlStatus == .playing
                if player.timeControlStatus == .playing {
#if os(iOS)
                    if #available(iOS 16.0, *) {
                        // Only accept an actual external rate choice while normal speed
                        // is active. KVO may be queued during a temporary/locked 2x hold.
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
                    if self.prewarmTask == nil &&
                        (self.prewarmStatus.contains("等待") || self.prewarmStatus.contains("暂缓")) {
                        self.schedulePrewarm()
                    }
                } else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate ||
                            player.timeControlStatus == .paused {
                    self.cancelPrewarmTask()
                    self.activeLoader?.cancelPreload()
                    for loader in self.prefetchLoaders.values { loader.cancelPreload() }
                    self.prewarmStatus = "播放暂缓，已保留现有 RAM 缓存；恢复后继续"
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.nextEpisode() }
        }

        failureObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] note in
            let detail = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                self?.errorMessage = detail ?? "视频播放失败，请检查网络或更换清晰度"
                self?.onDiagnostic?("播放结束失败：\(detail ?? "未知错误")")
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

    private func loadDanmaku(seriesID: String, episodeID: String) {
        guard showDanmaku, let client else { return }
        danmakuTask?.cancel()
        danmaku = []
        danmakuGeneration += 1
        danmakuRevision += 1
        danmakuTask = Task { [weak self] in
            var cursor: String?
            var seen = Set<String>()

            for _ in 0..<100 {
                guard !Task.isCancelled else { return }
                do {
                    let page = try await client.listDanmaku(
                        seriesID,
                        episodeId: episodeID,
                        options: DanmakuOptions(cursor: cursor, pageSize: 200)
                    )
                    guard !Task.isCancelled else { return }
                    let fresh = page.items.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
                    if !fresh.isEmpty {
                        self?.danmaku.append(contentsOf: fresh)
                        self?.danmakuRevision += 1
                    }
                    if !page.hasMore || page.cursor.isEmpty || page.cursor == cursor { break }
                    cursor = page.cursor
                } catch {
                    self?.onDiagnostic?("弹幕加载失败：\(error.localizedDescription)")
                    break
                }
            }
            self?.onDiagnostic?("弹幕加载完成：\(self?.danmaku.count ?? 0) 条")
        }
    }

    private func cancelPrewarmTask() {
        // Invalidate the token before cancelling so an old task's defer cannot
        // clear the handle for a newer task scheduled for the same episode.
        prewarmTaskID = nil
        prewarmTask?.cancel()
        prewarmTask = nil
    }

    private func schedulePrewarm() {
        cancelPrewarmTask()

        let resourcePrewarmEnabled = labConfig.prewarmEnabled
        let bodyPrefetchEnabled = labConfig.mediaPrefetchEnabled
        guard resourcePrewarmEnabled || bodyPrefetchEnabled, currentEpisode != nil else {
            prewarmStatus = "资源预热与正文预取均已关闭"
            return
        }

        let depth = max(1, labConfig.resourceDepth)
        let sourceIndex = currentIndex
        let firstWanted = sourceIndex + 1
        let endWanted = min(episodeList.count, firstWanted + depth)

        if resourcePrewarmEnabled {
            for index in Array(prefetchLoaders.keys) where index < firstWanted || index >= endWanted {
                prefetchLoaders.removeValue(forKey: index)?.invalidate()
                prefetchedStreamURLs[index] = nil
                prefetchedResults[index] = nil
            }
            let retainedNumbers = Set(episodeList.indices
                .filter { $0 > currentIndex && $0 < endWanted }
                .map { episodeList[$0].number })
            prewarmEpisodes.removeAll { !retainedNumbers.contains($0) }
            prewarmCacheProgress = prewarmCacheProgress.filter { retainedNumbers.contains($0.key) }
        } else {
            releasePrefetches()
        }
        refreshPrewarmedByteCount()

        let hasUpcoming = firstWanted < episodeList.count
        prewarmStatus = resourcePrewarmEnabled
            ? (hasUpcoming ? "等待稳定播放" : "已经播放到最后一集")
            : "等待当前集 RAM 正文缓存"
        let requestGeneration = generation
        let runID = UUID()
        prewarmTaskID = runID

        // Every run owns a token. Every exit path releases only its own handle,
        // including when AVPlayer is still waiting for data or the task is cancelled.
        prewarmTask = Task { @MainActor in
            defer {
                if self.prewarmTaskID == runID {
                    self.prewarmTask = nil
                    self.prewarmTaskID = nil
                }
            }

            let playbackDeadline = Date().addingTimeInterval(30)
            while !Task.isCancelled,
                  requestGeneration == self.generation,
                  (self.avPlayer.timeControlStatus != .playing || self.avPlayer.rate <= 0) {
                guard Date() < playbackDeadline else {
                    self.prewarmStatus = "等待稳定播放超时；恢复播放后会自动重试"
                    self.onDiagnostic?("RAM 预热等待超时：播放器 30 秒内没有进入稳定播放")
                    return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled,
                  requestGeneration == self.generation,
                  self.prewarmTaskID == runID,
                  self.avPlayer.timeControlStatus == .playing,
                  self.avPlayer.rate > 0 else { return }

            let delay = UInt64(self.labConfig.delaySeconds) * 1_000_000_000
            if delay > 0 {
                self.prewarmStatus = "正在稳定播放；\(self.labConfig.delaySeconds) 秒后启动预热"
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled,
                  requestGeneration == self.generation,
                  self.prewarmTaskID == runID,
                  self.avPlayer.timeControlStatus == .playing,
                  self.avPlayer.rate > 0 else { return }
            self.onDiagnostic?("播放实验室 RAM 预取启动：预算 \(self.labConfig.ramLimitMiB) MiB，后续 \(self.labConfig.resourceDepth) 集，单集上限 \(self.labConfig.prefetchLimitMiB) MiB")

            let physicalMiB = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
            let effectiveBudgetMiB = min(
                self.labConfig.ramLimitMiB,
                max(32, physicalMiB / 32)
            )
            // Keep current and upcoming body allocations inside one RAM ceiling.
            let currentTargetMiB = min(
                effectiveBudgetMiB,
                max(8, min(self.labConfig.prefetchLimitMiB, effectiveBudgetMiB / 2))
            )
            let activeCachedBytes = self.activeCacheProgress?.cachedBytes ?? 0
            let activeCachedMiB = Int((activeCachedBytes + 1_048_575) / 1_048_576)
            let currentReservationMiB = max(currentTargetMiB, activeCachedMiB)
            let upcomingCount = resourcePrewarmEnabled
                ? max(1, min(depth, max(0, self.episodeList.count - sourceIndex - 1)))
                : 0
            let upcomingBudgetMiB = resourcePrewarmEnabled
                ? max(0, effectiveBudgetMiB - currentReservationMiB)
                : 0
            let perUpcomingMiB = upcomingCount > 0
                ? min(self.labConfig.prefetchLimitMiB, max(0, upcomingBudgetMiB / upcomingCount))
                : 0

            if resourcePrewarmEnabled {
                guard let client = self.client else {
                    self.prewarmStatus = "SDK 未初始化，无法准备后续资源"
                    return
                }

                if hasUpcoming {
                    self.prewarmStatus = bodyPrefetchEnabled
                        ? "准备后续资源与 RAM 正文；总预算 \(effectiveBudgetMiB) MiB"
                        : "只准备后续播放资源；媒体正文预取已关闭"

                    for nextIndex in firstWanted..<endWanted {
                        guard !Task.isCancelled,
                              requestGeneration == self.generation,
                              self.avPlayer.rate > 0 else { break }

                        let episode = self.episodeList[nextIndex]
                        let episodeNumber = episode.number
                        do {
                            let result: PlaybackResult
                            if let cached = self.prefetchedResults[nextIndex] {
                                result = cached
                            } else {
                                result = try await client.resolvePlayback(episode.id)
                                guard !Task.isCancelled, requestGeneration == self.generation else { break }
                                self.prefetchedResults[nextIndex] = result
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
                            if loader == nil || self.prefetchedStreamURLs[nextIndex] != stream.url {
                                loader?.invalidate()
                                loader = StreamLoader(sources: sources, key: key)
                                self.prefetchLoaders[nextIndex] = loader
                                self.prefetchedStreamURLs[nextIndex] = stream.url
                            }
                            guard let loader else { throw AppError("无法创建下一集媒体缓存") }

                            if !bodyPrefetchEnabled {
                                // Prepare file length / CENC layout without downloading the body.
                                let resourceResult: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
                                    loader.preload(64 * 1024, completion: { result in continuation.resume(returning: result) })
                                }
                                guard !Task.isCancelled, requestGeneration == self.generation else { break }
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

                            let targetBytes = Int64(perUpcomingMiB) * 1024 * 1024
                            let preloadResult: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
                                loader.preload(
                                    targetBytes,
                                    onProgress: { [weak self] progress in
                                        Task { @MainActor [weak self] in
                                            guard let self, requestGeneration == self.generation else { return }
                                            self.prewarmCacheProgress[episodeNumber] = progress
                                            self.refreshPrewarmedByteCount()
                                        }
                                    },
                                    completion: { result in continuation.resume(returning: result) }
                                )
                            }
                            guard !Task.isCancelled, requestGeneration == self.generation else { break }

                            switch preloadResult {
                            case .success(let progress):
                                self.prewarmCacheProgress[episodeNumber] = progress
                                if !self.prewarmEpisodes.contains(episodeNumber) {
                                    self.prewarmEpisodes.append(episodeNumber)
                                }
                                let cacheDescription = progress.isComplete
                                    ? "整集 \(Self.mib(progress.totalBytes)) MiB 已在 RAM"
                                    : "\(Self.mib(progress.cachedBytes)) / \(Self.mib(progress.totalBytes)) MiB"
                                self.onDiagnostic?("第 \(episodeNumber) 集预热完成：\(cacheDescription)，目标 \(perUpcomingMiB) MiB")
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

            guard !Task.isCancelled, requestGeneration == self.generation else { return }

            if bodyPrefetchEnabled, let loader = self.activeLoader, self.avPlayer.rate > 0 {
                // Fill the active episode using all budget not held by upcoming bodies.
                let retainedUpcomingBytes = self.prewarmCacheProgress.values.reduce(Int64(0)) {
                    $0 + $1.cachedBytes
                }
                let totalBudgetBytes = Int64(effectiveBudgetMiB) * 1024 * 1024
                let activeTargetBytes = max(0, totalBudgetBytes - retainedUpcomingBytes)
                let activeResult: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
                    loader.preload(
                        activeTargetBytes,
                        onProgress: { [weak self] progress in
                            Task { @MainActor [weak self] in
                                guard let self, requestGeneration == self.generation else { return }
                                self.activeCacheProgress = progress
                                self.refreshPrewarmedByteCount()
                            }
                        },
                        completion: { result in continuation.resume(returning: result) }
                    )
                }
                guard !Task.isCancelled, requestGeneration == self.generation else { return }
                switch activeResult {
                case .success(let progress):
                    self.activeCacheProgress = progress
                    self.onDiagnostic?("当前集 RAM 正文缓存：\(Self.mib(progress.cachedBytes)) / \(Self.mib(progress.totalBytes)) MiB")
                case .failure(let error):
                    if !(error is CancellationError) {
                        self.onDiagnostic?("当前集后台 RAM 续缓存失败：\(error.localizedDescription)")
                    }
                }
            }

            self.refreshPrewarmedByteCount()
            if resourcePrewarmEnabled {
                self.prewarmStatus = self.prewarmEpisodes.isEmpty
                    ? "没有可预热的后续集"
                    : (bodyPrefetchEnabled
                        ? "已准备 \(self.prewarmEpisodes.count) 集；正文缓存按实际字节统计"
                        : "已准备 \(self.prewarmEpisodes.count) 集资源；正文预取已关闭")
            } else {
                self.prewarmStatus = bodyPrefetchEnabled
                    ? "当前集 RAM 正文缓存已更新"
                    : "资源预热与正文预取均已关闭"
            }
        }
    }

    private static func mib(_ bytes: Int64) -> String {
        String(format: "%.1f", Double(max(0, bytes)) / 1_048_576)
    }

    private func refreshPrewarmedByteCount() {
        let headerBytes: Int64 = 64 * 1024
        let activeBytes = max(0, (activeCacheProgress?.cachedBytes ?? 0) - headerBytes)
        let upcomingBytes = prewarmCacheProgress.values.reduce(Int64(0)) {
            $0 + max(0, $1.cachedBytes - headerBytes)
        }
        prewarmedBytes = activeBytes + upcomingBytes
    }

    private func releasePrefetches() {
        for loader in prefetchLoaders.values { loader.invalidate() }
        prefetchLoaders.removeAll()
        prefetchedResults.removeAll()
        prefetchedStreamURLs.removeAll()
        prewarmEpisodes = []
        prewarmCacheProgress = [:]
        activeCacheProgress = nil
        prewarmedBytes = 0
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
