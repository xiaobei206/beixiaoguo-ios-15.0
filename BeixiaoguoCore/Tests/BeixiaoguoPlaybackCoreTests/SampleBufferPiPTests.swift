import Foundation
import XCTest
@testable import BeixiaoguoPlaybackCore

final class SampleBufferPiPTests: XCTestCase {
    private final class TickCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func increment() -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += 1
            return value
        }

        func read() -> Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    func testBackgroundDisplayPumpTicksSeriallyAndStops() {
        let pump = SampleBufferPiPDisplayPump()
        let counter = TickCounter()
        let reachedTarget = expectation(description: "PiP timer delivered several ticks")

        pump.start(
            interval: .milliseconds(2),
            tick: {
                if counter.increment() == 3 {
                    reachedTarget.fulfill()
                }
            },
            onFailure: { error in
                XCTFail("Unexpected SampleBuffer PiP display failure: \(error)")
            }
        )

        wait(for: [reachedTarget], timeout: 1.0)
        pump.stop()
        let stoppedCount = counter.read()
        Thread.sleep(forTimeInterval: 0.03)
        XCTAssertEqual(counter.read(), stoppedCount)
        XCTAssertGreaterThanOrEqual(stoppedCount, 3)
    }
}
