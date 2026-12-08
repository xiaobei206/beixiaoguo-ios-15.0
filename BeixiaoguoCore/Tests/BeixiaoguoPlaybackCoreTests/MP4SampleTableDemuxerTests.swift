import CoreMedia
import CommonCrypto
import CENC
import XCTest
@testable import BeixiaoguoPlaybackCore

final class MP4SampleTableDemuxerTests: XCTestCase {
    private struct MemorySource: MP4ByteSource {
        let bytes: Data

        func byteCount() async throws -> Int64 { Int64(bytes.count) }

        func read(offset: Int64, length: Int) async throws -> Data {
            guard offset >= 0, length >= 0,
                  offset <= Int64(bytes.count),
                  Int64(length) <= Int64(bytes.count) - offset else {
                throw MP4ByteSourceError.rangeOutOfBounds
            }
            return bytes.subdata(in: Int(offset)..<(Int(offset) + length))
        }
    }

    func testCENCDecryptedProgressiveMP4IsAcceptedByTheRealDemuxer() async throws {
        let clearSamples = Data((0..<16).map { UInt8($0 & 0xff) })
        let key = (0..<16).map(UInt8.init)
        let ivs = (0..<4).map { sample in (0..<8).map { UInt8(sample * 8 + $0) } }
        var encryptedSamples = Data()
        for sample in 0..<4 {
            let clearSample = clearSamples.subdata(in: (sample * 4)..<(sample * 4 + 4))
            encryptedSamples.append(try Self.crypt(clearSample, iv: ivs[sample], key: key))
        }
        let protected = Self.progressiveMP4(
            chunkOffsetOverride: nil,
            samplePayload: encryptedSamples,
            use64BitChunkOffsets: false,
            includeSyncTable: true,
            compositionOffsets: nil,
            editList: [],
            protected: true
        )
        let layout = try await Layout.open(total: Int64(protected.data.count), key: key) { offset, count in
            Array(protected.data[Int(offset)..<Int(offset + count)])
        }
        XCTAssertTrue(layout.isProtected)
        var clearBytes = protected.data
        layout.decrypt(&clearBytes, at: 0)
        let demuxer = try await MP4SampleTableDemuxer.open(source: MemorySource(bytes: clearBytes))
        let video = try XCTUnwrap(demuxer.videoTrack)
        XCTAssertEqual(video.sampleDescription.format, "avc1")
        XCTAssertEqual(video.sampleDescription.codecConfiguration, Data([1, 100, 0, 31]))
        XCTAssertEqual(video.samples.count, 4)
        XCTAssertEqual(video.samples.map(\.offset), (0..<4).map { protected.mediaOffset + Int64($0 * 4) })
        let firstSample = try await demuxer.readSample(video.samples[0])
        let lastSample = try await demuxer.readSample(video.samples[3])
        XCTAssertEqual(firstSample, clearSamples.subdata(in: 0..<4))
        XCTAssertEqual(lastSample, clearSamples.subdata(in: 12..<16))
    }

    func testOpenRejectsFragmentedMP4BeforeCreatingAnIndex() async throws {
        let source = MemorySource(bytes: Self.box("moof", payload: Data()))
        do {
            _ = try await MP4SampleTableDemuxer.open(source: source)
            XCTFail("Expected fragmented MP4 to be rejected for AVPlayer fallback.")
        } catch {
            XCTAssertEqual(error as? MP4DemuxerError, .unsupportedFragmentedMP4)
        }
    }

    func testProgressiveSampleTablesMapBFramePTSSeekBackToSyncAndReadSampleBytes() async throws {
        let mediaBytes = Data((0..<16).map(UInt8.init))
        let file = Self.progressiveMP4(
            chunkOffsetOverride: nil,
            samplePayload: mediaBytes,
            use64BitChunkOffsets: false,
            includeSyncTable: true,
            compositionOffsets: [0, 2_000, -1_000, -1_000],
            editList: [(500, -1), (4_000, 0)]
        )
        let source = MemorySource(bytes: file.data)
        let demuxer = try await MP4SampleTableDemuxer.open(source: source)
        let track = try XCTUnwrap(demuxer.videoTrack)

        XCTAssertEqual(track.trackID, 1)
        XCTAssertEqual(track.mediaTimescale, 1_000)
        XCTAssertEqual(track.sampleDescription.format, "avc1")
        XCTAssertEqual(track.sampleDescription.codecConfiguration, Data([1, 100, 0, 31]))
        XCTAssertEqual(track.samples.count, 4)
        XCTAssertEqual(track.samples.map(\.offset), (0..<4).map { file.mediaOffset + Int64($0 * 4) })
        XCTAssertEqual(track.samples.map(\.isSyncSample), [true, false, false, false])
        XCTAssertEqual(track.samples.map(\.isInPresentationRange), [true, true, true, true])
        XCTAssertEqual(track.samples.map { $0.presentationTime.value }, [500, 3_500, 1_500, 2_500])

        let plan = try track.seekPlan(to: CMTime(value: 2_000, timescale: 1_000))
        XCTAssertEqual(plan.decodeStartSampleIndex, 0)
        XCTAssertEqual(plan.targetSampleIndex, 3)
        XCTAssertEqual(plan.targetPresentationTime.value, 2_500)
        XCTAssertEqual(plan.samplesToDecode.map(\.index), [0, 1, 2, 3])
        XCTAssertEqual(plan.discardDecodedFramesBefore.value, 2_500)

        let nearTailPlan = try track.seekPlan(to: CMTime(value: 4_000, timescale: 1_000))
        XCTAssertEqual(nearTailPlan.targetSampleIndex, 1)
        XCTAssertEqual(nearTailPlan.requestedTime.value, 4_000)
        XCTAssertEqual(nearTailPlan.targetPresentationTime.value, 3_500)
        XCTAssertEqual(nearTailPlan.discardDecodedFramesBefore.value, 3_500)
        XCTAssertThrowsError(try track.seekPlan(to: CMTime(value: 5_000, timescale: 1_000)))

        let sample = try await demuxer.readSample(track.samples[2])
        XCTAssertEqual(sample, mediaBytes.subdata(in: 8..<12))
    }

    func testTrackHeaderRotationParsesOrthogonalMatricesAndMarksOnlyZeroDegreesCustomSafe() async throws {
        for degrees in [0, 90, 180, 270] {
            let file = Self.progressiveMP4(
                chunkOffsetOverride: nil,
                samplePayload: Data(repeating: UInt8(degrees / 90), count: 16),
                use64BitChunkOffsets: false,
                includeSyncTable: false,
                compositionOffsets: nil,
                editList: [],
                rotationDegrees: degrees
            )
            let demuxer = try await MP4SampleTableDemuxer.open(source: MemorySource(bytes: file.data))
            let track = try XCTUnwrap(demuxer.videoTrack)
            XCTAssertEqual(track.rotationDegrees, degrees)
            XCTAssertEqual(track.supportsCustomVideoRendering, degrees == 0)
        }
    }

    func testCo64AndAbsentStssUseAllSamplesAsSync() async throws {
        let mediaBytes = Data(repeating: 0x7a, count: 16)
        let file = Self.progressiveMP4(
            chunkOffsetOverride: nil,
            samplePayload: mediaBytes,
            use64BitChunkOffsets: true,
            includeSyncTable: false,
            compositionOffsets: nil,
            editList: []
        )
        let demuxer = try await MP4SampleTableDemuxer.open(source: MemorySource(bytes: file.data))
        let track = try XCTUnwrap(demuxer.videoTrack)
        XCTAssertEqual(track.samples.map(\.isSyncSample), [true, true, true, true])
        let plan = try track.seekPlan(to: CMTime(value: 2_000, timescale: 1_000))
        XCTAssertEqual(plan.decodeStartSampleIndex, 2)
        XCTAssertEqual(plan.samplesToDecode.map(\.index), [2])
    }

    func testZeroDurationMediaEditSpansRemainingPresentation() async throws {
        let file = Self.progressiveMP4(
            chunkOffsetOverride: nil,
            samplePayload: Data(repeating: 0x4a, count: 16),
            use64BitChunkOffsets: false,
            includeSyncTable: false,
            compositionOffsets: nil,
            editList: [(0, 0)]
        )
        let demuxer = try await MP4SampleTableDemuxer.open(source: MemorySource(bytes: file.data))
        let track = try XCTUnwrap(demuxer.videoTrack)
        XCTAssertEqual(track.samples.map(\.isInPresentationRange), [true, true, true, true])
        let tail = try track.seekPlan(to: CMTime(value: 3_000, timescale: 1_000))
        XCTAssertEqual(tail.targetSampleIndex, 3)
    }

    func testTruncatedCompositionOffsetBoxIsRejectedBeforeReadingVersion() async throws {
        let file = Self.progressiveMP4(
            chunkOffsetOverride: nil,
            samplePayload: Data(repeating: 0x2f, count: 16),
            use64BitChunkOffsets: false,
            includeSyncTable: true,
            compositionOffsets: [0, 0, 0, 0],
            editList: []
        )
        var bytes = [UInt8](file.data)
        func findBoxType(_ type: String) -> Int? {
            let marker = Array(type.utf8)
            return bytes.indices.first { index in
                index + marker.count <= bytes.count &&
                Array(bytes[index..<(index + marker.count)]) == marker
            }
        }
        func boxSize(at start: Int) -> Int {
            Int(bytes[start..<start + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        }
        func writeSize(_ value: Int, at start: Int) {
            let v = UInt32(value)
            bytes.replaceSubrange(start..<(start + 4), with: [
                UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)
            ])
        }
        guard let typeOffset = findBoxType("ctts") else {
            XCTFail("Fixture is missing ctts")
            return
        }
        let cttsStart = typeOffset - 4
        let oldSize = boxSize(at: cttsStart)
        XCTAssertGreaterThan(oldSize, 12)
        let removedBytes = oldSize - 12
        let containingTypes = ["stbl", "minf", "mdia", "trak", "moov"]
        var parentStarts: [Int] = []
        for type in containingTypes {
            guard let parentTypeOffset = findBoxType(type) else {
                XCTFail("Fixture is missing \(type)")
                return
            }
            let parentStart = parentTypeOffset - 4
            let parentSize = boxSize(at: parentStart)
            if parentStart < cttsStart && parentStart + parentSize >= cttsStart + oldSize {
                parentStarts.append(parentStart)
            }
        }
        bytes.removeSubrange((cttsStart + 12)..<(cttsStart + oldSize))
        writeSize(12, at: cttsStart)
        for parentStart in parentStarts {
            writeSize(boxSize(at: parentStart) - removedBytes, at: parentStart)
        }
        do {
            _ = try await MP4SampleTableDemuxer.open(source: MemorySource(bytes: Data(bytes)))
            XCTFail("A ctts box with only its version/flags field must be rejected.")
        } catch {
            XCTAssertEqual(error as? MP4DemuxerError, .boxOutOfBounds(type: "ctts"))
        }
    }

    func testEditListExcludesSamplesBeyondItsMediaSegment() async throws {
        let file = Self.progressiveMP4(
            chunkOffsetOverride: nil,
            samplePayload: Data(repeating: 0x31, count: 16),
            use64BitChunkOffsets: false,
            includeSyncTable: false,
            compositionOffsets: nil,
            editList: [(1_500, 0)]
        )
        let demuxer = try await MP4SampleTableDemuxer.open(source: MemorySource(bytes: file.data))
        let track = try XCTUnwrap(demuxer.videoTrack)
        XCTAssertEqual(track.samples.map(\.isInPresentationRange), [true, true, false, false])
        XCTAssertThrowsError(try track.seekPlan(to: CMTime(value: 3_000, timescale: 1_000)))
    }

    func testSampleOffsetsOutsideMdatAreRejected() async throws {
        let file = Self.progressiveMP4(
            chunkOffsetOverride: 0,
            samplePayload: Data(repeating: 0x21, count: 16),
            use64BitChunkOffsets: false,
            includeSyncTable: true,
            compositionOffsets: nil,
            editList: []
        )
        do {
            _ = try await MP4SampleTableDemuxer.open(source: MemorySource(bytes: file.data))
            XCTFail("A sample offset pointing into ftyp/moov must be rejected.")
        } catch {
            XCTAssertEqual(error as? MP4DemuxerError, .sampleOutOfBounds(index: 0))
        }
    }

    private struct BuiltFile {
        let data: Data
        let mediaOffset: Int64
    }

    private static func progressiveMP4(
        chunkOffsetOverride: Int64?,
        samplePayload: Data,
        use64BitChunkOffsets: Bool,
        includeSyncTable: Bool,
        compositionOffsets: [Int32]?,
        editList: [(UInt32, Int32)],
        rotationDegrees: Int = 0,
        protected: Bool = false
    ) -> BuiltFile {
        let ftyp = box("ftyp", payload: Data([105, 115, 111, 109, 0, 0, 0, 0, 105, 115, 111, 109]))
        let placeholderMoov = makeMovieBox(
            chunkOffset: 0,
            use64BitChunkOffsets: use64BitChunkOffsets,
            includeSyncTable: includeSyncTable,
            compositionOffsets: compositionOffsets,
            editList: editList,
            rotationDegrees: rotationDegrees,
            protected: protected
        )
        let mediaOffset = Int64(ftyp.count + placeholderMoov.count + 8)
        let actualChunkOffset = chunkOffsetOverride ?? mediaOffset
        let moov = makeMovieBox(
            chunkOffset: actualChunkOffset,
            use64BitChunkOffsets: use64BitChunkOffsets,
            includeSyncTable: includeSyncTable,
            compositionOffsets: compositionOffsets,
            editList: editList,
            rotationDegrees: rotationDegrees,
            protected: protected
        )

        var file = ftyp
        file.append(moov)
        file.append(box("mdat", payload: samplePayload))
        return BuiltFile(data: file, mediaOffset: mediaOffset)
    }

    private static func makeMovieBox(
        chunkOffset: Int64,
        use64BitChunkOffsets: Bool,
        includeSyncTable: Bool,
        compositionOffsets: [Int32]?,
        editList: [(UInt32, Int32)],
        rotationDegrees: Int,
        protected: Bool
    ) -> Data {
        let mvhd = box("mvhd", payload: fullBox() + be32(0) + be32(0) + be32(1_000) + be32(4_000))
        var tkhdPayload = fullBox()
        tkhdPayload.append(be32(0)) // creation time
        tkhdPayload.append(be32(0)) // modification time
        tkhdPayload.append(be32(1)) // track ID
        tkhdPayload.append(be32(0)) // reserved
        tkhdPayload.append(be32(4_000)) // duration
        tkhdPayload.append(Data(repeating: 0, count: 8))
        tkhdPayload.append(be16(0)) // layer
        tkhdPayload.append(be16(0)) // alternate group
        tkhdPayload.append(be16(0)) // volume
        tkhdPayload.append(be16(0)) // reserved
        tkhdPayload.append(contentsOf: Self.trackMatrix(rotationDegrees: rotationDegrees))
        tkhdPayload.append(be32(0)) // width
        tkhdPayload.append(be32(0)) // height
        let tkhd = box("tkhd", payload: tkhdPayload)
        let mdhd = box("mdhd", payload: fullBox() + be32(0) + be32(0) + be32(1_000) + be32(4_000))
        let hdlr = box("hdlr", payload: fullBox() + be32(0) + Data("vide".utf8) + Data(repeating: 0, count: 12))

        var visualEntryPayload = Data(repeating: 0, count: 78)
        visualEntryPayload[7] = 1 // data_reference_index
        visualEntryPayload.append(box("avcC", payload: Data([1, 100, 0, 31])))
        if protected {
            let frma = box("frma", payload: Data("avc1".utf8))
            let schm = box("schm", payload: fullBox() + Data("cenc".utf8) + be32(0x0001_0000))
            var tencPayload = fullBox()
            tencPayload.append(contentsOf: [0, 0, 1, 8])
            tencPayload.append(Data(repeating: 0x5a, count: 16))
            let tenc = box("tenc", payload: tencPayload)
            let sinf = box("sinf", payload: frma + schm + box("schi", payload: tenc))
            visualEntryPayload.append(sinf)
        }
        let sampleEntry = box(protected ? "encv" : "avc1", payload: visualEntryPayload)
        let stsd = box("stsd", payload: fullBox() + be32(1) + sampleEntry)

        let stts = box("stts", payload: fullBox() + be32(1) + be32(4) + be32(1_000))
        let ctts: Data
        if let compositionOffsets {
            var entries = fullBox(version: 1) + be32(UInt32(compositionOffsets.count))
            for offset in compositionOffsets {
                entries.append(be32(1))
                entries.append(be32(UInt32(bitPattern: offset)))
            }
            ctts = box("ctts", payload: entries)
        } else {
            ctts = Data()
        }

        let stss: Data
        if includeSyncTable {
            stss = box("stss", payload: fullBox() + be32(1) + be32(1))
        } else {
            stss = Data()
        }

        var stszPayload = fullBox() + be32(0) + be32(4)
        for _ in 0..<4 { stszPayload.append(be32(4)) }
        let stsz = box("stsz", payload: stszPayload)
        let stsc = box("stsc", payload: fullBox() + be32(1) + be32(1) + be32(4) + be32(1))

        var offsetPayload = fullBox() + be32(1)
        if use64BitChunkOffsets {
            offsetPayload.append(be64(UInt64(chunkOffset)))
        } else {
            offsetPayload.append(be32(UInt32(chunkOffset)))
        }
        let chunkOffsets = box(use64BitChunkOffsets ? "co64" : "stco", payload: offsetPayload)

        var senc: Data
        if protected {
            var sencPayload = fullBox() + be32(4)
            for sample in 0..<4 {
                sencPayload.append(contentsOf: (0..<8).map { UInt8(sample * 8 + $0) })
            }
            senc = box("senc", payload: sencPayload)
        } else {
            senc = Data()
        }
        var stblPayload = Data()
        stblPayload.append(stsd)
        stblPayload.append(stts)
        stblPayload.append(ctts)
        stblPayload.append(stss)
        stblPayload.append(stsz)
        stblPayload.append(stsc)
        stblPayload.append(chunkOffsets)
        stblPayload.append(senc)
        let minf = box("minf", payload: box("stbl", payload: stblPayload))
        let mdia = box("mdia", payload: mdhd + hdlr + minf)

        var editPayload = fullBox() + be32(UInt32(editList.count))
        for (duration, mediaTime) in editList {
            editPayload.append(be32(duration))
            editPayload.append(be32(UInt32(bitPattern: mediaTime)))
            editPayload.append(be16(1))
            editPayload.append(be16(0))
        }
        let edts = editList.isEmpty ? Data() : box("edts", payload: box("elst", payload: editPayload))
        let trak = box("trak", payload: tkhd + edts + mdia)
        return box("moov", payload: mvhd + trak)
    }

    private static func trackMatrix(rotationDegrees: Int) -> Data {
        let a: Int32
        let b: Int32
        let c: Int32
        let d: Int32
        switch rotationDegrees {
        case 0: (a, b, c, d) = (0x0001_0000, 0, 0, 0x0001_0000)
        case 90: (a, b, c, d) = (0, 0x0001_0000, -0x0001_0000, 0)
        case 180: (a, b, c, d) = (-0x0001_0000, 0, 0, -0x0001_0000)
        case 270: (a, b, c, d) = (0, -0x0001_0000, 0x0001_0000, 0)
        default: fatalError("test fixture supports only orthogonal rotations")
        }
        let values: [Int32] = [a, b, 0, c, d, 0, 0, 0, 0x4000_0000]
        return values.reduce(into: Data()) { data, value in
            data.append(be32(UInt32(bitPattern: value)))
        }
    }

    private static func crypt(_ input: Data, iv: [UInt8], key: [UInt8]) throws -> Data {
        var cryptor: CCCryptorRef?
        let counterIV = iv + [UInt8](repeating: 0, count: 8)
        let createStatus = CCCryptorCreateWithMode(
            CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
            CCPadding(ccNoPadding), counterIV, key, key.count, nil, 0, 0,
            CCModeOptions(kCCModeOptionCTR_BE), &cryptor
        )
        guard createStatus == kCCSuccess, let cryptor else {
            throw NSError(domain: "CENCFixture", code: Int(createStatus))
        }
        defer { CCCryptorRelease(cryptor) }
        var output = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        let inputBytes = [UInt8](input)
        let status = CCCryptorUpdate(cryptor, inputBytes, inputBytes.count, &output, output.count, &moved)
        guard status == kCCSuccess, moved == input.count else {
            throw NSError(domain: "CENCFixture", code: Int(status))
        }
        return Data(output)
    }

    private static func fullBox(version: UInt8 = 0) -> Data {
        Data([version, 0, 0, 0])
    }

    private static func box(_ type: String, payload: Data) -> Data {
        var result = be32(UInt32(payload.count + 8))
        result.append(Data(type.utf8))
        result.append(payload)
        return result
    }

    private static func be16(_ value: UInt16) -> Data {
        Data([UInt8(value >> 8), UInt8(value & 0xff)])
    }

    private static func be32(_ value: UInt32) -> Data {
        Data([
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff)
        ])
    }

    private static func be64(_ value: UInt64) -> Data {
        be32(UInt32(value >> 32)) + be32(UInt32(value & 0xffff_ffff))
    }
}
