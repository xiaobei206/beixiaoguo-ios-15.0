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

    func testOpenRejectsFragmentedMP4BeforeCreatingAnIndex() async throws {
        let data = Self.box("moof", payload: Data())
        let demuxer = MP4DemuxerError.unsupportedFragmentedMP4
        let source = MemorySource(bytes: data)
        do {
            _ = try await MP4SampleTableDemuxer.open(source: source)
            XCTFail("Expected fragmented MP4 to be rejected for AVPlayer fallback.")
        } catch {
            XCTAssertEqual(error as? MP4DemuxerError, demuxer)
        }
    }

    private static func box(_ type: String, payload: Data) -> Data {
        var result = Data()
        result.appendBE32(UInt32(payload.count + 8))
        result.append(contentsOf: type.utf8)
        result.append(payload)
        return result
    }
}

private extension Data {
    mutating func appendBE32(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8(value & 0xff))
    }
}
