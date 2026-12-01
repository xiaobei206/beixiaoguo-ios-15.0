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
    @Published public var speed: Float = 1.0 {
        didSet { if avPlayer.rate > 0 { avPlayer.rate = speed } }
    }

    public let avPlayer = AVPlayer()
    public var onProgress: ((ProgressSnapshot) -> Void)?

    private let client: OpenhongguoClient?
    private var currentSeries: Series?
    private var episodeList: [Episode] = []
    private var activeLoader: StreamLoader?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var preferredQuality: String?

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

    public func saveProgress() {
        guard let series = currentSeries, let episode = currentEpisode else { return }
        onProgress?(ProgressSnapshot(
            seriesID: series.id, title: series.title, coverURL: series.coverUrl,
            episodeID: episode.id, episodeNumber: episode.number,
            position: position, duration: duration
        ))
    }

    public func dismiss() {
        saveProgress()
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
    }

    private func loadEpisode(at index: Int, resumeAt: Double) async {
        guard episodeList.indices.contains(index), let series = currentSeries else { return }
        guard let client else {
            errorMessage = "SDK 未初始化，无法获取播放地址"
            return
        }
        isLoading = true
        errorMessage = nil
        completionMessage = nil
        if currentEpisode != nil { saveProgress() }

        do {
            let episode = episodeList[index]
            let result = try await client.resolvePlayback(episode.id)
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
                let loader = StreamLoader(sources: sources, key: key)
                newLoader = loader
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
            if resumeAt > 0 {
                await avPlayer.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600))
            }
            avPlayer.playImmediately(atRate: speed)
            saveProgress()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func installObservers(for item: AVPlayerItem) {
        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 8, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.saveProgress(at: seconds)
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
}
