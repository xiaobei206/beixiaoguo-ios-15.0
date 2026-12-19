import AVFoundation
import CENC
import BeixiaoguoPlaybackCore
import Foundation
import UniformTypeIdentifiers

/// A truthful snapshot of the media bytes currently retained by a StreamLoader.
public struct StreamCacheProgress: Equatable, Sendable {
    public let cachedBytes: Int64
    public let totalBytes: Int64
    public let targetBytes: Int64

    public init(cachedBytes: Int64, totalBytes: Int64, targetBytes: Int64) {
        self.cachedBytes = max(0, cachedBytes)
        self.totalBytes = max(0, totalBytes)
        self.targetBytes = max(0, min(targetBytes, totalBytes))
    }

    public var isComplete: Bool {
        totalBytes > 0 && cachedBytes >= totalBytes
    }

    public var fraction: Double {
        let effectiveTarget = totalBytes > 0 ? min(targetBytes, totalBytes) : targetBytes
        let denominator = max(Int64(1), effectiveTarget)
        return min(1, Double(cachedBytes) / Double(denominator))
    }
}

/// Heuristic classification of consecutive AVFoundation byte-range requests.
/// Discontinuous offsets describe access patterns only; they do not prove a decoder mode.
enum StreamRangeRequestTransition: Equatable {
    case nearContiguous
    case forwardGap
    case backwardOrOverlap

    static func classify(delta: Int64, tolerance: Int64 = 128 * 1024) -> Self {
        if delta > tolerance { return .forwardGap }
        if delta < -tolerance { return .backwardOrOverlap }
        return .nearContiguous
    }
}

/// StreamLoader plays one episode's file on the CDN through AVFoundation.
/// The asset it makes has a URL of its own scheme, so AVFoundation asks the
/// loader for each byte range it wants; the loader downloads the range and
/// decrypts it in place as it streams, so playback starts at once and can
/// seek anywhere.
///
/// Its state belongs to its queue, where AVFoundation and URLSession call
/// it. Call `invalidate` when done with it: URLSession holds its delegate
/// until then.
public final class StreamLoader: NSObject, MP4ByteSource, @unchecked Sendable {
    static let scheme = "beixiaoguo-stream"

    /// The URL the asset plays.
    public let url: URL
    /// What tells this loader's file from others, in its URLs.
    let id = UUID().uuidString
    let sources: [URL]
    let key: [UInt8]?
    let queue = DispatchQueue(label: "beixiaoguo.stream")
    private var session: URLSession!
    private let fetchPool: RangeFetchPool
    private let ownsFetchPool: Bool

    // On the queue.
    private var file: (size: Int64, layout: Layout?)?
    private var failure: Error?
    private var preparing = false
    private var prepareTask: Task<Void, Never>?
    private var waiting: [Waiter] = []
    private var transfers: [Int: Transfer] = [:] // by task identifier
    private var good = 0 // the source that answered
    private var invalidated = false
    /// The file from its first byte, decrypted, as far as it has been read
    /// ahead: the head read to learn the file, and what `preload` adds.
    private var prefix = Data()
    private var preloading = false
    private var preloadTask: Task<Void, Never>?
    private var preloadGeneration = 0
    private var preloadCompletion: ((Result<StreamCacheProgress, Error>) -> Void)?
    private var preloadProgressHandler: ((StreamCacheProgress) -> Void)?

    private struct RangeDiagnosticsWindow {
        var requestCount = 0
        var requestedBytes: Int64 = 0
        var nearContiguousCount = 0
        var forwardGapCount = 0
        var backwardOrOverlapCount = 0
        var prefixDeliveredBytes: Int64 = 0
        var networkDeliveredBytes: Int64 = 0
        var samples: [String] = []
    }

    private let rangeDiagnosticsLock = NSLock()
    private var rangeDiagnosticsEnabled = false
    private var rangeDiagnosticsWindow = RangeDiagnosticsWindow()
    private var previousRequestedRangeEnd: Int64?
    private var lastRangeWindowWasIdle = false
    private var rangeDiagnosticsTimer: DispatchSourceTimer?
    private var rangeDiagnosticsHandler: (@Sendable (String) -> Void)?

    /// What waits for the file to be learned; `soft` for a read ahead,
    /// whose failure doesn't stop the episode trying again as it plays.
    private struct Waiter {
        let soft: Bool
        let then: (Result<Int64, Error>) -> Void
    }

    /// A range a sink wants, on its way from the CDN.
    private final class Transfer {
        let request: RangeSink
        let task: URLSessionDataTask
        let source: Int
        var next: Int64 // where the next byte that arrives belongs
        let end: Int64 // past the last byte wanted
        var skip: Int64 = 0 // bytes to drop from a CDN that sent the whole file
        var exactResponseLength = false
        let tries: Int // downloads of this range that broke off before

        init(request: RangeSink, task: URLSessionDataTask, source: Int, start: Int64, end: Int64,
             tries: Int) {
            self.request = request
            self.task = task
            self.source = source
            next = start
            self.end = end
            self.tries = tries
        }
    }

    /// Makes the file at `sources` (a CDN URL and its backup) playable;
    /// `key` decrypts it, and is nil for a clear file.
    public convenience init(sources: [URL], key: [UInt8]?) {
        self.init(sources: sources, key: key, configuration: .default, useSharedFetchPool: true)
    }

    init(
        sources: [URL],
        key: [UInt8]?,
        configuration config: URLSessionConfiguration,
        useSharedFetchPool: Bool = false
    ) {
        self.sources = sources
        self.key = key
        url = URL(string: "\(Self.scheme)://episode/\(id).mp4")!
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.httpMaximumConnectionsPerHost = 6
        if useSharedFetchPool {
            self.fetchPool = .shared
            self.ownsFetchPool = false
        } else {
            self.fetchPool = RangeFetchPool(configuration: config)
            self.ownsFetchPool = true
        }
        super.init()
        let delegateQueue = OperationQueue()
        delegateQueue.underlyingQueue = queue
        delegateQueue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }

    /// The asset to play. The asset holds the loader weakly: keep the
    /// loader while the asset plays.
    public func makeAsset() -> AVURLAsset {
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    /// Returns the byte length of the source after its first range has been inspected.
    /// The file metadata and any CENC sample layout remain in memory.
    public func byteCount() async throws -> Int64 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
            size { result in continuation.resume(with: result) }
        }
    }

    /// Reads an exact file range after StreamLoader has applied its existing
    /// CENC decryption. The returned bytes are held only in RAM; this API does
    /// not materialize or cache the media body on disk.
    public func read(offset: Int64, length: Int) async throws -> Data {
        guard offset >= 0, length >= 0,
              let count = Int64(exactly: length),
              offset <= Int64.max - count else {
            throw MP4ByteSourceError.invalidRange
        }
        guard length > 0 else { return Data() }

        let sink = MemoryRangeReadSink(expectedLength: length)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                sink.install(continuation)
                queue.async { [self] in
                    guard !sink.isCancelled else { return }
                    withFile { [self] result in
                        guard !sink.isCancelled else { return }
                        switch result {
                        case .failure(let error):
                            sink.finish(error)
                        case .success(let totalSize):
                            let end = offset + count
                            guard offset <= totalSize, end <= totalSize else {
                                sink.finish(MP4ByteSourceError.rangeOutOfBounds)
                                return
                            }
                            recordRangeRequest(requestedOffset: offset, currentOffset: offset, end: end)
                            read(sink, from: offset, to: end)
                        }
                    }
                }
            }
        } onCancel: { [weak self] in
            sink.cancel()
            self?.queue.async { [weak self] in self?.cancel(sink) }
        }
    }

    /// Enables one-second telemetry for the active playback loader. It does not alter playback.
    func setPlaybackRangeDiagnostics(
        enabled: Bool,
        onEvent: (@Sendable (String) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopRangeDiagnosticsTimer()
            self.rangeDiagnosticsHandler = enabled && !self.invalidated ? onEvent : nil
            self.rangeDiagnosticsLock.lock()
            self.rangeDiagnosticsEnabled = enabled && !self.invalidated
            self.rangeDiagnosticsWindow = RangeDiagnosticsWindow()
            self.previousRequestedRangeEnd = nil
            self.lastRangeWindowWasIdle = false
            self.rangeDiagnosticsLock.unlock()
            guard enabled, !self.invalidated else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 1, repeating: .seconds(1), leeway: .milliseconds(150))
            timer.setEventHandler { [weak self] in self?.emitRangeDiagnosticsWindow() }
            self.rangeDiagnosticsTimer = timer
            timer.resume()
        }
    }

    private func stopRangeDiagnosticsTimer() {
        rangeDiagnosticsTimer?.setEventHandler {}
        rangeDiagnosticsTimer?.cancel()
        rangeDiagnosticsTimer = nil
    }

    private func recordRangeRequest(requestedOffset: Int64, currentOffset: Int64, end: Int64) {
        rangeDiagnosticsLock.lock()
        defer { rangeDiagnosticsLock.unlock() }
        guard rangeDiagnosticsEnabled else { return }
        let length = max(0, end - requestedOffset)
        rangeDiagnosticsWindow.requestCount += 1
        rangeDiagnosticsWindow.requestedBytes += length
        if let previousEnd = previousRequestedRangeEnd {
            switch StreamRangeRequestTransition.classify(delta: requestedOffset - previousEnd) {
            case .nearContiguous: rangeDiagnosticsWindow.nearContiguousCount += 1
            case .forwardGap: rangeDiagnosticsWindow.forwardGapCount += 1
            case .backwardOrOverlap: rangeDiagnosticsWindow.backwardOrOverlapCount += 1
            }
        }
        previousRequestedRangeEnd = end
        if rangeDiagnosticsWindow.samples.count < 6 {
            rangeDiagnosticsWindow.samples.append("offset=\(requestedOffset),current=\(currentOffset),length=\(length)")
        }
    }

    private func recordRangeDelivery(bytes: Int64, fromPrefix: Bool) {
        guard bytes > 0 else { return }
        rangeDiagnosticsLock.lock()
        defer { rangeDiagnosticsLock.unlock() }
        guard rangeDiagnosticsEnabled else { return }
        if fromPrefix { rangeDiagnosticsWindow.prefixDeliveredBytes += bytes }
        else { rangeDiagnosticsWindow.networkDeliveredBytes += bytes }
    }

    private func emitRangeDiagnosticsWindow() {
        rangeDiagnosticsLock.lock()
        let enabled = rangeDiagnosticsEnabled
        let snapshot = rangeDiagnosticsWindow
        rangeDiagnosticsWindow = RangeDiagnosticsWindow()
        let deliveredBytes = snapshot.prefixDeliveredBytes + snapshot.networkDeliveredBytes
        let isIdle = snapshot.requestCount == 0 && deliveredBytes == 0
        let suppressRepeatedIdle = isIdle && lastRangeWindowWasIdle
        lastRangeWindowWasIdle = isIdle
        rangeDiagnosticsLock.unlock()
        guard !suppressRepeatedIdle else { return }
        guard enabled, let handler = rangeDiagnosticsHandler else { return }
        let prefixHit = deliveredBytes > 0
            ? "\(Int((Double(snapshot.prefixDeliveredBytes) / Double(deliveredBytes) * 100).rounded()))%"
            : "UNKNOWN"
        let discontinuous = snapshot.forwardGapCount + snapshot.backwardOrOverlapCount
        let pattern: String
        if snapshot.requestCount == 0 { pattern = "no-request" }
        else if snapshot.requestCount < 2 { pattern = "insufficient-samples" }
        else if discontinuous > snapshot.nearContiguousCount { pattern = "discontinuous-dominant" }
        else if discontinuous == 0 { pattern = "near-contiguous-dominant" }
        else { pattern = "mixed" }
        let samples = snapshot.samples.isEmpty ? "-" : snapshot.samples.joined(separator: ";")
        handler(
            "STREAM_RANGE window=1s requests=\(snapshot.requestCount) requestedBytes=\(snapshot.requestedBytes) " +
            "pattern=\(pattern) nearContiguous=\(snapshot.nearContiguousCount) " +
            "forwardGaps=\(snapshot.forwardGapCount) backwardOrOverlap=\(snapshot.backwardOrOverlapCount) " +
            "prefixDeliveredBytes=\(snapshot.prefixDeliveredBytes) networkDeliveredBytes=\(snapshot.networkDeliveredBytes) " +
            "prefixHit=\(prefixHit) ranges=[\(samples)]"
        )
    }

    /// Stops every download and lets the loader go.
    public func invalidate() {
        queue.async { [self] in
            stopRangeDiagnosticsTimer()
            rangeDiagnosticsLock.lock()
            rangeDiagnosticsEnabled = false
            rangeDiagnosticsWindow = RangeDiagnosticsWindow()
            previousRequestedRangeEnd = nil
            lastRangeWindowWasIdle = false
            rangeDiagnosticsLock.unlock()
            rangeDiagnosticsHandler = nil
            invalidated = true
            prepareTask?.cancel()
            prepareTask = nil
            preparing = false
            let pendingWaiters = waiting
            waiting = []
            for waiter in pendingWaiters { waiter.then(.failure(CancellationError())) }
            preloadGeneration += 1
            preloadTask?.cancel()
            preloadTask = nil
            preloading = false
            let completion = preloadCompletion
            preloadCompletion = nil
            preloadProgressHandler = nil
            completion?(.failure(CancellationError()))
            let activeTransfers = Array(transfers.values)
            transfers = [:]
            for transfer in activeTransfers {
                transfer.task.cancel()
                transfer.request.finish(CancellationError())
            }
            prefix = Data()
            session.invalidateAndCancel()
            if ownsFetchPool {
                fetchPool.invalidate()
            }
        }
    }

    // MARK: - Learning the file

    /// Calls `then` on the queue with the file's size, once it is known.
    private func withFile(soft: Bool = false, _ then: @escaping (Result<Int64, Error>) -> Void) {
        if let file {
            then(.success(file.size))
        } else if let failure {
            then(.failure(failure))
        } else {
            waiting.append(Waiter(soft: soft, then: then))
            prepare()
        }
    }

    /// Learns the file's size and, for an encrypted one, its layout, then
    /// serves what waited for them.
    private func prepare() {
        guard !preparing else { return }
        preparing = true
        let sources = sources, key = key
        prepareTask = Task {
            var outcome: Result<(Int64, Layout?, Int, [UInt8]), Error> = .failure(AppError("没有视频地址"))
            for (i, source) in sources.enumerated() {
                do {
                    try Task.checkCancellation()
                    let (head, total) = try await fetch(source, 0, (64 << 10) - 1)
                    var layout: Layout?
                    if let key {
                        layout = try await Layout.open(total: total, key: key) { [self] off, n in
                            if off + n <= Int64(head.count) {
                                return Array(head[Int(off)..<Int(off + n)])
                            }
                            return try await fetch(source, off, off + n - 1).0
                        }
                    }
                    outcome = .success((total, layout, i, head))
                    break
                } catch {
                    outcome = .failure(error)
                    if error is CancellationError { break }
                    debugLog("stream: \(source.host ?? ""): \(error)")
                }
            }
            queue.async { [self, outcome] in
                preparing = false
                prepareTask = nil
                guard !invalidated else { return }
                let ws = waiting
                waiting = []
                switch outcome {
                case .success(let (size, layout, i, head)):
                    file = (size, layout)
                    good = i
                    var clear = Data(head)
                    layout?.decrypt(&clear, at: 0)
                    if prefix.isEmpty {
                        prefix = clear
                    }
                    for w in ws {
                        w.then(.success(size))
                    }
                case .failure(let error):
                    // A read ahead that failed leaves the episode to try
                    // again as it plays.
                    if ws.contains(where: { !$0.soft }) {
                        failure = error
                    }
                    for w in ws {
                        w.then(.failure(error))
                    }
                }
            }
        }
    }

    // MARK: - Reading ahead

    /// Reads ahead in bounded chunks, decrypting at the original file offset.
    /// A small file is cached in full whenever it fits the requested RAM budget.
    public func preload(
        _ bytes: Int64,
        onProgress: ((StreamCacheProgress) -> Void)? = nil,
        completion: ((Result<StreamCacheProgress, Error>) -> Void)? = nil
    ) {
        queue.async { [self] in
            guard !invalidated else {
                completion?(.failure(CancellationError()))
                return
            }
            guard !preloading else {
                completion?(.failure(AppError("此媒体资源正在预缓存")))
                return
            }
            preloading = true
            let generation = preloadGeneration
            preloadCompletion = completion
            preloadProgressHandler = onProgress

            // Soft probe: transient prewarm failures must never poison actual playback.
            withFile(soft: true) { [self] result in
                guard generation == preloadGeneration, !invalidated else { return }
                switch result {
                case .failure(let error):
                    finishPreload(.failure(error), generation: generation)
                case .success(let size):
                    let target = min(size, max(0, bytes))
                    let start = Int64(prefix.count)
                    if start >= target {
                        finishPreload(.success(StreamCacheProgress(
                            cachedBytes: Int64(prefix.count),
                            totalBytes: size,
                            targetBytes: target
                        )), generation: generation)
                        return
                    }

                    let startingSourceIndex = good
                    preloadTask = Task { [weak self] in
                        guard let self else { return }
                        var cursor = start
                        var preferredSourceIndex = startingSourceIndex
                        do {
                            guard !self.sources.isEmpty else { throw AppError("没有可用的视频地址") }
                            preferredSourceIndex = min(max(0, preferredSourceIndex), self.sources.count - 1)
                            while cursor < target {
                                try Task.checkCancellation()
                                let end = min(target, cursor + 1024 * 1024)
                                let requestedCount = end - cursor
                                var fetched: ([UInt8], Int64, Int)?
                                var lastError: Error?
                                let attempts = max(1, min(3, self.sources.count + 1))
                                for attempt in 0..<attempts {
                                    try Task.checkCancellation()
                                    let sourceIndex = (preferredSourceIndex + attempt) % self.sources.count
                                    do {
                                        let (raw, actualSize) = try await self.fetch(self.sources[sourceIndex], cursor, end - 1)
                                        guard actualSize == size else {
                                            throw AppError("预缓存期间媒体文件长度发生变化")
                                        }
                                        guard !raw.isEmpty, Int64(raw.count) <= requestedCount else {
                                            throw AppError("媒体预缓存数据不完整：期望不超过 \(requestedCount) 字节，实际 \(raw.count) 字节")
                                        }
                                        fetched = (raw, actualSize, sourceIndex)
                                        break
                                    } catch {
                                        if error is CancellationError { throw error }
                                        lastError = error
                                    }
                                }
                                guard let (raw, _, successfulSourceIndex) = fetched else {
                                    throw lastError ?? AppError("所有媒体源预缓存均失败")
                                }
                                preferredSourceIndex = successfulSourceIndex

                                let chunk = Data(raw)
                                let offset = cursor
                                let _: StreamCacheProgress = try await withCheckedThrowingContinuation { continuation in
                                    self.queue.async { [self] in
                                        guard generation == preloadGeneration, !invalidated else {
                                            continuation.resume(throwing: CancellationError())
                                            return
                                        }
                                        guard Int64(prefix.count) == offset else {
                                            continuation.resume(throwing: AppError("媒体缓存偏移不连续，已停止预取"))
                                            return
                                        }
                                        var clear = chunk
                                        file?.layout?.decrypt(&clear, at: offset)
                                        prefix.append(clear)
                                        let snapshot = StreamCacheProgress(
                                            cachedBytes: Int64(prefix.count),
                                            totalBytes: size,
                                            targetBytes: target
                                        )
                                        preloadProgressHandler?(snapshot)
                                        continuation.resume(returning: snapshot)
                                    }
                                }
                                cursor += Int64(raw.count)
                            }

                            self.queue.async { [self] in
                                finishPreload(.success(StreamCacheProgress(
                                    cachedBytes: Int64(prefix.count),
                                    totalBytes: size,
                                    targetBytes: target
                                )), generation: generation)
                                debugLog("stream: read ahead \(prefix.count)/\(size) bytes")
                            }
                        } catch {
                            self.queue.async { [self] in
                                finishPreload(.failure(error), generation: generation)
                            }
                        }
                    }
                }
            }
        }
    }

    private func finishPreload(
        _ result: Result<StreamCacheProgress, Error>,
        generation: Int
    ) {
        guard generation == preloadGeneration else { return }
        preloading = false
        preloadTask = nil
        let completion = preloadCompletion
        preloadCompletion = nil
        preloadProgressHandler = nil
        completion?(result)
    }

    /// Stop a speculative download while retaining the bytes already cached in RAM.
    public func cancelPreload() {
        queue.async { [self] in
            guard preloading else { return }
            preloadGeneration += 1
            preloadTask?.cancel()
            preloadTask = nil
            preloading = false
            let completion = preloadCompletion
            preloadCompletion = nil
            preloadProgressHandler = nil
            completion?(.failure(CancellationError()))
        }
    }

    /// Release speculative media bytes but retain the small initial header.
    public func releasePreload() {
        queue.async { [self] in
            if preloading {
                preloadGeneration += 1
                preloadTask?.cancel()
                preloadTask = nil
                preloading = false
                let completion = preloadCompletion
                preloadCompletion = nil
                preloadProgressHandler = nil
                completion?(.failure(CancellationError()))
            }
            let keep = min(prefix.count, 64 * 1024)
            if prefix.count > keep { prefix = Data(prefix.prefix(keep)) }
        }
    }

    /// How many bytes from the start are read ahead; for tests.
    func preloaded() async -> Int {
        await withCheckedContinuation { c in
            queue.async { [self] in c.resume(returning: prefix.count) }
        }
    }

    /// Reads bytes a to b of `source`, and the file's size, reusing warm HTTP connections.
    private func fetch(_ source: URL, _ a: Int64, _ b: Int64) async throws -> ([UInt8], Int64) {
        try await fetchPool.run(source, start: a, end: b)
    }

    // MARK: - Serving ranges

    /// Serves what a loading request of AVFoundation's wants.
    private func serve(_ req: AVAssetResourceLoadingRequest) {
        guard let file else { return }
        guard !invalidated else {
            req.finishLoading(with: CancellationError())
            return
        }
        if let info = req.contentInformationRequest {
            info.contentType = UTType.mpeg4Movie.identifier
            info.contentLength = file.size
            info.isByteRangeAccessSupported = true
        }
        guard let data = req.dataRequest else {
            req.finishLoading()
            return
        }
        let start = data.currentOffset
        let end = data.requestsAllDataToEndOfResource
            ? file.size : min(file.size, data.requestedOffset + Int64(data.requestedLength))
        recordRangeRequest(requestedOffset: data.requestedOffset, currentOffset: start, end: end)
        read(LoadingSink(req), from: start, to: end)
    }

    /// Sends bytes start..<end of the file to `sink`: from memory as far as
    /// they were read ahead, the rest from the CDN.
    private func read(_ sink: RangeSink, from start: Int64, to end: Int64) {
        guard !invalidated else {
            sink.finish(CancellationError())
            return
        }
        var start = start
        if start < Int64(prefix.count), start < end {
            let upto = min(end, Int64(prefix.count))
            let prefixData = prefix.subdata(in: Int(start)..<Int(upto))
            let more = sink.respond(prefixData)
            if sink is LoadingSink || sink is MemoryRangeReadSink { recordRangeDelivery(bytes: Int64(prefixData.count), fromPrefix: true) }
            start = upto
            if start < end && !more {
                sink.whenReady { [self, start] in
                    queue.async { [self] in
                        if !sink.isCancelled {
                            read(sink, from: start, to: end)
                        }
                    }
                }
                return
            }
        }
        if start >= end {
            sink.finish(nil)
            return
        }
        transfer(sink, from: start, to: end, source: good)
    }

    private func transfer(_ req: RangeSink, from start: Int64, to end: Int64, source: Int, tries: Int = 0) {
        var r = URLRequest(url: sources[source])
        r.setValue("bytes=\(start)-\(end - 1)", forHTTPHeaderField: "Range")
        let task = session.dataTask(with: r)
        transfers[task.taskIdentifier] = Transfer(request: req, task: task, source: source, start: start, end: end,
                                                     tries: tries)
        task.resume()
    }

    /// Stops what goes to `sink`, which no longer wants it.
    private func cancel(_ sink: RangeSink) {
        for (id, t) in transfers where t.request === sink || (t.request as? LoadingSink)?.matches(sink) == true {
            t.task.cancel()
            transfers[id] = nil
        }
    }

    // MARK: - Over HTTP

    /// Learns the file's size, on the queue, for a response over HTTP.
    func size(_ then: @escaping @Sendable (Result<Int64, Error>) -> Void) {
        queue.async { [self] in
            guard !invalidated else {
                then(.failure(CancellationError()))
                return
            }
            withFile { then($0) }
        }
    }

    /// Sends bytes start..<end of the file to a response over HTTP.
    func send(_ sink: RangeSink, from start: Int64, to end: Int64) {
        queue.async { [self] in
            withFile { [self] result in
                switch result {
                case .success:
                    if !sink.isCancelled {
                        read(sink, from: start, to: end)
                    }
                case .failure(let error):
                    sink.finish(error)
                }
            }
        }
    }

    /// Stops sending to a response over HTTP, whose client went away.
    func stop(_ sink: RangeSink) {
        queue.async { [self] in cancel(sink) }
    }
}

/// RangeSink is where a range of the file goes, as it arrives: a loading
/// request of AVFoundation's, or a response of `StreamServer`'s.
protocol RangeSink: AnyObject, Sendable {
    var isCancelled: Bool { get }
    func respond(_ data: Data) -> Bool
    func whenReady(_ ready: @escaping @Sendable () -> Void)
    func finish(_ error: Error?)
}

/// A bounded in-memory RangeSink used by the playback-core byte-source API.
private final class MemoryRangeReadSink: RangeSink, @unchecked Sendable {
    private let lock = NSLock()
    private let expectedLength: Int
    private var received = Data()
    private var continuation: CheckedContinuation<Data, Error>?
    private var result: Result<Data, Error>?

    init(expectedLength: Int) {
        self.expectedLength = expectedLength
        received.reserveCapacity(expectedLength)
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return result != nil
    }

    func install(_ continuation: CheckedContinuation<Data, Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func respond(_ data: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard result == nil else { return false }
        guard received.count <= expectedLength, data.count <= expectedLength - received.count else { return false }
        received.append(data)
        return true
    }

    func whenReady(_ ready: @escaping @Sendable () -> Void) {
        ready()
    }

    func finish(_ error: Error?) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }

        let completion: Result<Data, Error>
        if let error {
            completion = .failure(error)
        } else if received.count == expectedLength {
            completion = .success(received)
        } else {
            completion = .failure(
                MP4ByteSourceError.incompleteRead(expected: expectedLength, actual: received.count)
            )
        }
        result = completion
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()

        continuation?.resume(with: completion)
    }

    func cancel() {
        finish(CancellationError())
    }
}

/// LoadingSink passes a range to the loading request that wants it.
private final class LoadingSink: RangeSink, @unchecked Sendable {
    let req: AVAssetResourceLoadingRequest

    init(_ req: AVAssetResourceLoadingRequest) {
        self.req = req
    }

    var isCancelled: Bool { req.isCancelled }

    func respond(_ data: Data) -> Bool {
        req.dataRequest?.respond(with: data)
        return true
    }

    func whenReady(_ ready: @escaping @Sendable () -> Void) {
        ready()
    }

    func finish(_ error: Error?) {
        if let error {
            req.finishLoading(with: error)
        } else {
            req.finishLoading()
        }
    }

    func matches(_ other: RangeSink) -> Bool {
        (other as? LoadingSink)?.req === req
    }
}

extension StreamLoader: AVAssetResourceLoaderDelegate {
    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                               shouldWaitForLoadingOfRequestedResource req: AVAssetResourceLoadingRequest) -> Bool {
        guard req.request.url?.scheme == Self.scheme, !invalidated else { return false }
        withFile { [self] result in
            guard !req.isCancelled else { return }
            switch result {
            case .success:
                serve(req)
            case .failure(let error):
                req.finishLoading(with: error)
            }
        }
        return true
    }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel req: AVAssetResourceLoadingRequest) {
        cancel(LoadingSink(req))
    }
}

extension StreamLoader: URLSessionDataDelegate {
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let t = transfers[dataTask.taskIdentifier], let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        switch http.statusCode {
        case 206:
            guard let cr = http.value(forHTTPHeaderField: "Content-Range"),
                  let rangeText = cr.split(separator: " ").last,
                  let slash = rangeText.firstIndex(of: "/"),
                  let dash = rangeText.firstIndex(of: "-"),
                  dash < slash,
                  let responseStart = Int64(rangeText[..<dash]),
                  let responseEnd = Int64(rangeText[rangeText.index(after: dash)..<slash]),
                  responseStart == t.next,
                  responseEnd >= responseStart else {
                completionHandler(.cancel)
                return
            }
            t.exactResponseLength = t.end > 0 && responseEnd == t.end - 1
        case 200:
            t.skip = t.next
        default:
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let t = transfers[dataTask.taskIdentifier], !t.request.isCancelled else { return }
        var chunk = data
        if t.skip > 0 {
            let drop = Int(min(t.skip, Int64(chunk.count)))
            chunk = chunk.dropFirst(drop)
            t.skip -= Int64(drop)
        }
        let remaining = t.end - t.next
        if t.exactResponseLength && Int64(chunk.count) > remaining {
            transfers[dataTask.taskIdentifier] = nil
            dataTask.cancel()
            t.request.finish(AppError("CDN 返回的 HTTP 206 数据超过 Content-Range"))
            return
        }
        chunk = Data(chunk.prefix(Int(remaining)))
        guard !chunk.isEmpty else { return }
        file?.layout?.decrypt(&chunk, at: t.next)
        let more = t.request.respond(chunk)
        if t.request is LoadingSink || t.request is MemoryRangeReadSink { recordRangeDelivery(bytes: Int64(chunk.count), fromPrefix: false) }
        t.next += Int64(chunk.count)
        good = t.source
        if t.next >= t.end {
            transfers[dataTask.taskIdentifier] = nil
            if !t.exactResponseLength {
                dataTask.cancel()
            }
            t.request.finish(nil)
        } else if !more {
            dataTask.suspend()
            t.request.whenReady { [weak dataTask] in dataTask?.resume() }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let t = transfers.removeValue(forKey: task.taskIdentifier), !t.request.isCancelled else { return }
        if t.next >= t.end {
            t.request.finish(nil)
            return
        }
        if t.tries < 2 && !invalidated {
            let other = (t.source + 1) % sources.count
            transfer(t.request, from: t.next, to: t.end, source: other, tries: t.tries + 1)
            return
        }
        t.request.finish(error ?? AppError("视频下载中断"))
    }
}

/// Shared ephemeral URLSession pool for bounded HTTP Range prefetches.
/// Reuses warm TCP/TLS connections across chunks and episodes while never writing
/// media bodies to URLCache disk storage.
private final class RangeFetchPool: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    typealias Outcome = ([UInt8], Int64)

    static let shared: RangeFetchPool = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 6
        return RangeFetchPool(configuration: config)
    }()

    private final class FetchState {
        let requestedStart: Int64
        let requestedEnd: Int64
        var continuation: CheckedContinuation<Outcome, Error>?
        var task: URLSessionDataTask?
        var taskID: Int?
        var finished = false
        var totalSize: Int64 = 0
        var expectedCount = 0
        var exactResponseLength = false
        var received = Data()

        init(start: Int64, end: Int64) {
            requestedStart = start
            requestedEnd = end
        }
    }

    private let lock = NSLock()
    private var session: URLSession!
    private var active: [Int: FetchState] = [:]

    init(configuration: URLSessionConfiguration) {
        super.init()
        let copy = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        copy.timeoutIntervalForRequest = 20
        copy.timeoutIntervalForResource = 40
        copy.requestCachePolicy = .reloadIgnoringLocalCacheData
        copy.urlCache = nil
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: copy, delegate: self, delegateQueue: delegateQueue)
    }

    func invalidate() {
        lock.lock()
        let pending = Array(active.values)
        active.removeAll()
        lock.unlock()
        for state in pending {
            finish(state, result: .failure(CancellationError()))
        }
        session.invalidateAndCancel()
    }

    func run(_ url: URL, start: Int64, end: Int64) async throws -> Outcome {
        guard start >= 0, end >= start else { throw AppError("媒体 Range 区间无效") }
        let state = FetchState(start: start, end: end)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Outcome, Error>) in
                lock.lock()
                guard !state.finished else {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                state.continuation = continuation
                var request = URLRequest(url: url)
                request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                let dataTask = session.dataTask(with: request)
                state.task = dataTask
                state.taskID = dataTask.taskIdentifier
                active[dataTask.taskIdentifier] = state
                lock.unlock()
                dataTask.resume()
            }
        } onCancel: {
            self.finish(state, result: .failure(CancellationError()))
        }
    }

    private func finish(
        _ state: FetchState,
        result: Result<Outcome, Error>,
        cancelTask: Bool = true
    ) {
        lock.lock()
        guard !state.finished else {
            lock.unlock()
            return
        }
        state.finished = true
        let continuation = state.continuation
        state.continuation = nil
        let task = state.task
        state.task = nil
        if let id = state.taskID {
            active.removeValue(forKey: id)
        }
        lock.unlock()

        if cancelTask { task?.cancel() }
        switch result {
        case .success(let value): continuation?.resume(returning: value)
        case .failure(let error): continuation?.resume(throwing: error)
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        lock.lock()
        let state = active[dataTask.taskIdentifier]
        lock.unlock()
        guard let state else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(state, result: .failure(AppError("CDN 没有返回 HTTP 响应")))
            return
        }

        let total: Int64
        let endExclusive: Int64
        var responseRangeLength: Int64?
        var exactResponseLength = false
        switch http.statusCode {
        case 206:
            guard
                let header = http.value(forHTTPHeaderField: "Content-Range"),
                let rangeText = header.split(separator: " ").last,
                let slash = rangeText.firstIndex(of: "/"),
                let dash = rangeText.firstIndex(of: "-"),
                dash < slash,
                let responseStart = Int64(rangeText[..<dash]),
                let responseEnd = Int64(rangeText[rangeText.index(after: dash)..<slash]),
                let parsedTotal = Int64(rangeText[rangeText.index(after: slash)...]),
                responseStart == state.requestedStart,
                responseEnd >= responseStart,
                parsedTotal > responseEnd
            else {
                completionHandler(.cancel)
                finish(state, result: .failure(AppError("CDN 返回的 Content-Range 无效")))
                return
            }
            total = parsedTotal
            endExclusive = min(parsedTotal, min(state.requestedEnd, responseEnd) + 1)
            responseRangeLength = responseEnd - responseStart + 1
        case 200:
            // Only allow 200 fallback at offset 0 (head probe); reject non-zero offsets to avoid O(N^2) traffic.
            guard state.requestedStart == 0 else {
                completionHandler(.cancel)
                finish(state, result: .failure(AppError("CDN 忽略了 Range 请求（返回 HTTP 200），已停止分段预取")))
                return
            }
            let length = http.expectedContentLength
            guard length > 0 else {
                completionHandler(.cancel)
                finish(state, result: .failure(AppError("CDN 未提供有效文件大小或文件太短")))
                return
            }
            total = length
            endExclusive = min(length, state.requestedEnd + 1)
        default:
            completionHandler(.cancel)
            finish(state, result: .failure(AppError("CDN 返回 HTTP \(http.statusCode)")))
            return
        }

        let expected = Int(max(0, endExclusive - state.requestedStart))
        exactResponseLength = responseRangeLength == Int64(expected)
        guard expected > 0 else {
            completionHandler(.cancel)
            finish(state, result: .failure(AppError("CDN 返回的媒体文件长度不足")))
            return
        }

        lock.lock()
        guard !state.finished else {
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        state.totalSize = total
        state.expectedCount = expected
        state.exactResponseLength = exactResponseLength
        state.received.reserveCapacity(expected)
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard let state = active[dataTask.taskIdentifier], !state.finished else {
            lock.unlock()
            return
        }
        let remaining = state.expectedCount - state.received.count
        let overlongExactResponse = state.exactResponseLength && data.count > remaining
        if remaining > 0 && !data.isEmpty {
            state.received.append(data.prefix(remaining))
        }
        let done = !state.exactResponseLength &&
            state.expectedCount > 0 && state.received.count >= state.expectedCount
        let payload = done ? Array(state.received) : nil
        let total = state.totalSize
        lock.unlock()

        if overlongExactResponse {
            finish(state, result: .failure(AppError("CDN 返回的 HTTP 206 数据超过 Content-Range")))
        } else if let payload {
            finish(state, result: .success((payload, total)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        guard let state = active[task.taskIdentifier], !state.finished else {
            lock.unlock()
            return
        }
        let ok = error == nil && state.expectedCount > 0 && state.received.count == state.expectedCount && state.totalSize > 0
        let payload = ok ? Array(state.received) : nil
        let total = state.totalSize
        lock.unlock()

        if let payload {
            finish(state, result: .success((payload, total)), cancelTask: false)
        } else {
            finish(state, result: .failure(error ?? AppError("CDN 返回的数据不完整")), cancelTask: false)
        }
    }
}
