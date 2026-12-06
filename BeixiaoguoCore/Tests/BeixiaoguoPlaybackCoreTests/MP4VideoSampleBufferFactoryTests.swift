import XCTest
@testable import BeixiaoguoPlaybackCore

final class MP4VideoSampleBufferFactoryTests: XCTestCase {
    private func sampleDescription(_ format: String, config: Data?) -> MP4SampleDescription {
        MP4SampleDescription(format: format, codecConfiguration: config, dataReferenceIndex: 1)
    }

    private func hevcConfiguration(
        lengthAndTemporalByte: UInt8,
        includeNonParameterSetArrays: Bool = false
    ) -> Data {
        var hvcC = Data(repeating: 0, count: 23)
        hvcC[0] = 1
        hvcC[21] = lengthAndTemporalByte
        hvcC[22] = includeNonParameterSetArrays ? 5 : 3

        if includeNonParameterSetArrays {
            // Non-parameter-set payload headers do not match declared SEI
            // array types: they must be skipped by length, not type-checked.
            hvcC.append(contentsOf: [39, 0, 1, 0, 2, 0x4a, 0x01])
            hvcC.append(contentsOf: [40, 0, 1, 0, 2, 0x4e, 0x01])
        }
        hvcC.append(contentsOf: [32, 0, 1, 0, 2, 0x40, 0x01])
        hvcC.append(contentsOf: [33, 0, 1, 0, 2, 0x42, 0x01])
        hvcC.append(contentsOf: [34, 0, 1, 0, 2, 0x44, 0x01])
        return hvcC
    }

    func testParsesAVCParameterSetsAndValidatesLengthPrefixedAccessUnit() throws {
        // Some third-party muxers clear the nominal reserved bits.
        let avcC = Data([
            1, 100, 0, 31, 0x03, 0x01,
            0, 2, 0x67, 0x64,
            1, 0, 2, 0x68, 0xee
        ])
        let config = try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("avc1", config: avcC))
        XCTAssertEqual(config.codec, "h264")
        XCTAssertEqual(config.nalUnitHeaderLength, 4)
        XCTAssertEqual(config.parameterSets, [Data([0x67, 0x64]), Data([0x68, 0xee])])
        XCTAssertNoThrow(try config.validateAccessUnit(Data([0, 0, 0, 2, 0x65, 0x88])))
        XCTAssertThrowsError(try config.validateAccessUnit(Data([0, 0, 0, 4, 0x65, 0x88])))
    }

    func testParsesHEVCVpsSpsPpsAndValidatesAccessUnit() throws {
        let hvcC = hevcConfiguration(lengthAndTemporalByte: 0x0F)
        let config = try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("hvc1", config: hvcC))
        XCTAssertEqual(config.codec, "hevc")
        XCTAssertEqual(config.nalUnitHeaderLength, 4)
        XCTAssertEqual(config.parameterSets.count, 3)
        XCTAssertNoThrow(try config.validateAccessUnit(Data([0, 0, 0, 2, 0x26, 0x01])))
    }

    func testAcceptsRealHEVCTemporalHeaderFieldValuesAndSkipsSEIByLength() throws {
        for headerByte in [UInt8(0x0F), UInt8(0x07), UInt8(0x4F)] {
            let hvcC = hevcConfiguration(
                lengthAndTemporalByte: headerByte,
                includeNonParameterSetArrays: true
            )
            let config = try MP4VideoCodecConfiguration(
                sampleDescription: sampleDescription("hvc1", config: hvcC)
            )
            XCTAssertEqual(config.nalUnitHeaderLength, 4, "hvcC[21]=0x\(String(headerByte, radix: 16))")
            XCTAssertEqual(config.parameterSets.count, 3)
        }
    }

    func testAcceptsAVCConfigurationWithZeroReservedBits() throws {
        let avcC = Data([
            1, 100, 0, 31, 0x03, 0x01,
            0, 2, 0x67, 0x64,
            1, 0, 2, 0x68, 0xee
        ])
        XCTAssertNoThrow(try MP4VideoCodecConfiguration(
            sampleDescription: sampleDescription("avc3", config: avcC)
        ))
    }

    func testMalformedCodecConfigurationDescriptionIncludesDiagnosticContext() {
        let malformed = Data([1, 2, 3])
        do {
            _ = try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("avc1", config: malformed))
            XCTFail("Expected malformed AVC configuration to be rejected.")
        } catch let error as MP4VideoSampleBufferError {
            let description = error.errorDescription ?? ""
            XCTAssertTrue(description.contains("format=avcC[avc1]"))
            XCTAssertTrue(description.contains("configuration.count=3"))
            XCTAssertTrue(description.contains("reason="))
            XCTAssertTrue(description.contains("first 32 bytes hex=01 02 03"))
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testRejectsUnsupportedNALLengthWidthAndMalformedConfiguration() {
        let threeByteLengthAVCC = Data([1, 100, 0, 31, 0xfe, 0xe1, 0, 2, 0x67, 0x64, 1, 0, 2, 0x68, 0xee])
        XCTAssertThrowsError(try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("avc1", config: threeByteLengthAVCC)))
        XCTAssertThrowsError(try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("avc1", config: Data([1, 2, 3]))))
        XCTAssertThrowsError(try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("av01", config: Data())))
    }

    func testHEVCConfigurationRequiresVpsSpsAndPps() {
        var hvcC = Data(repeating: 0, count: 23)
        hvcC[0] = 1
        hvcC[21] = 0x0F
        hvcC[22] = 2
        hvcC.append(contentsOf: [33, 0, 1, 0, 2, 0x42, 0x01])
        hvcC.append(contentsOf: [34, 0, 1, 0, 2, 0x44, 0x01])
        XCTAssertThrowsError(try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("hvc1", config: hvcC)))
    }
}
