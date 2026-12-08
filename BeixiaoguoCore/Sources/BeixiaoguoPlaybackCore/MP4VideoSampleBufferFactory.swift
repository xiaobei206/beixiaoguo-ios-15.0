import CoreMedia
import Foundation

public enum MP4VideoSampleBufferError: Error, Equatable, LocalizedError {
    case unsupportedCodec(String)
    case missingCodecConfiguration
    case malformedCodecConfiguration(format: String, configurationCount: Int, reason: String, prefixHex: String)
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
        case let .malformedCodecConfiguration(format, configurationCount, reason, prefixHex):
            return "Malformed MP4 codec configuration (format=\(format), configuration.count=\(configurationCount), reason=\(reason), first 32 bytes hex=\(prefixHex))."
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
            (nalUnitHeaderLength, parameterSets) = try Self.parseAVCConfiguration(configuration, format: sampleDescription.format)
        case "hvc1", "hev1":
            codec = "hevc"
            (nalUnitHeaderLength, parameterSets) = try Self.parseHEVCConfiguration(configuration, format: sampleDescription.format)
        default:
            throw MP4VideoSampleBufferError.unsupportedCodec(sampleDescription.format)
        }
    }

    /// Checks that an MP4 length-prefixed access unit is complete. The
    /// original bytes remain unchanged for VideoToolbox submission.
    public func validateAccessUnit(_ data: Data) throws {
        guard !data.isEmpty else { throw MP4VideoSampleBufferError.malformedAccessUnit }
        try data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            var offset = 0
            var nalCount = 0
            while offset < bytes.count {
                guard bytes.count - offset >= nalUnitHeaderLength else {
                    throw MP4VideoSampleBufferError.malformedAccessUnit
                }
                var nalSize = 0
                for index in offset..<(offset + nalUnitHeaderLength) {
                    nalSize = (nalSize << 8) | Int(bytes[index])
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
    }

    private static func parseAVCConfiguration(
        _ data: Data,
        format: String
    ) throws -> (Int, [Data]) {
        let bytes = [UInt8](data)
        let diagnosticFormat = "avcC[\(format)]"
        guard bytes.count >= 7 else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "AVCDecoderConfigurationRecord header is shorter than 7 bytes"
            )
        }
        guard bytes[0] == 1 else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "configurationVersion is \(bytes[0]); expected 1"
            )
        }

        // Only the low two bits encode lengthSizeMinusOne. Some muxers leave
        // the nominal reserved bits clear, so do not reject them.
        let lengthSize = Int(bytes[4] & 0x03) + 1
        guard [1, 2, 4].contains(lengthSize) else {
            throw MP4VideoSampleBufferError.unsupportedNALLengthSize(lengthSize)
        }

        var offset = 6
        let spsCount = Int(bytes[5] & 0x1f)
        guard spsCount > 0 else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "numOfSequenceParameterSets is zero"
            )
        }
        var parameterSets: [Data] = []
        parameterSets.reserveCapacity(spsCount + 2)

        for index in 0..<spsCount {
            let nal = try readLengthPrefixedNAL(
                bytes,
                offset: &offset,
                minimumSize: 1,
                format: diagnosticFormat,
                field: "SPS[\(index)]"
            )
            guard nal[0] & 0x1f == 7 else {
                throw malformedConfiguration(
                    diagnosticFormat,
                    bytes: bytes,
                    reason: "SPS[\(index)] has NAL unit type \(nal[0] & 0x1f); expected 7"
                )
            }
            parameterSets.append(nal)
        }

        guard offset < bytes.count else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "missing numOfPictureParameterSets after SPS arrays"
            )
        }
        let ppsCount = Int(bytes[offset])
        offset += 1
        guard ppsCount > 0 else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "numOfPictureParameterSets is zero"
            )
        }

        for index in 0..<ppsCount {
            let nal = try readLengthPrefixedNAL(
                bytes,
                offset: &offset,
                minimumSize: 1,
                format: diagnosticFormat,
                field: "PPS[\(index)]"
            )
            guard nal[0] & 0x1f == 8 else {
                throw malformedConfiguration(
                    diagnosticFormat,
                    bytes: bytes,
                    reason: "PPS[\(index)] has NAL unit type \(nal[0] & 0x1f); expected 8"
                )
            }
            parameterSets.append(nal)
        }

        return (lengthSize, parameterSets)
    }

    private static func parseHEVCConfiguration(
        _ data: Data,
        format: String
    ) throws -> (Int, [Data]) {
        let bytes = [UInt8](data)
        let diagnosticFormat = "hvcC[\(format)]"
        guard bytes.count >= 23 else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "HEVCDecoderConfigurationRecord header is shorter than 23 bytes"
            )
        }
        guard bytes[0] == 1 else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "configurationVersion is \(bytes[0]); expected 1"
            )
        }

        // hvcC byte 21 also stores constantFrameRate, numTemporalLayers and
        // temporalIdNested. Only the low two bits select the NAL length width.
        let lengthSize = Int(bytes[21] & 0x03) + 1
        guard [1, 2, 4].contains(lengthSize) else {
            throw MP4VideoSampleBufferError.unsupportedNALLengthSize(lengthSize)
        }

        let arrayCount = Int(bytes[22])
        var offset = 23
        var vps: [Data] = []
        var sps: [Data] = []
        var pps: [Data] = []

        for arrayIndex in 0..<arrayCount {
            guard offset <= bytes.count, bytes.count - offset >= 3 else {
                throw malformedConfiguration(
                    diagnosticFormat,
                    bytes: bytes,
                    reason: "NAL array \(arrayIndex) header is truncated at offset \(offset)"
                )
            }
            let nalType = Int(bytes[offset] & 0x3f)
            offset += 1
            let count = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
            offset += 2

            for nalIndex in 0..<count {
                if nalType == 32 || nalType == 33 || nalType == 34 {
                    let field = "parameter-set array \(arrayIndex), NAL[\(nalIndex)]"
                    let nal = try readLengthPrefixedNAL(
                        bytes,
                        offset: &offset,
                        minimumSize: 2,
                        format: diagnosticFormat,
                        field: field
                    )
                    let actualType = Int((nal[0] >> 1) & 0x3f)
                    guard actualType == nalType else {
                        throw malformedConfiguration(
                            diagnosticFormat,
                            bytes: bytes,
                            reason: "\(field) declares NAL type \(nalType) but contains type \(actualType)"
                        )
                    }
                    switch nalType {
                    case 32: vps.append(nal)
                    case 33: sps.append(nal)
                    case 34: pps.append(nal)
                    default: break
                    }
                } else {
                    // SEI and all other non-parameter-set arrays are skipped
                    // after validating only their 16-bit length prefix.
                    try skipLengthPrefixedNAL(
                        bytes,
                        offset: &offset,
                        format: diagnosticFormat,
                        field: "non-parameter-set array \(arrayIndex), NAL[\(nalIndex)] (type \(nalType))"
                    )
                }
            }
        }

        guard !vps.isEmpty, !sps.isEmpty, !pps.isEmpty else {
            throw malformedConfiguration(
                diagnosticFormat,
                bytes: bytes,
                reason: "required HEVC parameter sets are missing (VPS=\(vps.count), SPS=\(sps.count), PPS=\(pps.count))"
            )
        }
        return (lengthSize, vps + sps + pps)
    }

    private static func readLengthPrefixedNAL(
        _ bytes: [UInt8],
        offset: inout Int,
        minimumSize: Int,
        format: String,
        field: String
    ) throws -> Data {
        guard offset <= bytes.count, bytes.count - offset >= 2 else {
            throw malformedConfiguration(
                format,
                bytes: bytes,
                reason: "\(field) length prefix is truncated at offset \(offset)"
            )
        }
        let length = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        offset += 2
        let remaining = bytes.count - offset
        guard length >= minimumSize, length <= remaining else {
            throw malformedConfiguration(
                format,
                bytes: bytes,
                reason: "\(field) length \(length) is invalid (minimum=\(minimumSize), remaining=\(remaining))"
            )
        }
        let result = Data(bytes[offset..<(offset + length)])
        offset += length
        return result
    }

    private static func skipLengthPrefixedNAL(
        _ bytes: [UInt8],
        offset: inout Int,
        format: String,
        field: String
    ) throws {
        guard offset <= bytes.count, bytes.count - offset >= 2 else {
            throw malformedConfiguration(
                format,
                bytes: bytes,
                reason: "\(field) length prefix is truncated at offset \(offset)"
            )
        }
        let length = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        offset += 2
        let remaining = bytes.count - offset
        guard length <= remaining else {
            throw malformedConfiguration(
                format,
                bytes: bytes,
                reason: "\(field) length \(length) exceeds remaining payload \(remaining)"
            )
        }
        offset += length
    }

    private static func malformedConfiguration(
        _ format: String,
        bytes: [UInt8],
        reason: String
    ) -> MP4VideoSampleBufferError {
        let prefixHex = bytes.prefix(32)
            .map { String(format: "%02X", $0) }
            .joined(separator: " ")
        return .malformedCodecConfiguration(
            format: format,
            configurationCount: bytes.count,
            reason: reason,
            prefixHex: prefixHex.isEmpty ? "<empty>" : prefixHex
        )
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
