import AudioToolbox
import CoreMedia
import XCTest
@testable import BeixiaoguoPlaybackCore

final class MP4AACSampleBufferFactoryTests: XCTestCase {
    private func esds(audioSpecificConfig: [UInt8]) -> Data {
        // ES descriptor -> DecoderConfig descriptor -> DecoderSpecificInfo.
        let decoderSpecificInfo: [UInt8] = [0x05, UInt8(audioSpecificConfig.count)] + audioSpecificConfig
        let decoderConfigPayload: [UInt8] =
            [0x40, 0x15] + [0x00, 0x00, 0x00] +
            [0x00, 0x00, 0x00, 0x00] +
            [0x00, 0x00, 0x00, 0x00] + decoderSpecificInfo
        let decoderConfig: [UInt8] =
            [0x04, UInt8(decoderConfigPayload.count)] + decoderConfigPayload
        let slConfig: [UInt8] = [0x06, 0x01, 0x02]
        let esPayload: [UInt8] = [0x00, 0x01, 0x00] + decoderConfig + slConfig
        let esDescriptor: [UInt8] = [0x03, UInt8(esPayload.count)] + esPayload
        return Data([0x00, 0x00, 0x00, 0x00] + esDescriptor)
    }

    private func description(_ config: [UInt8]) -> MP4SampleDescription {
        MP4SampleDescription(
            format: "mp4a",
            codecConfiguration: esds(audioSpecificConfig: config),
            dataReferenceIndex: 1
        )
    }

    private func sample() -> MP4IndexedSample {
        MP4IndexedSample(
            index: 0,
            offset: 128,
            size: 4,
            decodeTime: CMTime(value: 9_000, timescale: 48_000),
            presentationTime: CMTime(value: 9_024, timescale: 48_000),
            duration: CMTime(value: 1_024, timescale: 48_000),
            isSyncSample: true,
            isInPresentationRange: true
        )
    }

    func testParsesAACLC44100StereoAndPreservesSampleTimingAndPayload() throws {
        let factory = try MP4AACSampleBufferFactory(
            sampleDescription: description([0x12, 0x10])
        )
        XCTAssertEqual(factory.audioSpecificConfig.audioObjectType, 2)
        XCTAssertEqual(factory.audioSpecificConfig.sampleRate, 44_100)
        XCTAssertEqual(factory.audioSpecificConfig.channelCount, 2)

        let payload = Data([0x21, 0x10, 0x56, 0xE5])
        let sampleBuffer = try factory.makeSampleBuffer(
            payload: payload,
            indexedSample: sample()
        )

        XCTAssertEqual(CMSampleBufferGetNumSamples(sampleBuffer), 1)
        var packetDescriptionsPointer: UnsafePointer<AudioStreamPacketDescription>?
        var packetDescriptionsSize = 0
        let packetDescriptionsStatus = CMSampleBufferGetAudioStreamPacketDescriptionsPtr(
            sampleBuffer,
            packetDescriptionsPointerOut: &packetDescriptionsPointer,
            sizeOut: &packetDescriptionsSize
        )
        XCTAssertEqual(packetDescriptionsStatus, noErr)
        XCTAssertEqual(packetDescriptionsSize, MemoryLayout<AudioStreamPacketDescription>.size)
        let packetDescription = try XCTUnwrap(packetDescriptionsPointer).pointee
        XCTAssertEqual(packetDescription.mStartOffset, 0)
        XCTAssertEqual(packetDescription.mVariableFramesInPacket, 0)
        XCTAssertEqual(packetDescription.mDataByteSize, UInt32(payload.count))
        XCTAssertEqual(CMTimeCompare(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            sample().presentationTime
        ), 0)
        XCTAssertFalse(CMSampleBufferGetDecodeTimeStamp(sampleBuffer).isValid)
        XCTAssertEqual(CMTimeCompare(
            CMSampleBufferGetDuration(sampleBuffer),
            sample().duration
        ), 0)

        let blockBuffer = try XCTUnwrap(CMSampleBufferGetDataBuffer(sampleBuffer))
        XCTAssertEqual(CMBlockBufferGetDataLength(blockBuffer), payload.count)
        var copied = Data(count: payload.count)
        let copyStatus = copied.withUnsafeMutableBytes { destination in
            CMBlockBufferCopyDataBytes(
                blockBuffer,
                atOffset: 0,
                dataLength: payload.count,
                destination: destination.baseAddress!
            )
        }
        XCTAssertEqual(copyStatus, kCMBlockBufferNoErr)
        XCTAssertEqual(copied, payload)

        let streamDescription = try XCTUnwrap(
            CMAudioFormatDescriptionGetStreamBasicDescription(factory.formatDescription)?.pointee
        )
        XCTAssertEqual(streamDescription.mSampleRate, 44_100)
        XCTAssertEqual(streamDescription.mChannelsPerFrame, 2)
        XCTAssertEqual(streamDescription.mFramesPerPacket, 1_024)
    }

    func testMagicCookieRetainsCompleteESDescriptorAndConfiguresAudioConverter() throws {
        let esdsData = esds(audioSpecificConfig: [0x12, 0x10])
        let factory = try MP4AACSampleBufferFactory(
            sampleDescription: description([0x12, 0x10])
        )
        var magicCookieSize = 0
        let magicCookiePointer = try XCTUnwrap(
            CMAudioFormatDescriptionGetMagicCookie(
                factory.formatDescription,
                sizeOut: &magicCookieSize
            )
        )
        let magicCookie = Data(bytes: magicCookiePointer, count: magicCookieSize)
        XCTAssertEqual(magicCookie, Data(esdsData.dropFirst(4)))
        XCTAssertEqual(magicCookie.first, 0x03, "AAC ES_Descriptor must start with tag 0x03")

        var inputFormat = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 2,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1_024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        var outputFormat = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var converter: AudioConverterRef?
        let converterStatus = AudioConverterNew(&inputFormat, &outputFormat, &converter)
        guard converterStatus == noErr, let converter else {
            XCTFail("AudioConverterNew AAC-to-PCM failed with OSStatus \(converterStatus)")
            return
        }
        defer { AudioConverterDispose(converter) }

        let cookieStatus = magicCookie.withUnsafeBytes { bytes -> OSStatus in
            guard let baseAddress = bytes.baseAddress else { return kAudio_ParamError }
            return AudioConverterSetProperty(
                converter,
                kAudioConverterDecompressionMagicCookie,
                UInt32(magicCookie.count),
                baseAddress
            )
        }
        XCTAssertEqual(cookieStatus, noErr, "AudioConverter must accept the complete ES_Descriptor magic cookie")
    }

    func testAcceptsBoundedZeroPaddingAtEndOfAudioSpecificConfig() throws {
        let factory = try MP4AACSampleBufferFactory(
            sampleDescription: description([0x12, 0x10, 0x00])
        )
        XCTAssertEqual(factory.audioSpecificConfig.audioObjectType, 2)
        XCTAssertEqual(factory.audioSpecificConfig.sampleRate, 44_100)
        XCTAssertEqual(factory.audioSpecificConfig.channelCount, 2)
    }

    func testAACConfigurationErrorsIncludeAudioSpecificConfigHex() {
        XCTAssertThrowsError(
            try MP4AACSampleBufferFactory(sampleDescription: description([0xFF]))
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("FF"))
        }
    }

    func testParsesAACLC960SampleFramesFromGASpecificConfig() throws {
        let factory = try MP4AACSampleBufferFactory(
            sampleDescription: description([0x12, 0x14])
        )
        XCTAssertEqual(factory.audioSpecificConfig.framesPerPacket, 960)
        let streamDescription = try XCTUnwrap(
            CMAudioFormatDescriptionGetStreamBasicDescription(factory.formatDescription)?.pointee
        )
        XCTAssertEqual(streamDescription.mFramesPerPacket, 960)
    }

    func testRejectsNonAACAndMissingESDS() {
        XCTAssertThrowsError(try MP4AACSampleBufferFactory(
            sampleDescription: MP4SampleDescription(
                format: "avc1",
                codecConfiguration: nil,
                dataReferenceIndex: 1
            )
        ))
        XCTAssertThrowsError(try MP4AACSampleBufferFactory(
            sampleDescription: MP4SampleDescription(
                format: "mp4a",
                codecConfiguration: nil,
                dataReferenceIndex: 1
            )
        ))
    }

    func testRejectsHEAACObjectTypeAndUnsupportedPCEChannelLayout() {
        XCTAssertThrowsError(try MP4AACSampleBufferFactory(
            sampleDescription: description([0x2B, 0x92, 0x08])
        ))
        // objectType 2, sampleRate index 4, channelConfiguration 0.
        XCTAssertThrowsError(try MP4AACSampleBufferFactory(
            sampleDescription: description([0x12, 0x00])
        ))
    }

    func testRejectsMalformedDescriptorLengthAndEmptySample() throws {
        XCTAssertThrowsError(try MP4AACSampleBufferFactory(
            sampleDescription: MP4SampleDescription(
                format: "mp4a",
                codecConfiguration: Data([0x00, 0x00, 0x00, 0x00, 0x03, 0xFF]),
                dataReferenceIndex: 1
            )
        ))

        let factory = try MP4AACSampleBufferFactory(
            sampleDescription: description([0x12, 0x10])
        )
        XCTAssertThrowsError(try factory.makeSampleBuffer(payload: Data(), indexedSample: sample()))
    }
}
