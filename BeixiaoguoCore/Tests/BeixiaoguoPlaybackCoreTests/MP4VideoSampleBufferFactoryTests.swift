import XCTest
@testable import BeixiaoguoPlaybackCore

final class MP4VideoSampleBufferFactoryTests: XCTestCase {
    private func sampleDescription(_ format: String, config: Data?) -> MP4SampleDescription {
        MP4SampleDescription(format: format, codecConfiguration: config, dataReferenceIndex: 1)
    }

    func testParsesAVCParameterSetsAndValidatesLengthPrefixedAccessUnit() throws {
        let avcC = Data([
            1, 100, 0, 31, 0xff, 0xe1,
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
        var hvcC = Data(repeating: 0, count: 23)
        hvcC[0] = 1
        hvcC[21] = 0xff
        hvcC[22] = 3
        hvcC.append(contentsOf: [32, 0, 1, 0, 2, 0x40, 0x01])
        hvcC.append(contentsOf: [33, 0, 1, 0, 2, 0x42, 0x01])
        hvcC.append(contentsOf: [34, 0, 1, 0, 2, 0x44, 0x01])

        let config = try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("hvc1", config: hvcC))
        XCTAssertEqual(config.codec, "hevc")
        XCTAssertEqual(config.nalUnitHeaderLength, 4)
        XCTAssertEqual(config.parameterSets.count, 3)
        XCTAssertNoThrow(try config.validateAccessUnit(Data([0, 0, 0, 2, 0x26, 0x01])))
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
        hvcC[21] = 0xff
        hvcC[22] = 2
        hvcC.append(contentsOf: [33, 0, 1, 0, 2, 0x42, 0x01])
        hvcC.append(contentsOf: [34, 0, 1, 0, 2, 0x44, 0x01])
        XCTAssertThrowsError(try MP4VideoCodecConfiguration(sampleDescription: sampleDescription("hvc1", config: hvcC)))
    }
}
