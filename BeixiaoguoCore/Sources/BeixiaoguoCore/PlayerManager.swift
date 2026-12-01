import AVFoundation
import Combine
import Foundation
import Openhongguo

@MainActor
public final class PlayerManager: ObservableObject {
    @Published public private(set) var isPresented = false
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var currentTitle = ""
    @Published public private(set) var currentEpisode: Episode?
    @Published public private(set) var currentIndex = 0
    @Published public private(set) var availableDefinitions: [String] = []
    @Published public private(set) var currentDefinition = ""
    @Published public private(set) var completionMessage: String?
    @Published public private(set) var position: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var isPlaying = false
    @Published public private(set) var danmaku: [Danmaku] = []
    @Published public private(set) var showDanmaku = UserDefaults.standard.object(forKey: "beixiaoguo.player.danmaku") as? Bool ?? true
    @Published public private(set) var prewarmStatus = "待命"
    @Published public private(set) var prewarmEpisodes: [Int] = []
    @Published public private(set) var prewarmedBytes: Int64 = 0
    @Published public var speed: Float = 1.0 {
        didSet { if avPlayer.rate > 0 { avPlayer.rate = speed } }
    }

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
    private var preferredQuality: String?
    private var statusObservation: NSKeyValueObservation?
    private var playerStatusObservation: NSKeyValueObservation?
    private var generation = 0
    private var danmakuTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var prefetchLoaders: [Int: StreamLoader] = [:]
    private var prefetchedResults: [Int: PlaybackResult] = [:]
    private var prefetchedStreamURLs: [Int: String] = [:]
    private var labConfig = PlaybackLabConfig.preset(.balanced)
    private let baseHeaderBytes = 64 * 1024

    init(client: OpenhongguoClient?) {
        self.client = client
        avPlayer.automaticallyWaitsToMinimizeStalling = true
    }

    public var position: Double {
        let seconds = avPlayer.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }

    public var duration: Double {
        let seconds = avPlayer.currentItem?.duration.seconds ?? 0
        return seconds.isFinite ? max(0, seconds) : 0
    }

    public func play(series: Series, episodes: [Episode], at index: Int, resumeAt: Double = 0) async {
        guard episodes.indices.contains(index), episodes[index].playable else {
            errorMessage = "这一集暂时不可播放"
            return
        }
        currentSeries = series
        episodeList = episodes
        isPresented = true
        completionMessage = nil
        await loadEpisode(at: index, resumeAt: resumeAt)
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

    public func applyPlaybackLab(_ config: PlaybackLabConfig) {
        labConfig = config.normalized()
        refreshPrewarmSettings()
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
        }
        onDiagnostic?("弹幕开关：\(enabled ? "开启" : "关闭")")
    }

    public func refreshPrewarmSettings() {
        prewarmTask?.cancel()
        prewarmTask = nil
        releasePrefetches()
        guard labConfig.prewarmEnabled else { prewarmStatus = "自动预热已关闭"; return }
        guard currentEpisode != nil, avPlayer.rate > 0 else {
            prewarmStatus = "参数已保存，等待播放稳定"
            return
        }
        schedulePrewarm()
    }

    public func handleMemoryWarning() {
        onDiagnostic?("收到 iOS 内存警告：暂停预热并释放非当前集缓存")
        prewarmTask?.cancel()
        prewarmTask = nil
        releasePrefetches()
        activeLoader?.releasePreload()
        prewarmStatus = "系统内存紧张，已释放预热缓存"
    }

    public func saveProgress() {
        guard let series = currentSeries, let episode = currentEpisode else { return }
        onProgress?(ProgressSnapshot(
            seriesID: series.id, title: series.title, coverURL: series.coverUrl,
            episodeID: episode.id, episodeNumber: episode.number,
            position: position, duration: duration
        ))
    }

    public func dismiss() {
        generation += 1
        saveProgress()
        prewarmTask?.cancel()
        danmakuTask?.cancel()
        releasePrefetches()
        clearObservers()
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        activeLoader?.invalidate()
        activeLoader = nil
        isPresented = false
        isLoading = false
        currentEpisode = nil
        currentSeries = nil
        episodeList = []
        danmaku = []
        position = 0
        duration = 0
        isPlaying = false
    }

    private func loadEpisode(at index: Int, resumeAt: Double) async {
        guard episodeList.indices.contains(index), let series = currentSeries else { return }
        guard let client else {
            errorMessage = "SDK 未初始化，无法获取播放地址"
            return
        }
        generation += 1
        let requestGeneration = generation
        prewarmTask?.cancel()
        isLoading = true
        errorMessage = nil
        completionMessage = nil
        if currentEpisode != nil { saveProgress() }
        onDiagnostic?("播放请求：\(series.id)，第 \(episodeList[index].number) 集")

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
                        if let error = result.contentKeyError { throw error }
                        throw AppError("SDK 未能提供此加密分集的内容密钥")
                    }
                    key = try decodeHexKey(contentKey.key)
                }
                var sources = [url]
                if let backup = URL(string: stream.backupUrl),
                   (backup.scheme == "https" || backup.scheme == "http"), backup != url {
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
                guard let loader = newLoader else { throw AppError("预热资源无法复用") }
                item = AVPlayerItem(asset: loader.makeAsset())
            }

            let oldLoader = activeLoader
            clearObservers()
            activeLoader = newLoader
            avPlayer.replaceCurrentItem(with: item)
            oldLoader?.invalidate()

            currentIndex = index
            currentEpisode = episode
            currentTitle = series.title
            currentDefinition = stream.definition.isEmpty ? "自动" : stream.definition
            availableDefinitions = Array(Set(result.playback.streams
                .filter { !$0.url.isEmpty && !$0.dash }
                .map { $0.definition }
                .filter { !$0.isEmpty }
            )).sorted {
                (Int($0.filter(\.isNumber)) ?? 0) > (Int($1.filter(\.isNumber)) ?? 0)
            }

            installObservers(for: item)
            position = max(0, resumeAt)
            duration = 0
            if resumeAt > 0 {
                await avPlayer.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600))
            }
            guard requestGeneration == generation else { return }
            avPlayer.playImmediately(atRate: speed)
            onDiagnostic?("播放资源就绪：\(stream.hls ? "HLS" : "Range/MP4")，清晰度=\(currentDefinition)，加密=\(result.playback.protected || stream.protected)")
            saveProgress()
            loadDanmaku(seriesID: series.id, episodeID: episode.id)
            schedulePrewarm()
        } catch {
            guard requestGeneration == generation else { return }
            errorMessage = error.localizedDescription
            onDiagnostic?("播放失败：\(error.localizedDescription)")
        }
        if requestGeneration == generation { isLoading = false }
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
                let length = item.duration.seconds
                self.duration = length.isFinite ? max(0, length) : 0
                self.isPlaying = self.avPlayer.rate > 0
                self.saveProgress(at: seconds)
            }
        }

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch item.status {
                case .readyToPlay: self.onDiagnostic?("AVPlayerItem：readyToPlay")
                case .failed:
                    let message = item.error?.localizedDescription ?? "AVPlayerItem 加载失败"
                    self.errorMessage = message
                    self.onDiagnostic?("AVPlayerItem 失败：\(message)")
                case .unknown: self.onDiagnostic?("AVPlayerItem：unknown")
                @unknown default: self.onDiagnostic?("AVPlayerItem：未知状态")
                }
            }
        }

        playerStatusObservation = avPlayer.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlaying = player.timeControlStatus == .playing
                if self.isPlaying && (self.prewarmStatus == "等待播放开始" || self.prewarmStatus == "参数已保存，等待播放稳定") {
                    self.schedulePrewarm()
                } else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                    self.prewarmTask?.cancel()
                    self.prewarmStatus = "播放缓冲，暂缓预热"
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.nextEpisode() }
        }

        failureObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] note in
            let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                self?.errorMessage = message ?? "视频播放失败，请检查网络或更换清晰度"
                self?.onDiagnostic?("播放结束失败：\(message ?? "未知错误")")
            }
        }
    }

    private func saveProgress(at seconds: Double) {
        guard let series = currentSeries, let episode = currentEpisode else { return }
        onProgress?(ProgressSnapshot(
            seriesID: series.id, title: series.title, coverURL: series.coverUrl,
            episodeID: episode.id, episodeNumber: episode.number,
            position: seconds.isFinite ? max(0, seconds) : 0, duration: duration
        ))
    }

    private func loadDanmaku(seriesID: String, episodeID: String) {
        guard showDanmaku, let client else { return }
        danmakuTask?.cancel()
        danmaku = []
        danmakuTask = Task { [weak self] in
            var cursor: String?
            var seen = Set<String>()
            for _ in 0..<100 {
                guard !Task.isCancelled else { return }
                do {
                    let page = try await client.listDanmaku(seriesID, episodeId: episodeID, options: DanmakuOptions(cursor: cursor))
                    guard !Task.isCancelled else { return }
                    let fresh = page.items.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
                    self?.danmaku.append(contentsOf: fresh)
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

    private func schedulePrewarm() {
        prewarmTask?.cancel()
        guard labConfig.prewarmEnabled, currentEpisode != nil else { prewarmStatus = "自动预热已关闭"; return }
        prewarmStatus = "等待播放开始"
        prewarmTask = Task { [weak self] in
            guard let self else { return }
            let wait = UInt64(self.labConfig.delaySeconds) * 1_000_000_000
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            guard !Task.isCancelled, self.avPlayer.rate > 0, let client = self.client else { return }
            let start = self.currentIndex
            let requestGeneration = self.generation
            let depth = self.labConfig.resourceDepth
            let physicalCap = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 25))
            let budget = min(self.labConfig.ramLimitMiB, max(32, physicalCap))
            let perEpisode = min(self.labConfig.prefetchLimitMiB, max(8, budget / max(1, depth)))
            self.prewarmStatus = "正在准备后续剧集…"
            for next in (start + 1)..<min(self.episodeList.count, start + 1 + depth) {
                guard !Task.isCancelled, requestGeneration == self.generation, self.avPlayer.rate > 0 else { break }
                let episode = self.episodeList[next]
                do {
                    let result = try await client.resolvePlayback(episode.id)
                    guard !Task.isCancelled, requestGeneration == self.generation else { break }
                    self.prefetchedResults[next] = result
                    if let stream = selectPreferredStream(result.playback.streams, preferredDefinition: self.preferredQuality),
                       !stream.hls, let url = URL(string: stream.url) {
                        var key: [UInt8]?
                        if result.playback.protected || stream.protected {
                            guard let contentKey = result.contentKey else { throw AppError("预热集缺少内容密钥") }
                            key = try decodeHexKey(contentKey.key)
                        }
                        var sources = [url]
                        if let backup = URL(string: stream.backupUrl), (backup.scheme == "https" || backup.scheme == "http"), backup != url {
                            sources.append(backup)
                        }
                        let loader = StreamLoader(sources: sources, key: key)
                        self.prefetchLoaders[next] = loader
                        self.prefetchedStreamURLs[next] = stream.url
                        let bytes = Int64(perEpisode) * 1024 * 1024
                        let loaded: Int = await withCheckedContinuation { continuation in
                            loader.preload(bytes) { value in continuation.resume(returning: value) }
                        }
                        self.prewarmedBytes += Int64(max(0, loaded - 64 * 1024))
                    }
                    self.prewarmEpisodes.append(episode.number)
                    self.onDiagnostic?("预热资源就绪：第 \(episode.number) 集")
                } catch {
                    self.onDiagnostic?("第 \(episode.number) 集预热失败：\(error.localizedDescription)")
                }
            }
            self.prewarmStatus = self.prewarmEpisodes.isEmpty ? "本轮无可预热集" : "预热完成"
        }
    }

    private func releasePrefetches() {
        for loader in prefetchLoaders.values { loader.invalidate() }
        prefetchLoaders.removeAll()
        prefetchedResults.removeAll()
        prefetchedStreamURLs.removeAll()
        prewarmEpisodes = []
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
    }
}    private func clearObservers() {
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
        statusObservation = nil
        playerStatusObservation = nil
    }
}
