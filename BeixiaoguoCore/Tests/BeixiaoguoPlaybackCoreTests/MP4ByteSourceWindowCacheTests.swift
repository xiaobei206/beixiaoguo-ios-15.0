import Foundation
import XCTest
@testable import BeixiaoguoPlaybackCore

final class MP4ByteSourceWindowCacheTests: XCTestCase {
    private actor CountingSource: MP4ByteSource {
        let bytes: Data
        private var ranges: [(Int64, Int)] = []

        init(bytes: Data) { self.bytes = bytes }

        func byteCount() async throws -> Int64 { Int64(bytes.count) }

        func read(offset: Int64, length: Int) async throws -> Data {
            guard offset >= 0, length >= 0,
                  offset <= Int64(bytes.count),
                  Int64(length) <= Int64(bytes.count) - offset else {
                throw MP4ByteSourceError.rangeOutOfBounds
            }
            ranges.append((offset, length))
            return bytes.subdata(in: Int(offset)..<(Int(offset) + length))
        }

        func readCount() -> Int { ranges.count }
    }

    private actor SlowCancellableSource: MP4ByteSource {
        let bytes: Data
        private var readCountValue = 0

        init(bytes: Data) { self.bytes = bytes }

        func byteCount() async throws -> Int64 { Int64(bytes.count) }

        func read(offset: Int64, length: Int) async throws -> Data {
            readCountValue += 1
            try await Task.sleep(nanoseconds: 5_000_000_000)
            try Task.checkCancellation()
            guard offset >= 0, length >= 0,
                  offset <= Int64(bytes.count),
                  Int64(length) <= Int64(bytes.count) - offset else {
                throw MP4ByteSourceError.rangeOutOfBounds
            }
            return bytes.subdata(in: Int(offset)..<(Int(offset) + length))
        }

        func readCount() -> Int { readCountValue }
    }

    func testCancellingLastWaiterCancelsReadAndAllowsRetry() async throws {
        let data = Data(repeating: 0x6c, count: 1_024)
        let source = SlowCancellableSource(bytes: data)
        let cache = MP4ByteSourceWindowCache(source: source, blockSize: 256, maximumCachedBytes: 512)
        let cancelledRead = Task { try await cache.read(offset: 10, length: 30) }

        for _ in 0..<100 {
            if await source.readCount() > 0 { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        let startedReads = await source.readCount()
        XCTAssertEqual(startedReads, 1)
        cancelledRead.cancel()
        do {
            _ = try await cancelledRead.value
            XCTFail("A cancelled sole waiter must not receive a successful range.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }

        let retrySource = try await cache.read(offset: 10, length: 30)
        XCTAssertEqual(retrySource, Data(repeating: 0x6c, count: 30))
        let totalReads = await source.readCount()
        XCTAssertEqual(totalReads, 2)
    }

    func testNearbySampleReadsShareOneAlignedRangeRequest() async throws {
        let data = Data((0..<1_024).map { UInt8($0 & 0xff) })
        let source = CountingSource(bytes: data)
        let cache = MP4ByteSourceWindowCache(source: source, blockSize: 256, maximumCachedBytes: 512)

        let first = try await cache.read(offset: 7, length: 19)
        let second = try await cache.read(offset: 100, length: 31)
        let reads = await source.readCount()
        let retained = await cache.cachedByteCount
        XCTAssertEqual(first, data.subdata(in: 7..<26))
        XCTAssertEqual(second, data.subdata(in: 100..<131))
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(retained, 256)
    }

    func testRandomSeekUsesBoundedLRUAndRefetchesEvictedBlocks() async throws {
        let data = Data((0..<1_024).map { UInt8($0 & 0xff) })
        let source = CountingSource(bytes: data)
        let cache = MP4ByteSourceWindowCache(source: source, blockSize: 128, maximumCachedBytes: 256)

        _ = try await cache.read(offset: 10, length: 1)
        _ = try await cache.read(offset: 300, length: 1)
        _ = try await cache.read(offset: 700, length: 1)
        let retained = await cache.cachedByteCount
        let blocks = await cache.cachedBlockCount
        XCTAssertLessThanOrEqual(retained, 256)
        XCTAssertEqual(blocks, 2)

        _ = try await cache.read(offset: 10, length: 1)
        let reads = await source.readCount()
        let finalRetained = await cache.cachedByteCount
        XCTAssertEqual(reads, 4)
        XCTAssertLessThanOrEqual(finalRetained, 256)
    }

    func testCrossBlockReadReassemblesExactBytes() async throws {
        let data = Data((0..<1_024).map { UInt8($0 & 0xff) })
        let source = CountingSource(bytes: data)
        let cache = MP4ByteSourceWindowCache(source: source, blockSize: 64, maximumCachedBytes: 128)

        let actual = try await cache.read(offset: 50, length: 45)
        let reads = await source.readCount()
        XCTAssertEqual(actual, data.subdata(in: 50..<95))
        XCTAssertEqual(reads, 2)
    }

    func testConcurrentReadsCoalesceSameBlockFetch() async throws {
        let data = Data(repeating: 0x5a, count: 1_024)
        let source = CountingSource(bytes: data)
        let cache = MP4ByteSourceWindowCache(source: source, blockSize: 256, maximumCachedBytes: 512)

        async let first = cache.read(offset: 10, length: 30)
        async let second = cache.read(offset: 80, length: 40)
        let firstResult = try await first
        let secondResult = try await second
        let reads = await source.readCount()
        XCTAssertEqual(firstResult, Data(repeating: 0x5a, count: 30))
        XCTAssertEqual(secondResult, Data(repeating: 0x5a, count: 40))
        XCTAssertEqual(reads, 1)
    }
}
