import CoreMedia
import Foundation

public enum MP4VideoSampleBufferError: Error, Equatable, LocalizedError {
    case unsupportedCodec(String)
    case missingCodecConfiguration
    case malformedCodecConfiguration
    case unsupportedNALLengthSize(Int)
    case malformedAccessUnit
    case sampleSizeMismatch(expected: Int, actual: Int)
    case blockBufferCreationFailed(OSStatus)
    case blockBufferCopyFailed(OSStatus)
    case sampleBufferCreationFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedCodec(codec):
            return "Unsupported MP4 video sample entry: \(codec)."
        case .missingCodecConfiguration:
            return "The MP4 video sample entry has no decoder configuration."
        case .malformedCodecConfiguration:
            return "The MP4 AVCDecoderConfigurationRecord or HEVCDecoderConfigurationRecord is malformed."
        case let .unsupportedNALLengthSize(size):
            return "The MP4 NAL length field size \(size) is unsupported; expected 1, 2, or 4 bytes."
        case .malformedAccessUnit:
            return "The compressed MP4 access unit contains an invalid length-prefixed NAL unit."
        case let .sampleSizeMismatch(expected, actual):
            return "The sample payload size does not match the MP4 index (expected \(expected), got \(actual))."
        case let .blockBufferCreationFailed(status):
            return "CMBlockBuffer creation failed with OSStatus \(status)."
        case let .blockBufferCopyFailed(status):
            return "CMBlockBuffer copy failed with OSStatus \(status)."
        case let .sampleBufferCreationFailed(status):
            return "CMSampleBuffer creation failed with OSStatus \(status)."
        }
    }
}

/// Decoder configuration extracted from avcC or hvcC. It retains only the
/// VPS/SPS/PPS parameter sets needed to create a CoreMedia format description.
public struct MP4VideoCodecConfiguration: Equatable {
    public let codec: String
    public let nalUnitHeaderLength: Int
    public let parameterSets: [Data]

    public init(sampleDescription: MP4SampleDescription) throws {
        guard let configuration = sampleDescription.codecConfiguration else {
            throw MP4VideoSampleBufferError.missingCodecConfiguration
        }

        switch sampleDescription.format {
        case "avc1", "avc3":
            codec = "h264"
            (nalUnitHeaderLength, parameterSets) = try Self.parseAVCConfiguration(configuration)
        case "hvc1", "hev1":
            codec = "hevc"
            (nalUnitHeaderLength, parameterSets) = try Self.parseHEVCConfiguration(configuration)
        default:
            throw MP4VideoSampleBufferError.unsupportedCodec(sampleDescription.format)
        }
    }

    /// Checks that an MP4 length-prefixed access unit is complete. The
    /// original bytes remain unchanged for VideoToolbox submission.
    public func validateAccessUnit(_ data: Data) throws {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { throw MP4VideoSampleBufferError.malformedAccessUnit }

        var offset = 0
        var nalCount = 0
        while offset < bytes.count {
            guard bytes.count - offset >= nalUnitHeaderLength else {
                throw MP4VideoSampleBufferError.malformedAccessUnit
            }
            var nalSize = 0
            for byte in bytes[offset..<(offset + nalUnitHeaderLength)] {
                nalSize = (nalSize << 8) | Int(byte)
            }
            offset += nalUnitHeaderLength

            let minimumNALHeaderSize = codec == "hevc" ? 2 : 1
            guard nalSize >= minimumNALHeaderSize,
                  nalSize <= bytes.count - offset else {
                throw MP4VideoSampleBufferError.malformedAccessUnit
            }
            offset += nalSize
            nalCount += 1
        }
        guard nalCount > 0, offset == bytes.count else {
            throw MP4VideoSampleBufferError.malformedAccessUnit
        }
    }

    private static func parseAVCConfiguration(_ data: Data) throws -> (Int, [Data]) {
        let bytes = [UInt8](data)
        guard bytes.count >= 7, bytes[0] == 1,
              bytes[4] & 0xfc == 0xfc,
              bytes[5] & 0xe0 == 0xe0 else {
            throw MP4VideoSampleBufferError.malformedCodecConfiguration
        }

        let lengthSize = Int(bytes[4] & 0x03) + 1
        guard [1, 2, 4].contains(lengthSize) else {
            throw MP4VideoSampleBufferError.unsupportedNALLengthSize(lengthSize)
        }

        var offset = 6
        let spsCount = Int(bytes[5] & 0x1f)
        guard spsCount > 0 else { throw MP4VideoSampleBufferError.malformedCodecConfiguration }
        var parameterSets: [Data] = []
        parameterSets.reserveCapacity(spsCount + 2)

        for _ in 0..<spsCount {
            let nal = try readLengthPrefixedNAL(bytes, offset: &offset, minimumSize: 1)
            guard nal[0] & 0x1f == 7 else {
                throw MP4VideoSampleBufferError.malformedCodecConfiguration
            }
            parameterSets.append(nal)
        }

        guard offset < bytes.count else { throw MP4VideoSampleBufferError.malformedCodecConfiguration }
        let ppsCount = Int(bytes[offset])
        offset += 1
        guard ppsCount > 0 else { throw MP4VideoSampleBufferError.malformedCodecConfiguration }

        for _ in 0..<ppsCount {
            let nal = try readLengthPrefixedNAL(bytes, offset: &offset, minimumSize: 1)
            guard nal[0] & 0x1f == 8 else {
                throw MP4VideoSampleBufferError.malformedCodecConfiguration
            }
            parameterSets.append(nal)
        }

        return (lengthSize, parameterSets)
    }

    private static func parseHEVCConfiguration(_ data: Data) throws -> (Int, [Data]) {
        let bytes = [UInt8](data)
        guard bytes.count >= 23, bytes[0] == 1,
              bytes[21] & 0xfc == 0xfc else {
            throw MP4VideoSampleBufferError.malformedCodecConfiguration
        }

        let lengthSize = Int(bytes[21] & 0x03) + 1
        guard [1, 2, 4].contains(lengthSize) else {
            throw MP4VideoSampleBufferError.unsupportedNALLengthSize(lengthSize)
        }

        let arrayCount = Int(bytes[22])
        var offset = 23
        var vps: [Data] = []
        var sps: [Data] = []
        var pps: [Data] = []

        for _ in 0..<arrayCount {
            guard offset + 3 <= bytes.count else {
                throw MP4VideoSampleBufferError.malformedCodecConfiguration
            }
            let nalType = Int(bytes[offset] & 0x3f)
            offset += 1
            let count = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
            offset += 2

            for _ in 0..<count {
                let nal = try readLengthPrefixedNAL(bytes, offset: &offset, minimumSize: 2)
                let actualType = Int((nal[0] >> 1) & 0x3f)
                guard actualType == nalType else {
                    throw MP4VideoSampleBufferError.malformedCodecConfiguration
                }
                switch nalType {
                case 32: vps.append(nal)
                case 33: sps.append(nal)
                case 34: pps.append(nal)
                default: break
                }
            }
        }

        guard !vps.isEmpty, !sps.isEmpty, !pps.isEmpty else {
            throw MP4VideoSampleBufferError.malformedCodecConfiguration
        }
        return (lengthSize, vps + sps + pps)
    }

    private static func readLengthPrefixedNAL(
        _ bytes: [UInt8],
        offset: inout Int,
        minimumSize: Int
    ) throws -> Data {
        guard offset <= bytes.count - 2 else {
            throw MP4VideoSampleBufferError.malformedCodecConfiguration
        }
        let length = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        offset += 2
        guard length >= minimumSize, length <= bytes.count - offset else {
            throw MP4VideoSampleBufferError.malformedCodecConfiguration
        }
        let result = Data(bytes[offset..<(offset + length)])
        offset += length
        return result
    }
}

/// Produces the compressed CMSampleBuffers consumed by VideoToolbox. Timing
/// preserves demuxed DTS, PTS and duration; decode submission order remains
/// the caller's responsibility.
public final class MP4VideoSampleBufferFactory {
    public let codecConfiguration: MP4VideoCodecConfiguration
    public let formatDescription: CMFormatDescription

    public init(sampleDescription: MP4SampleDescription) throws {
        let configuration = try MP4VideoCodecConfiguration(sampleDescription: sampleDescription)
        codecConfiguration = configuration
        formatDescription = try Self.createFormatDescription(configuration)
    }

    public func makeSampleBuffer(
        payload: Data,
        indexedSample: MP4IndexedSample
    ) throws -> CMSampleBuffer {
        guard payload.count == indexedSample.size else {
            throw MP4VideoSampleBufferError.sampleSizeMismatch(
                expected: indexedSample.size,
                actual: payload.count
            )
        }
        try codecConfiguration.validateAccessUnit(payload)
        guard indexedSample.decodeTime.isNumeric,
              indexedSample.presentationTime.isNumeric,
              indexedSample.duration.isNumeric,
              indexedSample.duration.value > 0 else {
            throw MP4VideoSampleBufferError.malformedAccessUnit
        }

        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: payload.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: payload.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == noErr, let blockBuffer else {
            throw MP4VideoSampleBufferError.blockBufferCreationFailed(createStatus)
        }

        let copyStatus = payload.withUnsafeBytes { bytes -> OSStatus in
            guard let baseAddress = bytes.baseAddress else { return -50 }
            return CMBlockBufferReplaceDataBytes(
                with: baseAddress,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: payload.count
            )
        }
        guard copyStatus == noErr else {
            throw MP4VideoSampleBufferError.blockBufferCopyFailed(copyStatus)
        }

        var timing = CMSampleTimingInfo(
            duration: indexedSample.duration,
            presentationTimeStamp: indexedSample.presentationTime,
            decodeTimeStamp: indexedSample.decodeTime
        )
        var sampleSize = payload.count
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = withUnsafePointer(to: &timing) { timingPointer in
            withUnsafePointer(to: &sampleSize) { sizePointer in
                CMSampleBufferCreateReady(
                    allocator: kCFAllocatorDefault,
                    dataBuffer: blockBuffer,
                    formatDescription: formatDescription,
                    sampleCount: 1,
                    sampleTimingEntryCount: 1,
                    sampleTimingArray: timingPointer,
                    sampleSizeEntryCount: 1,
                    sampleSizeArray: sizePointer,
                    sampleBufferOut: &sampleBuffer
                )
            }
        }
        guard sampleStatus == noErr, let sampleBuffer else {
            throw MP4VideoSampleBufferError.sampleBufferCreationFailed(sampleStatus)
        }
        if !indexedSample.isSyncSample {
            CMSetAttachment(
                sampleBuffer,
                key: kCMSampleAttachmentKey_NotSync,
                value: kCFBooleanTrue,
                attachmentMode: kCMAttachmentMode_ShouldPropagate
            )
        }
        return sampleBuffer
    }

    private static func createFormatDescription(
        _ configuration: MP4VideoCodecConfiguration
    ) throws -> CMFormatDescription {
        let parameterSets = configuration.parameterSets
        var combined = Data()
        var offsets: [Int] = []
        var sizes: [Int] = []
        for parameterSet in parameterSets {
            offsets.append(combined.count)
            sizes.append(parameterSet.count)
            combined.append(parameterSet)
        }

        var formatDescription: CMFormatDescription?
        let status = combined.withUnsafeBytes { bytes -> OSStatus in
            guard let baseAddress = bytes.baseAddress else { return -50 }
            let pointers: [UnsafePointer<UInt8>] = offsets.map {
                baseAddress.advanced(by: $0).assumingMemoryBound(to: UInt8.self)
            }
            return pointers.withUnsafeBufferPointer { pointerBuffer in
                sizes.withUnsafeBufferPointer { sizeBuffer in
                    guard let parameterSetPointers = pointerBuffer.baseAddress,
                          let parameterSetSizes = sizeBuffer.baseAddress else {
                        return -50
                    }
                    if configuration.codec == "h264" {
                        return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: parameterSets.count,
                            parameterSetPointers: parameterSetPointers,
                            parameterSetSizes: parameterSetSizes,
                            nalUnitHeaderLength: Int32(configuration.nalUnitHeaderLength),
                            formatDescriptionOut: &formatDescription
                        )
                    }
                    return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: parameterSets.count,
                        parameterSetPointers: parameterSetPointers,
                        parameterSetSizes: parameterSetSizes,
                        nalUnitHeaderLength: Int32(configuration.nalUnitHeaderLength),
                        extensions: nil,
                        formatDescriptionOut: &formatDescription
                    )
                }
            }
        }
        guard status == noErr, let formatDescription else {
            throw MP4VideoSampleBufferError.sampleBufferCreationFailed(status)
        }
        return formatDescription
    }
}
