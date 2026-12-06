import AVFoundation
import CoreMedia
import CoreVideo
import XCTest
@testable import BeixiaoguoPlaybackCore

final class VideoToolboxMP4PlaybackPipelineTests: XCTestCase {
    private func time(_ value: Int64, scale: Int32 = 1_000) -> CMTime {
        CMTime(value: value, timescale: scale)
    }

    private func frame(_ pts: CMTime, generation: UInt64 = 1) throws -> DecodedVideoFrame {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            8,
            8,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        return DecodedVideoFrame(
            imageBuffer: try XCTUnwrap(pixelBuffer),
            presentationTime: pts,
            duration: time(1, scale: 30),
            generation: generation
        )
    }

    func testOutputPumpReordersBFramesAndDropsOnlyDecodedFramesPastVSync() throws {
        var enqueuedPTS: [Int64] = []
        var releasedSlots = 0
        let pump = PlaybackVideoOutputPump(
            capacity: 8,
            enqueue: { decoded in
                enqueuedPTS.append(decoded.presentationTime.value)
                return true
            },
            onFrameSlotReleased: { releasedSlots += 1 }
        )

        // Simulate asynchronous VT callback order for decode-order input.
        try pump.receive(frame(time(0)))
        try pump.receive(frame(time(100)))
        try pump.receive(frame(time(33)))
        try pump.receive(frame(time(66)))

        let tick = try pump.displayTick(
            mediaTime: time(33),
            safeBefore: time(133)
        )

        XCTAssertTrue(tick.enqueuedFrame)
        XCTAssertEqual(enqueuedPTS, [33])
        XCTAssertEqual(tick.droppedDecodedFrameCount, 1)
        XCTAssertEqual(pump.bufferedFrameCount, 2)
        XCTAssertEqual(releasedSlots, 2)
        XCTAssertEqual(pump.droppedDecodedFrameCount, 1)
    }

    func testExclusiveWatermarkDoesNotReleaseFrameAtBoundary() throws {
        var enqueuedPTS: [Int64] = []
        let pump = PlaybackVideoOutputPump(
            capacity: 4,
            enqueue: { decoded in
                enqueuedPTS.append(decoded.presentationTime.value)
                return true
            }
        )
        try pump.receive(frame(time(50)))

        let tick = try pump.displayTick(
            mediaTime: time(50),
            safeBefore: time(50)
        )

        XCTAssertFalse(tick.enqueuedFrame)
        XCTAssertTrue(enqueuedPTS.isEmpty)
        XCTAssertEqual(pump.bufferedFrameCount, 1)
    }

    func testRendererBackpressureRetainsSelectedFrameUntilRetrySucceeds() throws {
        var mayEnqueue = false
        var attempts: [Int64] = []
        var releasedSlots = 0
        let pump = PlaybackVideoOutputPump(
            capacity: 2,
            enqueue: { decoded in
                attempts.append(decoded.presentationTime.value)
                return mayEnqueue
            },
            onFrameSlotReleased: { releasedSlots += 1 }
        )
        try pump.receive(frame(time(0)))

        let firstTick = try pump.displayTick(
            mediaTime: time(0),
            safeBefore: time(33)
        )
        XCTAssertTrue(firstTick.waitingForRenderer)
        XCTAssertFalse(firstTick.enqueuedFrame)
        XCTAssertEqual(pump.bufferedFrameCount, 1)
        XCTAssertEqual(releasedSlots, 0)

        mayEnqueue = true
        let retryTick = try pump.displayTick(
            mediaTime: time(0),
            safeBefore: time(33)
        )
        XCTAssertTrue(retryTick.enqueuedFrame)
        XCTAssertFalse(retryTick.waitingForRenderer)
        XCTAssertEqual(attempts, [0, 0])
        XCTAssertEqual(pump.bufferedFrameCount, 0)
        XCTAssertEqual(releasedSlots, 1)
    }

    func testReorderBufferStrictBoundaryAndPositiveInfinityDrain() throws {
        var queue = PlaybackPTSReorderBuffer<String>(capacity: 4)
        try queue.insert("earlier", presentationTime: time(49))
        try queue.insert("boundary", presentationTime: time(50))
        try queue.insert("later", presentationTime: time(51))

        XCTAssertEqual(queue.removeReady(before: time(50)).map(\.payload), ["earlier"])
        XCTAssertEqual(
            queue.removeReady(before: .positiveInfinity).map(\.payload),
            ["boundary", "later"]
        )
        XCTAssertTrue(queue.isEmpty)
    }
}
