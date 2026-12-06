import AudioToolbox
import CoreMedia
import Foundation

public enum MP4AACSampleBufferError: Error, Equatable, LocalizedError {
    case notAAC
    case missingESDS
    case malformedESDS
    case missingAudioSpecificConfig
    case invalidAudioSpecificConfig
    case unsupportedAudioObjectType(Int)
    case unsupportedSamplingFrequencyIndex(Int)
    case unsupportedChannelConfiguration(Int)
    case unsupportedAACProfileFeature
    case audioSpecificConfigRejected(hex: String, reason: String)
    case emptySample
    case sampleTooLarge(Int)
    case blockBufferCreationFailed(OSStatus)
    case sampleDataCopyFailed(OSStatus)
    case formatDescriptionCreationFailed(OSStatus)
    case sampleBufferCreationFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .notAAC:
            return "The MP4 sample description is not mp4a/AAC."
        case .missingESDS:
            return "The mp4a sample description has no esds decoder configuration."
        case .malformedESDS:
            return "The MPEG-4 ES descriptor is malformed or has an invalid length."
        case .missingAudioSpecificConfig:
            return "The MPEG-4 ES descriptor has no DecoderSpecificInfo (AudioSpecificConfig)."
        case .invalidAudioSpecificConfig:
            return "The AAC AudioSpecificConfig is truncated or invalid."
        case let .unsupportedAudioObjectType(value):
            return "AAC audio object type \(value) is not in the supported AAC-LC subset."
        case let .unsupportedSamplingFrequencyIndex(value):
            return "AAC sampling frequency index \(value) is reserved or unsupported."
        case let .unsupportedChannelConfiguration(value):
            return "AAC channel configuration \(value) is unsupported."
        case .unsupportedAACProfileFeature:
            return "This AAC-LC AudioSpecificConfig uses a core-coder or extension feature outside the supported subset."
        case let .audioSpecificConfigRejected(hex, reason):
            return "AAC AudioSpecificConfig [\(hex)] was rejected: \(reason)"
        case .emptySample:
            return "An AAC MP4 sample cannot be empty."
        case let .sampleTooLarge(value):
            return "AAC sample size \(value) exceeds the 4 MiB safety limit."
        case let .blockBufferCreationFailed(status):
            return "Could not allocate the AAC sample block buffer (OSStatus \(status))."
        case let .sampleDataCopyFailed(status):
            return "Could not copy AAC sample bytes into the block buffer (OSStatus \(status))."
        case let .formatDescriptionCreationFailed(status):
            return "Could not create the AAC audio format description (OSStatus \(status))."
        case let .sampleBufferCreationFailed(status):
            return "Could not create the timed AAC CMSampleBuffer (OSStatus \(status))."
        }
    }
}

public struct MP4AACAudioSpecificConfig: Equatable {
    public let audioObjectType: Int
    public let sampleRate: Int
    public let channelCount: Int
    public let framesPerPacket: Int
    public let audioSpecificConfig: Data
}

private struct AACBitReader {
    private let bytes: [UInt8]
    private var bitOffset = 0

    init(_ data: Data) {
        bytes = Array(data)
    }

    var remainingBitCount: Int { bytes.count * 8 - bitOffset }

    mutating func consumeZeroPadding(maxBits: Int) throws {
        guard remainingBitCount <= maxBits else {
            throw MP4AACSampleBufferError.unsupportedAACProfileFeature
        }
        while remainingBitCount > 0 {
            guard try read(1) == 0 else {
                throw MP4AACSampleBufferError.unsupportedAACProfileFeature
            }
        }
    }

    mutating func read(_ count: Int) throws -> Int {
        guard count >= 0, count <= 24, bitOffset + count <= bytes.count * 8 else {
            throw MP4AACSampleBufferError.invalidAudioSpecificConfig
        }
        var value = 0
        for _ in 0..<count {
            let byteIndex = bitOffset / 8
            let bitIndex = 7 - (bitOffset % 8)
            value = (value << 1) | Int((bytes[byteIndex] >> bitIndex) & 1)
            bitOffset += 1
        }
        return value
    }
}

/// Creates compressed AAC-LC sample buffers directly from progressive MP4
/// sample-table entries. HE-AAC/SBR, PCE channel layouts and unknown object
/// types fail closed; no decoder configuration is guessed.
public final class MP4AACSampleBufferFactory {
    private struct Descriptor {
        let tag: UInt8
        let payloadStart: Int
        let end: Int
    }

    public let audioSpecificConfig: MP4AACAudioSpecificConfig
    public let formatDescription: CMAudioFormatDescription

    public init(sampleDescription: MP4SampleDescription) throws {
        guard sampleDescription.isAAC else {
            throw MP4AACSampleBufferError.notAAC
        }
        guard let esds = sampleDescription.codecConfiguration else {
            throw MP4AACSampleBufferError.missingESDS
        }
        let asc = try Self.extractAudioSpecificConfig(fromESDS: esds)
        let config: MP4AACAudioSpecificConfig
        do {
            config = try Self.parseAudioSpecificConfig(asc)
        } catch {
            throw MP4AACSampleBufferError.audioSpecificConfigRejected(
                hex: Self.hexSummary(asc),
                reason: error.localizedDescription
            )
        }
        audioSpecificConfig = config

        var streamDescription = AudioStreamBasicDescription(
            mSampleRate: Float64(config.sampleRate),
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: UInt32(config.audioObjectType),
            mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(config.framesPerPacket),
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(config.channelCount),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        var audioFormatDescription: CMAudioFormatDescription?
        // CoreMedia/AudioToolbox AAC decoders require the ES_Descriptor hierarchy
        // from MP4 esds, excluding only its 4-byte FullBox version/flags prefix.
        // Parse the ASC independently above, but preserve the complete descriptor
        // chain (0x03 -> 0x04 -> 0x05) as the decoder's magic cookie.
        let magicCookie = Data(esds.dropFirst(4))
        let status = magicCookie.withUnsafeBytes { cookieBytes in
            withUnsafePointer(to: &streamDescription) { descriptionPointer in
                CMAudioFormatDescriptionCreate(
                    allocator: kCFAllocatorDefault,
                    asbd: descriptionPointer,
                    layoutSize: 0,
                    layout: nil,
                    magicCookieSize: magicCookie.count,
                    magicCookie: cookieBytes.baseAddress,
                    extensions: nil,
                    formatDescriptionOut: &audioFormatDescription
                )
            }
        }
        guard status == noErr, let audioFormatDescription else {
            throw MP4AACSampleBufferError.formatDescriptionCreationFailed(status)
        }
        formatDescription = audioFormatDescription
    }

    /// Wraps one MP4 AAC access unit with a VBR packet description, edit-mapped
    /// PTS and duration. Payload ownership is copied into a CoreMedia block buffer.
    public func makeSampleBuffer(
        payload: Data,
        indexedSample: MP4IndexedSample
    ) throws -> CMSampleBuffer {
        guard !payload.isEmpty else {
            throw MP4AACSampleBufferError.emptySample
        }
        guard payload.count <= 4 * 1024 * 1024 else {
            throw MP4AACSampleBufferError.sampleTooLarge(payload.count)
        }

        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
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
        guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else {
            throw MP4AACSampleBufferError.blockBufferCreationFailed(blockStatus)
        }

        let copyStatus = payload.withUnsafeBytes { bytes -> OSStatus in
            guard let baseAddress = bytes.baseAddress else {
                return kCMBlockBufferBadPointerParameterErr
            }
            return CMBlockBufferReplaceDataBytes(
                with: baseAddress,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: payload.count
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else {
            throw MP4AACSampleBufferError.sampleDataCopyFailed(copyStatus)
        }

        var packetDescription = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(payload.count)
        )
        var packetSampleBuffer: CMSampleBuffer?
        let packetStatus = withUnsafePointer(to: &packetDescription) { packetPointer in
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: kCFAllocatorDefault,
                dataBuffer: blockBuffer,
                formatDescription: formatDescription,
                sampleCount: 1,
                presentationTimeStamp: indexedSample.presentationTime,
                packetDescriptions: packetPointer,
                sampleBufferOut: &packetSampleBuffer
            )
        }
        guard packetStatus == noErr, let packetSampleBuffer else {
            throw MP4AACSampleBufferError.sampleBufferCreationFailed(packetStatus)
        }

        var timing = CMSampleTimingInfo(
            duration: indexedSample.duration,
            presentationTimeStamp: indexedSample.presentationTime,
            // AAC access units are emitted in decode order; edit-list mapping may
            // shift PTS, so DTS stays invalid while the sample-table duration is kept.
            decodeTimeStamp: .invalid
        )
        var timedSampleBuffer: CMSampleBuffer?
        let sampleStatus = withUnsafePointer(to: &timing) { timingPointer in
            CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault,
                sampleBuffer: packetSampleBuffer,
                sampleTimingEntryCount: 1,
                sampleTimingArray: timingPointer,
                sampleBufferOut: &timedSampleBuffer
            )
        }
        guard sampleStatus == noErr, let timedSampleBuffer else {
            throw MP4AACSampleBufferError.sampleBufferCreationFailed(sampleStatus)
        }
        return timedSampleBuffer
    }

    private static func hexSummary(_ data: Data, limit: Int = 16) -> String {
        let summary = data.prefix(limit).map { String(format: "%02X", $0) }.joined(separator: " ")
        guard data.count > limit else { return summary.isEmpty ? "<empty>" : summary }
        return "\(summary) … (+\(data.count - limit) bytes)"
    }

    private static func extractAudioSpecificConfig(fromESDS esds: Data) throws -> Data {
        let bytes = Array(esds)
        // esds is a FullBox: version/flags precede the descriptor hierarchy.
        guard bytes.count > 4, bytes[0] == 0 else {
            throw MP4AACSampleBufferError.malformedESDS
        }
        guard let config = try findDecoderSpecificInfo(
            in: bytes,
            range: 4..<bytes.count,
            depth: 0
        ) else {
            throw MP4AACSampleBufferError.missingAudioSpecificConfig
        }
        guard !config.isEmpty, config.count <= 64 else {
            throw MP4AACSampleBufferError.invalidAudioSpecificConfig
        }
        return config
    }

    private static func findDecoderSpecificInfo(
        in bytes: [UInt8],
        range: Range<Int>,
        depth: Int
    ) throws -> Data? {
        guard depth <= 4 else {
            throw MP4AACSampleBufferError.malformedESDS
        }
        var cursor = range.lowerBound

        while cursor < range.upperBound {
            let descriptor = try parseDescriptor(
                in: bytes,
                at: cursor,
                upperBound: range.upperBound
            )
            if descriptor.tag == 0x05 {
                return Data(bytes[descriptor.payloadStart..<descriptor.end])
            }

            let nestedStart: Int?
            switch descriptor.tag {
            case 0x03: // ES_Descriptor: ES_ID + flags + optional dependency fields.
                guard descriptor.end - descriptor.payloadStart >= 3 else {
                    throw MP4AACSampleBufferError.malformedESDS
                }
                let flags = bytes[descriptor.payloadStart + 2]
                var child = descriptor.payloadStart + 3
                if flags & 0x80 != 0 { child += 2 }
                if flags & 0x40 != 0 {
                    guard child < descriptor.end else {
                        throw MP4AACSampleBufferError.malformedESDS
                    }
                    let urlLength = Int(bytes[child])
                    child += 1 + urlLength
                }
                if flags & 0x20 != 0 { child += 2 }
                guard child <= descriptor.end else {
                    throw MP4AACSampleBufferError.malformedESDS
                }
                nestedStart = child

            case 0x04: // DecoderConfigDescriptor has a 13-byte fixed header.
                guard descriptor.end - descriptor.payloadStart >= 13 else {
                    throw MP4AACSampleBufferError.malformedESDS
                }
                nestedStart = descriptor.payloadStart + 13

            default:
                nestedStart = nil
            }

            if let nestedStart, nestedStart < descriptor.end,
               let found = try findDecoderSpecificInfo(
                    in: bytes,
                    range: nestedStart..<descriptor.end,
                    depth: depth + 1
               ) {
                return found
            }
            cursor = descriptor.end
        }
        return nil
    }

    private static func parseDescriptor(
        in bytes: [UInt8],
        at offset: Int,
        upperBound: Int
    ) throws -> Descriptor {
        guard offset >= 0, offset + 2 <= upperBound else {
            throw MP4AACSampleBufferError.malformedESDS
        }
        let tag = bytes[offset]
        var cursor = offset + 1
        var length = 0
        var terminated = false

        for _ in 0..<4 {
            guard cursor < upperBound else {
                throw MP4AACSampleBufferError.malformedESDS
            }
            let byte = bytes[cursor]
            cursor += 1
            length = (length << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                terminated = true
                break
            }
        }
        guard terminated, length >= 0, length <= upperBound - cursor else {
            throw MP4AACSampleBufferError.malformedESDS
        }
        return Descriptor(tag: tag, payloadStart: cursor, end: cursor + length)
    }

    private static func parseAudioSpecificConfig(
        _ data: Data
    ) throws -> MP4AACAudioSpecificConfig {
        var reader = AACBitReader(data)
        var objectType = try reader.read(5)
        if objectType == 31 {
            objectType = 32 + (try reader.read(6))
        }
        guard objectType == 2 else {
            throw MP4AACSampleBufferError.unsupportedAudioObjectType(objectType)
        }

        let frequencyIndex = try reader.read(4)
        let sampleRate: Int
        let frequencyTable = [
            96_000, 88_200, 64_000, 48_000, 44_100,
            32_000, 24_000, 22_050, 16_000, 12_000,
            11_025, 8_000, 7_350
        ]
        if frequencyIndex == 15 {
            sampleRate = try reader.read(24)
            guard sampleRate > 0 else {
                throw MP4AACSampleBufferError.invalidAudioSpecificConfig
            }
        } else if frequencyTable.indices.contains(frequencyIndex) {
            sampleRate = frequencyTable[frequencyIndex]
        } else {
            throw MP4AACSampleBufferError.unsupportedSamplingFrequencyIndex(frequencyIndex)
        }

        let channelConfiguration = try reader.read(4)
        let channelCounts = [0, 1, 2, 3, 4, 5, 6, 8]
        guard channelCounts.indices.contains(channelConfiguration),
              channelCounts[channelConfiguration] > 0 else {
            throw MP4AACSampleBufferError.unsupportedChannelConfiguration(channelConfiguration)
        }

        let frameLengthFlag = try reader.read(1)
        let dependsOnCoreCoder = try reader.read(1)
        if dependsOnCoreCoder != 0 {
            _ = try reader.read(14)
            throw MP4AACSampleBufferError.unsupportedAACProfileFeature
        }
        let extensionFlag = try reader.read(1)
        guard extensionFlag == 0 else {
            // SBR/PS and other sync extensions need an explicit decoder setup;
            // never silently reinterpret them as plain AAC-LC.
            throw MP4AACSampleBufferError.unsupportedAACProfileFeature
        }
        // Some muxers append up to two bytes of zero fill. Accept only bounded
        // all-zero padding; non-zero sync-extension bits still fail closed.
        try reader.consumeZeroPadding(maxBits: 16)

        return MP4AACAudioSpecificConfig(
            audioObjectType: objectType,
            sampleRate: sampleRate,
            channelCount: channelCounts[channelConfiguration],
            framesPerPacket: frameLengthFlag == 0 ? 1_024 : 960,
            audioSpecificConfig: data
        )
    }
}
