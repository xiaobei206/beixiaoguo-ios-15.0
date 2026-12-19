import XCTest
import AVFoundation
import Combine
import Network
import Openhongguo
@testable import BeixiaoguoCore

final class CoreTests: XCTestCase {
    func testCustomEngineAudioPitchDefaultIsExplicitTimeDomain() {
        XCTAssertEqual(PlaybackAudioPitchExperiment.systemDefault.customEngineAlgorithm, AVAudioTimePitchAlgorithm.timeDomain)
        XCTAssertEqual(PlaybackAudioPitchExperiment.spectral.customEngineAlgorithm, AVAudioTimePitchAlgorithm.spectral)
        XCTAssertEqual(PlaybackAudioPitchExperiment.varispeed.customEngineAlgorithm, AVAudioTimePitchAlgorithm.varispeed)
    }

    func testCanonicalMediaStreamKeyIgnoresTransientSignatureAndFragment() {
        let first = "https://cdn.example/ep.mp4?id=31&token=old&quality=1080p#part"
        let rotated = "https://cdn.example/ep.mp4?quality=1080p&token=new&id=31"
        XCTAssertEqual(canonicalMediaStreamKey(first), canonicalMediaStreamKey(rotated))
        XCTAssertNotEqual(
            canonicalMediaStreamKey("https://cdn.example/ep.mp4?id=31&quality=720p"),
            canonicalMediaStreamKey("https://cdn.example/ep.mp4?id=31&quality=1080p")
        )
    }

    func testStopAtEpisodeEndFlagIsExplicitlyControlled() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            XCTAssertFalse(manager.stopAtEpisodeEnd)
            manager.setStopAtEpisodeEnd(true)
            XCTAssertTrue(manager.stopAtEpisodeEnd)
            manager.setStopAtEpisodeEnd(false)
            XCTAssertFalse(manager.stopAtEpisodeEnd)
            manager.dismiss()
        }
    }

    func testDecodeHexKey() throws {
        let key = try decodeHexKey("00112233445566778899aabbccddeeff")
        XCTAssertEqual(key.count, 16)
        XCTAssertEqual(key.first, 0x00)
        XCTAssertEqual(key.last, 0xff)
    }

    func testDecodeHexKeyRejectsMalformedInput() {
        XCTAssertThrowsError(try decodeHexKey("xyz"))
        XCTAssertThrowsError(try decodeHexKey("0011"))
    }

    func testSelectPreferredStreamChoosesBestProgressiveStream() {
        let low = Openhongguo.Stream(definition: "480p", bitrate: 500_000,
                                     url: "https://cdn.example/low.mp4")
        let high = Openhongguo.Stream(definition: "1080p", bitrate: 2_000_000,
                                      url: "https://cdn.example/high.mp4")
        let dash = Openhongguo.Stream(definition: "4K", bitrate: 8_000_000,
                                      url: "https://cdn.example/manifest.mpd", dash: true)
        XCTAssertEqual(selectPreferredStream([low, high, dash])?.definition, "1080p")
    }

    func testPreferredDefinitionIsHonoured() {
        let low = Openhongguo.Stream(definition: "480p", url: "https://cdn.example/low.mp4")
        let high = Openhongguo.Stream(definition: "1080p", url: "https://cdn.example/high.mp4")
        XCTAssertEqual(selectPreferredStream([low, high], preferredDefinition: "480p")?.definition, "480p")
    }

    func testStreamQualityScoreNormalizesDefinitionLabelsAndPrioritizesActualDimensions() {
        let score4K = streamQualityScore(definition: "4K", width: 0, height: 0)
        let score2K = streamQualityScore(definition: "2K", width: 0, height: 0)
        let score1080 = streamQualityScore(definition: "1080p", width: 0, height: 0)
        let score480 = streamQualityScore(definition: "480p", width: 0, height: 0)
        XCTAssertGreaterThan(score4K, score2K)
        XCTAssertGreaterThan(score2K, score1080)
        XCTAssertGreaterThan(score1080, score480)

        let actual720 = streamQualityScore(definition: "4K", width: 1280, height: 720)
        XCTAssertEqual(actual720, 921_600)
        XCTAssertLessThan(actual720, score1080)
    }

    func testPrewarmRestartHonoursBackgroundPiPAndUpcomingEvictionOrder() {
        let foreground = PlaybackPrewarmPolicy.shouldRestart(
            sceneIsBackgrounded: false, pictureInPictureActive: false,
            pictureInPictureStarting: false, playbackIsActive: true,
            hasCurrentEpisode: true, prewarmEnabled: true, hasRunningTask: false
        )
        XCTAssertTrue(foreground)
        XCTAssertFalse(PlaybackPrewarmPolicy.shouldRestart(
            sceneIsBackgrounded: true, pictureInPictureActive: false,
            pictureInPictureStarting: false, playbackIsActive: true,
            hasCurrentEpisode: true, prewarmEnabled: true, hasRunningTask: false
        ))
        XCTAssertTrue(PlaybackPrewarmPolicy.shouldRestart(
            sceneIsBackgrounded: true, pictureInPictureActive: true,
            pictureInPictureStarting: false, playbackIsActive: true,
            hasCurrentEpisode: true, prewarmEnabled: true, hasRunningTask: false
        ))
        XCTAssertTrue(PlaybackPrewarmPolicy.shouldRestart(
            sceneIsBackgrounded: true, pictureInPictureActive: false,
            pictureInPictureStarting: true, playbackIsActive: true,
            hasCurrentEpisode: true, prewarmEnabled: true, hasRunningTask: false
        ))
        XCTAssertFalse(PlaybackPrewarmPolicy.shouldRestart(
            sceneIsBackgrounded: false, pictureInPictureActive: false,
            pictureInPictureStarting: false, playbackIsActive: true,
            hasCurrentEpisode: true, prewarmEnabled: true, hasRunningTask: true
        ))
        XCTAssertEqual(PlaybackPrewarmPolicy.upcomingEvictionOrder(3..<6), [5, 4, 3])
    }

    func testPlaybackDiagnosticSnapshotIncludesPrewarmAndMemoryWarningTelemetry() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            let snapshot = manager.playbackDiagnosticSnapshot().joined(separator: "\n")
            XCTAssertTrue(snapshot.contains("prewarmStatus="))
            XCTAssertTrue(snapshot.contains("prewarmEnabled="))
            XCTAssertTrue(snapshot.contains("effectiveRamBudgetMiB="))
            XCTAssertTrue(snapshot.contains("prewarmedBytes="))
            XCTAssertTrue(snapshot.contains("retainedEpisodes="))
            XCTAssertTrue(snapshot.contains("prewarmEpisodes="))
            XCTAssertTrue(snapshot.contains("transitionMode=classic"))
            XCTAssertTrue(snapshot.contains("transitionStatus="))
            XCTAssertTrue(snapshot.contains("lastSwitchLatencyMs=UNKNOWN"))
            manager.handleMemoryWarning()
            XCTAssertTrue(manager.playbackTelemetryReport.contains("MEMORY_WARNING"))
        }
    }
}

final class DanmakuSchedulePolicyTests: XCTestCase {
    func testFiveXStartupAdmitsOpeningCommentsInsteadOfSkippingThem() {
        let mediaTime = 1.3
        let lead = DanmakuSchedulePolicy.schedulingLead(forRate: 5.0)
        XCTAssertEqual(lead, 2.0, accuracy: 0.0001)
        XCTAssertTrue(DanmakuSchedulePolicy.shouldSchedule(enteredAt: 0.0, mediaTime: mediaTime, rate: 5.0))
        XCTAssertTrue(DanmakuSchedulePolicy.shouldSchedule(enteredAt: 1.3, mediaTime: mediaTime, rate: 5.0))
        XCTAssertTrue(DanmakuSchedulePolicy.shouldSchedule(enteredAt: 3.3, mediaTime: mediaTime, rate: 5.0))
        XCTAssertFalse(DanmakuSchedulePolicy.shouldSchedule(enteredAt: 3.31, mediaTime: mediaTime, rate: 5.0))
        XCTAssertEqual(DanmakuSchedulePolicy.oldestRetainedEntry(mediaTime: mediaTime), 0.0, accuracy: 0.0001)
    }

    func testRetentionCursorDoesNotSkipAnyCommentThatCouldStillBeAlive() {
        let retentionWindow = DanmakuSchedulePolicy.crossingSeconds *
            DanmakuSchedulePolicy.retainedCrossingMultiplier
        let maximumFlightDuration = DanmakuSchedulePolicy.crossingSeconds * (1.0 + 1.25)
        XCTAssertGreaterThan(retentionWindow, maximumFlightDuration)
        XCTAssertEqual(DanmakuSchedulePolicy.oldestRetainedEntry(mediaTime: 23.3), 7.2, accuracy: 0.0001)
        XCTAssertEqual(DanmakuSchedulePolicy.schedulingLead(forRate: 1.0), 0.5, accuracy: 0.0001)
    }
}

final class DanmakuTransitionWaitIdentityTests: XCTestCase {
    private let identity = DanmakuTransitionWaitIdentity(
        token: 7, sessionID: 14, episodeID: "episode-14", danmakuGeneration: 26
    )

    func testMatchingTransitionWaitIsValidOnlyBeforeFirstFrameCommit() {
        XCTAssertTrue(identity.isPendingBeforeFirstFrame(
            currentToken: 7,
            currentSessionID: 14,
            currentEpisodeID: "episode-14",
            currentDanmakuGeneration: 26,
            waitingForCommittedFrame: true,
            firstFrameCommitted: false
        ))
        XCTAssertFalse(identity.isPendingBeforeFirstFrame(
            currentToken: 7,
            currentSessionID: 14,
            currentEpisodeID: "episode-14",
            currentDanmakuGeneration: 26,
            waitingForCommittedFrame: true,
            firstFrameCommitted: true
        ))
        XCTAssertFalse(identity.isPendingBeforeFirstFrame(
            currentToken: 7,
            currentSessionID: 14,
            currentEpisodeID: "episode-14",
            currentDanmakuGeneration: 26,
            waitingForCommittedFrame: false,
            firstFrameCommitted: false
        ))
    }

    func testLateTimeoutFromOldTokenSessionEpisodeOrGenerationIsRejected() {
        let variants: [(UInt64, Int, String?, Int)] = [
            (6, 14, "episode-14", 26),
            (7, 15, "episode-14", 26),
            (7, 14, "episode-13", 26),
            (7, 14, "episode-14", 27)
        ]
        for (token, sessionID, episodeID, generation) in variants {
            XCTAssertFalse(identity.matches(
                currentToken: token,
                currentSessionID: sessionID,
                currentEpisodeID: episodeID,
                currentDanmakuGeneration: generation
            ))
        }
    }
}

final class StreamRangeRequestTransitionTests: XCTestCase {
    func testRangeOffsetsClassifyNearContiguousAndDiscontinuousPatterns() {
        XCTAssertEqual(StreamRangeRequestTransition.classify(delta: 0), .nearContiguous)
        XCTAssertEqual(StreamRangeRequestTransition.classify(delta: 64 * 1024), .nearContiguous)
        XCTAssertEqual(StreamRangeRequestTransition.classify(delta: 256 * 1024), .forwardGap)
        XCTAssertEqual(StreamRangeRequestTransition.classify(delta: -256 * 1024), .backwardOrOverlap)
    }
}

final class StreamCacheProgressTests: XCTestCase {
    func testCacheProgressDistinguishesPartialFromCompleteBody() {
        let partial = StreamCacheProgress(
            cachedBytes: 32 * 1024 * 1024,
            totalBytes: 80 * 1024 * 1024,
            targetBytes: 32 * 1024 * 1024
        )
        XCTAssertFalse(partial.isComplete)
        XCTAssertEqual(partial.fraction, 1.0, accuracy: 0.0001)

        let complete = StreamCacheProgress(
            cachedBytes: 12 * 1024 * 1024,
            totalBytes: 12 * 1024 * 1024,
            targetBytes: 32 * 1024 * 1024
        )
        XCTAssertTrue(complete.isComplete)
        XCTAssertEqual(complete.fraction, 1.0, accuracy: 0.0001)
    }

    func testCacheProgressClampsInvalidByteCounts() {
        let progress = StreamCacheProgress(cachedBytes: -1, totalBytes: 10, targetBytes: 20)
        XCTAssertEqual(progress.cachedBytes, 0)
        XCTAssertEqual(progress.targetBytes, 10)
        XCTAssertFalse(progress.isComplete)
    }
}

final class PlaybackLabConfigTests: XCTestCase {
    func testLegacyPlaybackLabSettingsDefaultBodyPrefetchToEnabled() throws {
        let json = """
        {
          "profile": "balanced",
          "prewarmEnabled": true,
          "delaySeconds": 3,
          "resourceDepth": 2,
          "ramLimitMiB": 128,
          "prefetchLimitMiB": 32
        }
        """
        let config = try JSONDecoder().decode(PlaybackLabConfig.self, from: Data(json.utf8))
        XCTAssertTrue(config.prewarmEnabled)
        XCTAssertTrue(config.mediaPrefetchEnabled)
        XCTAssertEqual(config.prefetchLimitMiB, 32)
    }

    func testBodyPrefetchSwitchRoundTrips() throws {
        var config = PlaybackLabConfig.preset(.balanced)
        config.mediaPrefetchEnabled = false
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(PlaybackLabConfig.self, from: data)
        XCTAssertFalse(decoded.mediaPrefetchEnabled)
    }
}

final class PlayerManagerPreviewWindowTests: XCTestCase {
    func testPreviewWindowContainsOnlyImmediateNeighbors() async {
        await MainActor.run {
            XCTAssertEqual(
                PlayerManager.episodePreviewWindowIndices(currentIndex: 0, episodeCount: 5),
                [0, 1]
            )
            XCTAssertEqual(
                PlayerManager.episodePreviewWindowIndices(currentIndex: 2, episodeCount: 5),
                [1, 2, 3]
            )
            XCTAssertEqual(
                PlayerManager.episodePreviewWindowIndices(currentIndex: 4, episodeCount: 5),
                [3, 4]
            )
            XCTAssertEqual(
                PlayerManager.episodePreviewWindowIndices(currentIndex: -1, episodeCount: 5),
                []
            )
            XCTAssertEqual(
                PlayerManager.episodePreviewWindowIndices(currentIndex: 0, episodeCount: 0),
                []
            )
        }
    }
}

final class AnonymousSDKSmokeTests: XCTestCase {
    func testAnonymousDiscoveryAgainstRealServiceWhenEnabled() async throws {
        guard ProcessInfo.processInfo.environment["OPENHONGGUO_ONLINE_TESTS"] == "1" else {
            throw XCTSkip("Set OPENHONGGUO_ONLINE_TESTS=1 to call the real anonymous SDK service.")
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("beixiaoguo-sdk-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = try OpenhongguoClient.create(profile: folder.appendingPathComponent("anonymous.json"))
        let page = try await client.discover()
        XCTAssertFalse(page.items.isEmpty, "Anonymous SDK discovery returned no items.")
        // Anonymous deployments may legitimately omit either ranking or
        // search suggestions. The smoke test verifies the endpoint succeeds
        // and the SDK decodes its response; empty optional sections are valid.
        _ = try await client.hotSearch()
    }
}


final class PlaybackSpeedFormatterTests: XCTestCase {
    func testBinaryFloatArtifactsRenderAsStableDecimalSpeeds() {
        XCTAssertEqual(PlaybackSpeedFormatter.text(Float(0.90000004)), "0.9×")
        XCTAssertEqual(PlaybackSpeedFormatter.text(Float(0.75)), "0.75×")
        XCTAssertEqual(PlaybackSpeedFormatter.text(Float(1.25)), "1.25×")
        XCTAssertEqual(PlaybackSpeedFormatter.text(Float(1.5)), "1.5×")
        XCTAssertEqual(PlaybackSpeedFormatter.text(Float(2.0)), "2×")
    }

    func testSliderValueIsCanonicalToHundredths() {
        XCTAssertEqual(PlaybackSpeedFormatter.decimalValue(Float(0.90000004)), 0.9, accuracy: 0.000001)
        XCTAssertEqual(PlaybackSpeedFormatter.decimalValue(Float(1.25)), 1.25, accuracy: 0.000001)
    }
}

final class PlayerManagerDoubleSpeedTests: XCTestCase {
    func testTemporaryHoldRestoresSelectedFiveTimesSpeed() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)
            manager.beginHold()
            XCTAssertEqual(manager.doubleSpeedState, .held)
            XCTAssertEqual(manager.speed, 2.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
            manager.endHold(direction: .none)
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
        }
    }
    func testUpLocksAndDownUnlocksWhilePreservingBaseSpeed() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)

            manager.beginHold()
            manager.endHold(direction: .down)
            XCTAssertEqual(manager.doubleSpeedState, .off, "Down must not lock an initially-unlocked hold.")
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)

            manager.beginHold()
            manager.endHold(direction: .up)
            XCTAssertEqual(manager.doubleSpeedState, .locked)
            XCTAssertEqual(manager.speed, 2.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)

            manager.beginHold()
            manager.endHold(direction: .none)
            XCTAssertEqual(manager.doubleSpeedState, .locked)
            manager.beginHold()
            manager.endHold(direction: .up)
            XCTAssertEqual(manager.doubleSpeedState, .locked)
            XCTAssertEqual(manager.speed, 2.0, accuracy: 0.001)

            manager.beginHold()
            manager.endHold(direction: .down)
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
        }
    }
    func testManualSpeedSelectionClearsLock() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)
            manager.beginHold()
            manager.endHold(direction: .up)
            manager.selectSpeed(3.0)
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 3.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 3.0, accuracy: 0.001)
        }
    }
    func testDismissRestoresBaseSpeedAndClearsLock() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            manager.selectSpeed(5.0)
            manager.beginHold()
            manager.endHold(direction: .up)
            manager.dismiss()
            XCTAssertEqual(manager.doubleSpeedState, .off)
            XCTAssertEqual(manager.speed, 5.0, accuracy: 0.001)
            XCTAssertEqual(manager.baseSpeed, 5.0, accuracy: 0.001)
        }
    }
}

final class PlaybackLabWindowConfigTests: XCTestCase {
    func testLegacyConfigDefaultsRetainedPreviousDepthToTwo() throws {
        let json = """
        {
          "profile": "balanced",
          "prewarmEnabled": true,
          "mediaPrefetchEnabled": true,
          "delaySeconds": 3,
          "resourceDepth": 2,
          "ramLimitMiB": 128,
          "prefetchLimitMiB": 32
        }
        """
        let config = try JSONDecoder().decode(PlaybackLabConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.retainedPreviousDepth, 2)
        XCTAssertEqual(config.resourceDepth, 2)
    }

    func testNormalizedClampsWindowRanges() {
        let raw = PlaybackLabConfig(
            delaySeconds: -5,
            retainedPreviousDepth: 9,
            resourceDepth: 20,
            ramLimitMiB: 1024,
            prefetchLimitMiB: 256
        ).normalized()
        XCTAssertEqual(raw.delaySeconds, 0)
        XCTAssertEqual(raw.retainedPreviousDepth, 3)
        XCTAssertEqual(raw.resourceDepth, 8)
        XCTAssertEqual(raw.ramLimitMiB, 512)
        XCTAssertEqual(raw.prefetchLimitMiB, 128)
    }

    func testPlayerManagerPublishesPrewarmChanges() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            var emissions = 0
            let token = manager.objectWillChange.sink { _ in emissions += 1 }
            defer { token.cancel() }
            manager.applyPlaybackLab(PlaybackLabConfig(retainedPreviousDepth: 2, resourceDepth: 5, ramLimitMiB: 192))
            XCTAssertGreaterThan(emissions, 0)
        }
    }
}

private final class LockedStringSamples: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    func append(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        values.append(value)
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private final class LockedInt64Samples: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64] = []

    func append(_ value: Int64) {
        lock.lock()
        defer { lock.unlock() }
        values.append(value)
    }

    func snapshot() -> [Int64] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

final class StreamLoaderRangePreloadTests: XCTestCase {
    private final class LocalRangeServer: @unchecked Sendable {
        enum Mode: Equatable {
            case normal206
            case failFirstWith500Then206
            case failSecondRequestWith500
            case delayFirstResponse
            case always200
        }

        let payload: Data
        let mode: Mode
        private let lock = NSLock()
        private var requestCount = 0
        private var listener: NWListener?
        private let queue = DispatchQueue(label: "beixiaoguo.test.range-server")
        private(set) var port: UInt16 = 0

        init(payload: Data, mode: Mode = .normal206) {
            self.payload = payload
            self.mode = mode
        }

        var totalRequests: Int {
            lock.lock()
            defer { lock.unlock() }
            return requestCount
        }

        func start() throws -> URL {
            let listener = try NWListener(using: .tcp, on: .any)
            let ready = DispatchSemaphore(value: 0)
            var startError: Error?

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.port = listener.port?.rawValue ?? 0
                    ready.signal()
                case .failed(let error):
                    startError = error
                    ready.signal()
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.start(queue: queue)
            self.listener = listener
            _ = ready.wait(timeout: .now() + 5)
            if let startError { throw startError }
            guard port > 0 else { throw NSError(domain: "LocalRangeServer", code: 1) }
            return URL(string: "http://127.0.0.1:\(port)/clip.mp4")!
        }

        func stop() {
            listener?.cancel()
            listener = nil
        }

        private func handle(_ connection: NWConnection) {
            connection.start(queue: queue)
            receiveHeader(on: connection, buffer: Data())
        }

        private func receiveHeader(on connection: NWConnection, buffer: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
                guard let self else { return }
                var next = buffer
                if let data { next.append(data) }
                if let range = next.range(of: Data("\r\n\r\n".utf8)) {
                    let headerText = String(decoding: next[..<range.lowerBound], as: UTF8.self)
                    self.respond(to: headerText, on: connection)
                    return
                }
                if isComplete || error != nil {
                    connection.cancel()
                    return
                }
                self.receiveHeader(on: connection, buffer: next)
            }
        }

        private func respond(to headerText: String, on connection: NWConnection) {
            lock.lock()
            requestCount += 1
            let currentRequest = requestCount
            lock.unlock()

            if (mode == .failFirstWith500Then206 && currentRequest == 1) ||
               (mode == .failSecondRequestWith500 && currentRequest == 2) {
                let res = Data("HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                connection.send(content: res, completion: .contentProcessed { _ in connection.cancel() })
                return
            }

            if mode == .delayFirstResponse && currentRequest == 1 {
                // Hold the prepare probe long enough for invalidate() to cancel
                // StreamLoader.prepareTask while a byte-count waiter is pending.
                Thread.sleep(forTimeInterval: 0.5)
            }

            if mode == .always200 {
                let head = Data("HTTP/1.1 200 OK\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n".utf8)
                var response = head
                response.append(payload)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                return
            }

            var start = 0
            var end = payload.count - 1
            for line in headerText.split(separator: "\r\n") {
                if line.lowercased().hasPrefix("range:") {
                    if let eq = line.firstIndex(of: "=") {
                        let rangePart = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                        let bounds = rangePart.split(separator: "-", omittingEmptySubsequences: false)
                        if let s = Int(bounds[0]) { start = s }
                        if bounds.count > 1, let e = Int(bounds[1]) { end = min(payload.count - 1, e) }
                    }
                }
            }

            let slice = payload[start...end]
            let head = Data(
                "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(end)/\(payload.count)\r\nContent-Length: \(slice.count)\r\nConnection: close\r\n\r\n".utf8
            )
            var response = head
            response.append(slice)
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    func testMP4ByteSourceReadsExactRandomRangesFromRAMBackedLoader() async throws {
        let total = 2_600_000
        let payload = Data((0..<total).map { UInt8($0 & 0xff) })
        let server = LocalRangeServer(payload: payload)
        let url = try server.start()
        defer { server.stop() }

        let configuration = URLSessionConfiguration.ephemeral
        let loader = StreamLoader(
            sources: [url],
            key: nil,
            configuration: configuration,
            useSharedFetchPool: false
        )
        defer { loader.invalidate() }

        let rangeEvents = LockedStringSamples()
        loader.setPlaybackRangeDiagnostics(enabled: true, onEvent: { rangeEvents.append($0) })
        let sourceSize = try await loader.byteCount()
        XCTAssertEqual(sourceSize, Int64(total))

        let offset = 180 * 1024
        let length = 48 * 1024
        let actual = try await loader.read(offset: Int64(offset), length: length)
        XCTAssertEqual(actual, payload.subdata(in: offset..<(offset + length)))

        // The file head is retained as the existing small RAM prefix. Reading
        // later ranges must not turn the whole media body into a retained copy.
        let prefixOffset = 1_024
        let prefixLength = 4_096
        let prefix = try await loader.read(offset: Int64(prefixOffset), length: prefixLength)
        XCTAssertEqual(prefix, payload.subdata(in: prefixOffset..<(prefixOffset + prefixLength)))
        let cachedPrefixBytes = await loader.preloaded()
        XCTAssertEqual(cachedPrefixBytes, 64 * 1024)
        XCTAssertGreaterThanOrEqual(server.totalRequests, 2)
        try await Task.sleep(nanoseconds: 1_150_000_000)
        XCTAssertTrue(rangeEvents.snapshot().contains { $0.contains("STREAM_RANGE") })
    }

    func testPreloadRetriesChunkOnBackupMirrorAfterPrimaryRangeFailure() async throws {
        let total = 200_000
        let data = Data((0..<total).map { UInt8($0 & 0xff) })
        let primary = LocalRangeServer(payload: data, mode: .failSecondRequestWith500)
        let backup = LocalRangeServer(payload: data)
        let primaryURL = try primary.start()
        let backupURL = try backup.start()
        defer { primary.stop(); backup.stop() }

        let loader = StreamLoader(sources: [primaryURL, backupURL], key: nil)
        defer { loader.invalidate() }
        let result: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
            loader.preload(128 * 1024, completion: { continuation.resume(returning: $0) })
        }
        let progress = try result.get()
        XCTAssertGreaterThanOrEqual(progress.cachedBytes, 128 * 1024)
        XCTAssertGreaterThanOrEqual(primary.totalRequests, 2)
        XCTAssertGreaterThan(backup.totalRequests, 0)
    }

    func testInvalidateCancelsInFlightPrepareTaskAndResolvesByteCountWaiter() async throws {
        let data = Data(repeating: 0x38, count: 256 * 1024)
        let server = LocalRangeServer(payload: data, mode: .delayFirstResponse)
        let url = try server.start()
        defer { server.stop() }

        let loader = StreamLoader(sources: [url], key: nil)
        let pendingSize = Task { try await loader.byteCount() }
        try await Task.sleep(nanoseconds: 50_000_000)
        loader.invalidate()
        do {
            _ = try await pendingSize.value
            XCTFail("invalidate() must cancel prepareTask and resolve waiting byteCount callers")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertGreaterThanOrEqual(server.totalRequests, 1)
    }

    func testInvalidateResolvesInFlightMemoryRangeRead() async throws {
        let data = Data(repeating: 0x53, count: 512 * 1024)
        let server = LocalRangeServer(payload: data, mode: .delayFirstResponse)
        let url = try server.start()
        defer { server.stop() }

        let loader = StreamLoader(sources: [url], key: nil)
        let pendingRead = Task { try await loader.read(offset: 128 * 1024, length: 128 * 1024) }
        try await Task.sleep(nanoseconds: 50_000_000)
        loader.invalidate()
        do {
            _ = try await pendingRead.value
            XCTFail("invalidate() must resolve in-flight range reads with CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertGreaterThanOrEqual(server.totalRequests, 1)
    }

    func testChunkedRangePreloadGrowsProgressAndReleasesCleanly() async throws {
        let total = 2_600_000 // ~2.5 MiB -> 64 KiB head + 3 chunks
        let data = Data((0..<total).map { UInt8($0 & 0xff) })
        let server = LocalRangeServer(payload: data)
        let url = try server.start()
        defer { server.stop() }

        let loader = StreamLoader(sources: [url], key: nil)
        defer { loader.invalidate() }

        let progressSamples = LockedInt64Samples()
        let result: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
            loader.preload(
                Int64(total),
                onProgress: { progress in progressSamples.append(progress.cachedBytes) },
                completion: { continuation.resume(returning: $0) }
            )
        }

        let finalProgress = try result.get()
        XCTAssertTrue(finalProgress.isComplete)
        XCTAssertEqual(finalProgress.cachedBytes, Int64(total))
        let samples = progressSamples.snapshot()
        XCTAssertGreaterThanOrEqual(samples.count, 3)
        XCTAssertEqual(samples, samples.sorted())
        let cachedBeforeRelease = await loader.preloaded()
        XCTAssertEqual(cachedBeforeRelease, total)

        loader.releasePreload()
        let cachedAfterRelease = await loader.preloaded()
        XCTAssertEqual(cachedAfterRelease, 64 * 1024)

        loader.invalidate()
        let cachedAfterInvalidate = await loader.preloaded()
        XCTAssertEqual(cachedAfterInvalidate, 0)
    }

    func testSoftPreloadFailureDoesNotPoisonRetry() async throws {
        let data = Data(repeating: 0x42, count: 200_000)
        let server = LocalRangeServer(payload: data, mode: .failFirstWith500Then206)
        let url = try server.start()
        defer { server.stop() }

        let loader = StreamLoader(sources: [url], key: nil)
        defer { loader.invalidate() }

        let first: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
            loader.preload(128 * 1024, completion: { continuation.resume(returning: $0) })
        }
        if case .success = first { XCTFail("Expected first 500 response to fail") }

        let second: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
            loader.preload(128 * 1024, completion: { continuation.resume(returning: $0) })
        }
        let progress = try second.get()
        XCTAssertEqual(progress.cachedBytes, 128 * 1024)
    }

    func testNonZeroOffsetRejects200WholeFileResponse() async throws {
        let data = Data(repeating: 0x11, count: 200_000)
        let server = LocalRangeServer(payload: data, mode: .always200)
        let url = try server.start()
        defer { server.stop() }

        let loader = StreamLoader(sources: [url], key: nil)
        defer { loader.invalidate() }

        let result: Result<StreamCacheProgress, Error> = await withCheckedContinuation { continuation in
            loader.preload(150_000, completion: { continuation.resume(returning: $0) })
        }
        if case .success = result {
            XCTFail("Expected non-zero chunk to reject HTTP 200 whole-file fallback")
        }
    }

    func testPlaybackLabEnginePolicyRoundTripsAndLegacySettingsDefaultToAutomatic() throws {
        let configured = PlaybackLabConfig(enginePolicy: .avPlayerOnly)
        let data = try JSONEncoder().encode(configured)
        let restored = try JSONDecoder().decode(PlaybackLabConfig.self, from: data)
        XCTAssertEqual(restored.enginePolicy, .avPlayerOnly)

        let legacy = Data(#"{"profile":"balanced"}"#.utf8)
        let migrated = try JSONDecoder().decode(PlaybackLabConfig.self, from: legacy)
        XCTAssertEqual(migrated.enginePolicy, .automatic)
    }

    func testFollowUpSeasonTitlesNormalizeAndRejectDifferentShows() {
        XCTAssertEqual(followUpSeasonNumber("持械入宋：第三季"), 3)
        XCTAssertEqual(followUpSeasonNumber("《持械入宋：第三季》"), 3)
        XCTAssertEqual(followUpSeasonNumber("持械入宋（第二季）"), 2)
        XCTAssertEqual(followUpSeasonNumber("持械入宋(2季)"), 2)
        XCTAssertEqual(followUpSeasonNumber("持械入宋 第 4 部"), 4)
        XCTAssertEqual(followUpSeasonNumber("持械入宋 第十二季"), 12)
        XCTAssertEqual(followUpRootTitle("持械入宋：第三季"), "持械入宋")
        XCTAssertEqual(followUpRootTitle("《持械入宋：第三季》"), "持械入宋")
        XCTAssertEqual(followUpRootTitle("持械入宋（第二季）"), "持械入宋")
        XCTAssertTrue(followUpSameSeriesTitle("持械入宋：第一季", "持械入宋 第三季"))
        XCTAssertTrue(followUpSameSeriesTitle("《持械入宋：第一季》", "持械入宋（第三季）"))
        XCTAssertTrue(followUpSameSeriesTitle("浅浅归聿", "浅浅归聿第二季"))
        XCTAssertFalse(followUpSameSeriesTitle("浅浅归聿", "浅浅归来第二季"))
        XCTAssertNil(followUpSeasonNumber("浅浅归聿"))
        XCTAssertNil(followUpSeasonNumber("长安四季"))
        XCTAssertNil(followUpSeasonNumber("花开两季"))
        XCTAssertNil(followUpSeasonNumber("大明六部"))
        XCTAssertNil(followUpSeasonNumber("持械入宋 第零季"))
    }

    func testFollowUpSnapshotRoundTripsSubscriptionsAndNoticeDeduplication() throws {
        let addedAt = Date(timeIntervalSince1970: 1_796_000_000)
        let checkedAt = Date(timeIntervalSince1970: 1_796_000_600)
        let item = FollowUp(
            seriesID: "root-id",
            title: "短剧名第一季",
            coverURL: "https://example.invalid/cover.jpg",
            seasons: [
                FollowUpSeason(seriesID: "root-id", title: "短剧名第一季", number: 1, episodeCount: 12),
                FollowUpSeason(seriesID: "next-id", title: "短剧名第二季", number: 2, episodeCount: 0)
            ],
            initialized: true,
            addedAt: addedAt,
            lastCheckedAt: checkedAt,
            lastDeepSearchAt: checkedAt
        )
        let notice = FollowUpNotice(
            key: "online:next-id",
            rootSeriesID: "root-id",
            targetSeriesID: "next-id",
            title: "短剧名第二季",
            message: "第二季已上线，共 8 集",
            createdAt: checkedAt
        )
        let snapshot = FollowUpSnapshot(
            items: [item],
            notices: [notice],
            seenNoticeKeys: ["online:next-id"],
            lastAnnouncementScanAt: checkedAt
        )

        let data = try JSONEncoder().encode(snapshot)
        let restored = try JSONDecoder().decode(FollowUpSnapshot.self, from: data)
        XCTAssertEqual(restored.items.count, 1)
        XCTAssertEqual(restored.items[0].seriesID, "root-id")
        XCTAssertEqual(restored.items[0].seasons.map(\.seriesID), ["root-id", "next-id"])
        XCTAssertEqual(restored.items[0].seasons[1].episodeCount, 0)
        XCTAssertEqual(restored.notices.map(\.key), ["online:next-id"])
        XCTAssertEqual(restored.seenNoticeKeys, ["online:next-id"])
        XCTAssertEqual(restored.lastAnnouncementScanAt?.timeIntervalSince1970 ?? 0, checkedAt.timeIntervalSince1970, accuracy: 0.001)
    }

    func testAVPlayerPiPStateUpdatesAndResetsOnDismiss() async {
        await MainActor.run {
            let manager = PlayerManager(client: nil)
            XCTAssertFalse(manager.isAVPlayerPiPActive)
            manager.setAVPlayerPictureInPictureActive(true)
            XCTAssertTrue(manager.isAVPlayerPiPActive)
            manager.dismiss()
            XCTAssertFalse(manager.isAVPlayerPiPActive)
        }
    }


    func testPlaybackLabConfigUsesClassicDefaultsForOldSavedJSONAndClampsTransitionValues() throws {
        let legacy = try JSONDecoder().decode(PlaybackLabConfig.self, from: Data("{}".utf8))
        XCTAssertEqual(legacy.transitionMode, .classic)
        XCTAssertEqual(legacy.queueLeadSeconds, 15)
        XCTAssertTrue(legacy.queueCrossSeason)
        XCTAssertEqual(legacy.relayLeadSeconds, 12)
        XCTAssertTrue(legacy.relayPrerenderFirstFrame)
        XCTAssertEqual(legacy.relayHandoffLeadMs, 40)
        XCTAssertFalse(legacy.suppressControlsOnAutoNext)

        let custom = PlaybackLabConfig(
            transitionMode: .dualRelay,
            queueLeadSeconds: -9,
            relayLeadSeconds: 99,
            relayHandoffLeadMs: 299
        ).normalized()
        XCTAssertEqual(custom.queueLeadSeconds, 0)
        XCTAssertEqual(custom.relayLeadSeconds, 60)
        XCTAssertEqual(custom.relayHandoffLeadMs, 290)
    }

    func testDiagnosticCenterKeepsIndependentBoundedDomainRings() async {
        await MainActor.run {
            let suite = "beixiaoguo.diag.test.rings"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            let center = DiagnosticCenter(defaults: defaults)
            center.applyPreset(.fullCapture)
            for index in 0..<260 {
                center.record(domain: .feed, level: .info, code: "FEED_TEST", message: "item=\(index)")
            }
            XCTAssertEqual(center.eventCount(for: .feed), 200)
            XCTAssertEqual(center.droppedCount(for: .feed), 60)
            XCTAssertEqual(center.eventCount(for: .handoff), 0)
            let report = center.exportReport(appVersion: "test", buildNumber: "0", snapshots: [])
            XCTAssertTrue(report.contains("[DOMAIN: feed] (150/200, dropped=60)"))
            XCTAssertTrue(report.contains("[DOMAIN: handoff] (0/0, dropped=0)"))
            defaults.removePersistentDomain(forName: suite)
        }
    }

    func testDiagnosticCompactFilteringAndDetailedRepeatedEventFolding() async {
        await MainActor.run {
            let suite = "beixiaoguo.diag.test.modes"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            let center = DiagnosticCenter(defaults: defaults)
            center.updateConfig(DiagnosticConfig(verbosity: .compact, enabledDomains: [.network]))
            center.record(domain: .network, level: .debug, code: "STREAM_RANGE", message: "requests=0", foldIdentical: true)
            XCTAssertEqual(center.eventCount(for: .network), 0)
            center.setVerbosity(.detailed)
            for _ in 0..<5 {
                center.record(domain: .network, level: .debug, code: "STREAM_RANGE", message: "requests=0", foldIdentical: true)
            }
            XCTAssertEqual(center.eventCount(for: .network), 1)
            let report = center.exportReport(appVersion: "test", buildNumber: "0", snapshots: [])
            XCTAssertTrue(report.contains("STREAM_RANGE requests=0 (×5)"))
            defaults.removePersistentDomain(forName: suite)
        }
    }

    func testDiagnosticReportPreservesUsefulURLAndTXTFieldsWithoutGlobalMasking() async {
        await MainActor.run {
            let suite = "beixiaoguo.diag.test.raw-fields"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            let center = DiagnosticCenter(defaults: defaults)
            center.updateConfig(DiagnosticConfig(verbosity: .detailed, enabledDomains: [.handoff]))
            let value = "service=Kaixinguo-9012 txt={deviceid=abc123,model=25102RKBEC} url=https://cdn.example/e.mp4?token=debug-value&quality=1080p"
            center.record(domain: .handoff, level: .debug, code: "HANDOFF_BROWSE_ITEM", message: value)
            let report = center.exportReport(appVersion: "test", buildNumber: "0", snapshots: [])
            XCTAssertTrue(report.contains("deviceid=abc123"))
            XCTAssertTrue(report.contains("model=25102RKBEC"))
            XCTAssertTrue(report.contains("token=debug-value"))
            XCTAssertTrue(report.contains("quality=1080p"))
            defaults.removePersistentDomain(forName: suite)
        }
    }

    func testDiagnosticConfigRoundTripsAndPresetsMatch() throws {
        let original = DiagnosticConfig(verbosity: .detailed, enabledDomains: [.handoff, .network, .decode])
        let data = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(DiagnosticConfig.self, from: data)
        XCTAssertEqual(restored, original)
        XCTAssertEqual(DiagnosticConfig.preset(.handoffDebug).enabledDomains, [.handoff])
        XCTAssertEqual(DiagnosticConfig.preset(.handoffDebug).verbosity, .detailed)
        XCTAssertEqual(DiagnosticConfig.preset(.playbackDecodeDebug).enabledDomains, [.playback, .decode, .network, .cache])
        XCTAssertEqual(DiagnosticConfig.preset(.fullCapture).enabledDomains, Set(DiagnosticDomain.allCases))
    }


    func testDiagnosticLegacyReplayPreservesOriginalTimestamp() async {
        await MainActor.run {
            let suite = "beixiaoguo.diag.test.legacy-ts"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            let center = DiagnosticCenter(defaults: defaults)
            center.updateConfig(DiagnosticConfig(verbosity: .detailed, enabledDomains: [.handoff]))
            let expectedDate = ISO8601DateFormatter().date(from: "2026-12-18T01:02:03Z")!
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = "HH:mm:ss.SSS"
            center.recordLegacyMessage("2026-12-18T01:02:03Z  接力接收状态：已广播")
            let report = center.exportReport(appVersion: "test", buildNumber: "0", snapshots: [])
            XCTAssertTrue(report.contains(formatter.string(from: expectedDate)))
            defaults.removePersistentDomain(forName: suite)
        }
    }
}
