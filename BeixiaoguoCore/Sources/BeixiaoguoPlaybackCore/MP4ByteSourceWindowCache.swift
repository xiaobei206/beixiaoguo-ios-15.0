import Foundation

/// Bounded, block-aligned read-through cache for progressive MP4 sample reads.
/// It merges individual sample requests into larger CDN byte ranges while keeping
/// all cached media in RAM under an explicit LRU ceiling.
public actor MP4ByteSourceWindowCache: MP4ByteSource {
    private let source: any MP4ByteSource
    public let blockSize: Int
    public let maximumCachedBytes: Int

    private var totalLength: Int64?
    private var blocks: [Int64: Data] = [:]
    private var leastRecentlyUsed: [Int64] = []
    private struct InFlightBlock {
        let token: UUID
        let task: Task<Data, Error>
        let expectedLength: Int
        var waiters: [UUID: CheckedContinuation<Data, Error>]
    }

    private var inFlight: [Int64: InFlightBlock] = [:]
    private var retainedByteCount = 0

    public init(
        source: any MP4ByteSource,
        blockSize: Int = 256 * 1024,
        maximumCachedBytes: Int = 4 * 1024 * 1024
    ) {
        self.source = source
        self.blockSize = max(1, blockSize)
        self.maximumCachedBytes = max(max(1, blockSize), maximumCachedBytes)
    }

    public func byteCount() async throws -> Int64 {
        if let totalLength { return totalLength }
        let count = try await source.byteCount()
        guard count >= 0 else { throw MP4ByteSourceError.invalidRange }
        totalLength = count
        return count
    }

    public var cachedByteCount: Int { retainedByteCount }
    public var cachedBlockCount: Int { blocks.count }

    public func read(offset: Int64, length: Int) async throws -> Data {
        guard offset >= 0, length >= 0,
              let count = Int64(exactly: length),
              offset <= Int64.max - count else {
            throw MP4ByteSourceError.invalidRange
        }
        guard length > 0 else { return Data() }

        let total = try await byteCount()
        let end = offset + count
        guard offset <= total, end <= total else {
            throw MP4ByteSourceError.rangeOutOfBounds
        }

        var result = Data()
        result.reserveCapacity(length)
        var cursor = offset
        let width = Int64(blockSize)
        while cursor < end {
            let blockIndex = cursor / width
            let blockStart = blockIndex * width
            let block = try await loadBlock(blockIndex, blockStart: blockStart, totalLength: total)
            let rangeStart = max(cursor, blockStart)
            let rangeEnd = min(end, blockStart + Int64(block.count))
            guard rangeEnd > rangeStart else {
                throw MP4ByteSourceError.incompleteRead(expected: length, actual: result.count)
            }
            result.append(block.subdata(in: Int(rangeStart - blockStart)..<Int(rangeEnd - blockStart)))
            cursor = rangeEnd
        }
        guard result.count == length else {
            throw MP4ByteSourceError.incompleteRead(expected: length, actual: result.count)
        }
        return result
    }

    private func loadBlock(
        _ index: Int64,
        blockStart: Int64,
        totalLength: Int64
    ) async throws -> Data {
        try Task.checkCancellation()
        if let cached = blocks[index] {
            touch(index)
            return cached
        }

        let expected = Int(min(Int64(blockSize), totalLength - blockStart))
        guard expected > 0 else { throw MP4ByteSourceError.rangeOutOfBounds }

        let waiterID = UUID()
        let token: UUID
        if let existing = inFlight[index] {
            token = existing.token
        } else {
            let source = self.source
            token = UUID()
            let task = Task {
                try await source.read(offset: blockStart, length: expected)
            }
            inFlight[index] = InFlightBlock(
                token: token,
                task: task,
                expectedLength: expected,
                waiters: [:]
            )
            Task { [weak self] in
                let result: Result<Data, Error>
                do {
                    result = .success(try await task.value)
                } catch {
                    result = .failure(error)
                }
                await self?.completeBlock(index, token: token, result: result)
            }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                guard var flight = inFlight[index], flight.token == token else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                flight.waiters[waiterID] = continuation
                inFlight[index] = flight
            }
        } onCancel: {
            Task { await self.cancelWaiter(index, token: token, waiterID: waiterID) }
        }
    }

    private func completeBlock(
        _ index: Int64,
        token: UUID,
        result: Result<Data, Error>
    ) {
        guard let flight = inFlight[index], flight.token == token else { return }
        inFlight[index] = nil

        let finalResult: Result<Data, Error>
        switch result {
        case .success(let data) where data.count == flight.expectedLength:
            if blocks[index] == nil {
                blocks[index] = data
                retainedByteCount += data.count
            }
            touch(index)
            evictIfNeeded()
            finalResult = .success(data)
        case .success(let data):
            finalResult = .failure(
                MP4ByteSourceError.incompleteRead(
                    expected: flight.expectedLength,
                    actual: data.count
                )
            )
        case .failure(let error):
            finalResult = .failure(error)
        }
        for continuation in flight.waiters.values {
            continuation.resume(with: finalResult)
        }
    }

    private func cancelWaiter(_ index: Int64, token: UUID, waiterID: UUID) {
        guard var flight = inFlight[index], flight.token == token,
              let continuation = flight.waiters.removeValue(forKey: waiterID) else {
            return
        }
        if flight.waiters.isEmpty {
            inFlight[index] = nil
            flight.task.cancel()
        } else {
            inFlight[index] = flight
        }
        continuation.resume(throwing: CancellationError())
    }

    private func touch(_ index: Int64) {
        leastRecentlyUsed.removeAll { $0 == index }
        leastRecentlyUsed.append(index)
    }

    private func evictIfNeeded() {
        while retainedByteCount > maximumCachedBytes,
              let victim = leastRecentlyUsed.first {
            leastRecentlyUsed.removeFirst()
            if let removed = blocks.removeValue(forKey: victim) {
                retainedByteCount -= removed.count
            }
        }
    }
}
