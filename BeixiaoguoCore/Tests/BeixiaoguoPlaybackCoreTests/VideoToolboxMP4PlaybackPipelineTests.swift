import AVFoundation
import CoreMedia
import CoreVideo
import XCTest
@testable import BeixiaoguoPlaybackCore

private actor PipelineTestSuspendGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

private final class PipelineTestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    func set() { lock.lock(); stored = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return stored }
}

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
        XCTAssertEqual(pump.peakBufferedFrameCount, 4)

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

    func testDroppedVTFrameRetiresPendingSampleAndReleasesBothPermitGates() async {
        func sample(_ index: Int, _ pts: Int64) -> MP4IndexedSample {
            MP4IndexedSample(
                index: index,
                offset: Int64(index * 10),
                size: 10,
                decodeTime: time(pts),
                presentationTime: time(pts),
                duration: time(33),
                isSyncSample: index == 0,
                isInPresentationRange: true
            )
        }

        var pending = [sample(4, 100), sample(5, 133)]
        let dropped = VideoToolboxDroppedFrameAccounting.removePendingSample(
            &pending,
            presentationTime: time(100)
        )
        XCTAssertEqual(dropped?.index, 4)
        XCTAssertEqual(pending.map(\.index), [5])

        let decoderGate = PlaybackFramePermitGate(limit: 1)
        let outputGate = PlaybackFramePermitGate(limit: 1)
        let decoderAcquired = await decoderGate.acquire()
        let outputAcquired = await outputGate.acquire()
        XCTAssertTrue(decoderAcquired)
        XCTAssertTrue(outputAcquired)

        await VideoToolboxDroppedFrameAccounting.releasePermits(
            framePermitGate: decoderGate,
            outputFrameSlotGate: outputGate
        )
        let decoderAvailable = await decoderGate.availableCount
        let outputAvailable = await outputGate.availableCount
        XCTAssertEqual(decoderAvailable, 1)
        XCTAssertEqual(outputAvailable, 1)
    }

    func testOutputFrameSlotGateBackpressuresUntilSlotIsReleased() async {
        let gate = PlaybackFramePermitGate(limit: 1)
        let firstSlot = await gate.acquire()
        XCTAssertTrue(firstSlot)

        let waitingAcquire = Task { await gate.acquire() }
        for _ in 0..<100 {
            let waitingCount = await gate.waitingCount
            if waitingCount == 1 { break }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }

        let waitingCount = await gate.waitingCount
        XCTAssertEqual(waitingCount, 1)
        await gate.release()
        let secondSlot = await waitingAcquire.value
        XCTAssertTrue(secondSlot)

        await gate.cancel()
        let slotAfterCancel = await gate.acquire()
        XCTAssertFalse(slotAfterCancel)
    }

    func testFirstFrameBeyondVSyncWindowIsEnqueuedToReleaseStartupClock() throws {
        var enqueuedPTS: [Int64] = []
        let pump = PlaybackVideoOutputPump(
            capacity: 8,
            enqueue: { decoded in
                enqueuedPTS.append(decoded.presentationTime.value)
                return true
            }
        )
        try pump.receive(frame(time(49_033)))

        let tick = try pump.displayTick(
            mediaTime: time(49_003),
            safeBefore: time(49_100),
            allowFirstFrameOutsideVSync: true
        )

        XCTAssertTrue(tick.enqueuedFrame)
        XCTAssertEqual(enqueuedPTS, [49_033])
        XCTAssertEqual(pump.lastEnqueuedFrame?.presentationTime.value, 49_033)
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

    func testDecodeOrderWindowLooksAheadToBFrameRatherThanCurrentPFramePTS() throws {
        let pts = [0, 100, 33, 66].map { time(Int64($0)) }
        let plan = try PlaybackDecodeOrderWindowPlan(presentationTimes: pts)

        XCTAssertEqual(plan.maximumRequiredReorderFrames, 2)
        XCTAssertEqual(
            CMTimeCompare(plan.minimumRemainingPresentationTime(fromDecodeOrderIndex: 1), time(33)),
            0
        )
        XCTAssertFalse(plan.canSubmit(
            nextDecodeOrderIndex: 1,
            mediaTime: time(0),
            maximumAhead: time(20)
        ))
        XCTAssertTrue(plan.canSubmit(
            nextDecodeOrderIndex: 1,
            mediaTime: time(0),
            maximumAhead: time(40)
        ))
        XCTAssertEqual(
            CMTimeCompare(
                plan.minimumRemainingPresentationTime(fromDecodeOrderIndex: pts.count),
                .positiveInfinity
            ),
            0
        )
    }

    func testDecodeOrderWindowRejectsInvalidPresentationTimes() {
        XCTAssertThrowsError(
            try PlaybackDecodeOrderWindowPlan(presentationTimes: [.invalid])
        ) {
            XCTAssertEqual($0 as? PlaybackSchedulingError, .invalidTimestamp)
        }
    }

    func testOutputPumpRetainsLatestSuccessfullyEnqueuedPreviewFrame() throws {
        let first = try frame(time(10), generation: 7)
        let second = try frame(time(20), generation: 7)
        let pump = PlaybackVideoOutputPump(capacity: 2, enqueue: { _ in true })
        try pump.receive(first)
        _ = try pump.displayTick(mediaTime: time(10), safeBefore: time(11))
        XCTAssertEqual(pump.lastEnqueuedFrame?.generation, 7)
        try pump.receive(second)
        _ = try pump.displayTick(mediaTime: time(20), safeBefore: time(21))
        XCTAssertEqual(pump.lastEnqueuedFrame?.presentationTime.value, 20)
        pump.flush()
        XCTAssertNil(pump.lastEnqueuedFrame)
    }

    func testStopAndWaitWaitsUntilTheRetainedTeardownTaskFinishes() async {
        let gate = PipelineTestSuspendGate()
        let decodeTask = Task { await gate.wait() }
        let flushed = PipelineTestFlag()
        let invalidated = PipelineTestFlag()
        let teardown = VideoToolboxPipelineTeardown.makeTask(
            decodeTask: decodeTask,
            cancelGates: {},
            flush: { flushed.set() },
            invalidateDecoder: { invalidated.set() }
        )
        let waiter = Task { await VideoToolboxPipelineTeardown.wait(for: teardown) }

        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertFalse(flushed.value)
        XCTAssertFalse(invalidated.value)

        await gate.open()
        await waiter.value
        XCTAssertTrue(flushed.value)
        XCTAssertTrue(invalidated.value)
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
