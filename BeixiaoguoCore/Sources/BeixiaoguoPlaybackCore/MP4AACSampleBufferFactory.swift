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
            return "AAC core audio object type \(value) is not supported by the SampleBuffer AAC pipeline."
        case let .unsupportedSamplingFrequencyIndex(value):
            return "AAC sampling frequency index \(value) is reserved or unsupported."
        case let .unsupportedChannelConfiguration(value):
            return "AAC channel configuration \(value) is unsupported."
        case .unsupportedAACProfileFeature:
            return "This AAC AudioSpecificConfig uses a core-coder, PCE or extension feature outside the supported subset."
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
    /// Audio object type signaled at the beginning of AudioSpecificConfig.
    public let audioObjectType: Int
    /// Underlying AAC core object type. The supported subset currently requires AAC-LC (2).
    public let coreAudioObjectType: Int
    /// Decoded/output sample rate after SBR expansion, when present.
    public let sampleRate: Int
    /// Core AAC sampling rate before SBR expansion.
    public let coreSampleRate: Int
    /// Decoded/output channel count after PS expansion, when present.
    public let channelCount: Int
    /// Core AAC channel count signaled by channelConfiguration.
    public let coreChannelCount: Int
    /// Output PCM frames represented by one AAC access unit (2048 for normal HE-AAC).
    public let framesPerPacket: Int
    /// Core AAC frames represented by one access unit (normally 1024).
    public let coreFramesPerPacket: Int
    public let isSBRPresent: Bool
    public let isPSPresent: Bool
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

/// Creates compressed AAC sample buffers directly from progressive MP4
/// sample-table entries. AAC-LC and CoreAudio-resolved HE-AAC v1/v2 are
/// supported; PCE channel layouts and unknown AAC object types fail closed.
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

        // CoreMedia/AudioToolbox AAC decoders require the ES_Descriptor hierarchy
        // from MP4 esds, excluding only its 4-byte FullBox version/flags prefix.
        // Keep this complete 0x03 -> 0x04 -> 0x05 descriptor as the cookie for
        // both CMAudioFormatDescription and AudioToolbox's format negotiation.
        let magicCookie = Data(esds.dropFirst(4))
        let streamDescription: AudioStreamBasicDescription
        if config.isSBRPresent {
            streamDescription = try Self.resolveHighEfficiencyStreamDescription(
                config,
                magicCookie: magicCookie
            )
        } else {
            streamDescription = AudioStreamBasicDescription(
                mSampleRate: Float64(config.sampleRate),
                mFormatID: kAudioFormatMPEG4AAC,
                mFormatFlags: UInt32(config.coreAudioObjectType),
                mBytesPerPacket: 0,
                mFramesPerPacket: UInt32(config.framesPerPacket),
                mBytesPerFrame: 0,
                mChannelsPerFrame: UInt32(config.channelCount),
                mBitsPerChannel: 0,
                mReserved: 0
            )
        }

        var audioFormatDescription: CMAudioFormatDescription?
        let status = magicCookie.withUnsafeBytes { cookieBytes in
            withUnsafePointer(to: streamDescription) { descriptionPointer in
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
        let signaledObjectType = try readAudioObjectType(from: &reader)
        guard signaledObjectType == 2 || signaledObjectType == 5 || signaledObjectType == 29 else {
            throw MP4AACSampleBufferError.unsupportedAudioObjectType(signaledObjectType)
        }

        let coreSampleRate = try readSamplingFrequency(from: &reader)
        let channelConfiguration = try reader.read(4)
        let channelCounts = [0, 1, 2, 3, 4, 5, 6, 8]
        guard channelCounts.indices.contains(channelConfiguration),
              channelCounts[channelConfiguration] > 0 else {
            // PCE (channelConfiguration == 0) requires parsing a ProgramConfigElement.
            // Keep it fail-closed rather than guessing a channel layout.
            throw MP4AACSampleBufferError.unsupportedChannelConfiguration(channelConfiguration)
        }
        let coreChannelCount = channelCounts[channelConfiguration]

        var coreAudioObjectType = signaledObjectType
        var outputSampleRate = coreSampleRate
        var sbrPresent = false
        var psPresent = false

        // Explicit HE-AAC v1/v2 signaling:
        // AOT 5 / 29, core sampling frequency + channel config, extension/output
        // sampling frequency, then the underlying AAC core object type.
        if signaledObjectType == 5 || signaledObjectType == 29 {
            sbrPresent = true
            psPresent = signaledObjectType == 29
            outputSampleRate = try readSamplingFrequency(from: &reader)
            coreAudioObjectType = try readAudioObjectType(from: &reader)
            guard coreAudioObjectType == 2 else {
                throw MP4AACSampleBufferError.unsupportedAudioObjectType(coreAudioObjectType)
            }
        }

        guard coreAudioObjectType == 2 else {
            throw MP4AACSampleBufferError.unsupportedAudioObjectType(coreAudioObjectType)
        }

        let frameLengthFlag = try reader.read(1)
        let dependsOnCoreCoder = try reader.read(1)
        if dependsOnCoreCoder != 0 {
            _ = try reader.read(14)
            throw MP4AACSampleBufferError.unsupportedAACProfileFeature
        }
        let extensionFlag = try reader.read(1)
        guard extensionFlag == 0 else {
            throw MP4AACSampleBufferError.unsupportedAACProfileFeature
        }
        let coreFramesPerPacket = frameLengthFlag == 0 ? 1_024 : 960

        // Implicit/post-GASpecificConfig SBR/PS signaling (syncExtensionType
        // 0x2B7 and optional PS syncExtensionType 0x548). Only accept the
        // standardized HE-AAC extension path; unknown non-zero tail data fails closed.
        if signaledObjectType == 2, reader.remainingBitCount >= 16 {
            var probe = reader
            if try probe.read(11) == 0x2B7 {
                reader = probe
                let extensionObjectType = try readAudioObjectType(from: &reader)
                guard extensionObjectType == 5 else {
                    throw MP4AACSampleBufferError.unsupportedAudioObjectType(extensionObjectType)
                }
                let sbrFlag = try reader.read(1)
                if sbrFlag == 1 {
                    sbrPresent = true
                    outputSampleRate = try readSamplingFrequency(from: &reader)

                    if reader.remainingBitCount >= 12 {
                        var psProbe = reader
                        if try psProbe.read(11) == 0x548 {
                            reader = psProbe
                            psPresent = try reader.read(1) == 1
                        }
                    }
                }
            }
        }

        if psPresent && coreChannelCount != 1 {
            throw MP4AACSampleBufferError.unsupportedAACProfileFeature
        }
        // Explicit AOT 5/29 and implicit SBR both double the number of output
        // samples represented by each AAC core access unit. The sample-table
        // PTS/duration remain authoritative when CMSampleBuffers are timestamped.
        let outputFramesPerPacket = sbrPresent ? coreFramesPerPacket * 2 : coreFramesPerPacket
        let outputChannelCount = psPresent ? 2 : coreChannelCount
        try reader.consumeZeroPadding(maxBits: 16)

        return MP4AACAudioSpecificConfig(
            audioObjectType: signaledObjectType,
            coreAudioObjectType: coreAudioObjectType,
            sampleRate: outputSampleRate,
            coreSampleRate: coreSampleRate,
            channelCount: outputChannelCount,
            coreChannelCount: coreChannelCount,
            framesPerPacket: outputFramesPerPacket,
            coreFramesPerPacket: coreFramesPerPacket,
            isSBRPresent: sbrPresent,
            isPSPresent: psPresent,
            audioSpecificConfig: data
        )
    }

    private static func readAudioObjectType(from reader: inout AACBitReader) throws -> Int {
        let value = try reader.read(5)
        return value == 31 ? 32 + (try reader.read(6)) : value
    }

    private static func readSamplingFrequency(from reader: inout AACBitReader) throws -> Int {
        let frequencyIndex = try reader.read(4)
        let frequencyTable = [
            96_000, 88_200, 64_000, 48_000, 44_100,
            32_000, 24_000, 22_050, 16_000, 12_000,
            11_025, 8_000, 7_350
        ]
        if frequencyIndex == 15 {
            let sampleRate = try reader.read(24)
            guard sampleRate > 0 else {
                throw MP4AACSampleBufferError.invalidAudioSpecificConfig
            }
            return sampleRate
        }
        guard frequencyTable.indices.contains(frequencyIndex) else {
            throw MP4AACSampleBufferError.unsupportedSamplingFrequencyIndex(frequencyIndex)
        }
        return frequencyTable[frequencyIndex]
    }

    private static func resolveHighEfficiencyStreamDescription(
        _ config: MP4AACAudioSpecificConfig,
        magicCookie: Data
    ) throws -> AudioStreamBasicDescription {
        guard !magicCookie.isEmpty, magicCookie.count <= Int(UInt32.max) else {
            throw MP4AACSampleBufferError.formatDescriptionCreationFailed(kAudio_ParamError)
        }

        return try magicCookie.withUnsafeBytes { cookieBytes -> AudioStreamBasicDescription in
            guard let cookieBaseAddress = cookieBytes.baseAddress else {
                throw MP4AACSampleBufferError.formatDescriptionCreationFailed(kAudio_ParamError)
            }

            // Ask CoreAudio to resolve the complete ES_Descriptor instead of
            // manufacturing HE-AAC v1/v2 ASBD values. Leave only mFormatID
            // specified so FormatList can return the richest decoded format.
            var inputASBD = AudioStreamBasicDescription(
                mSampleRate: 0,
                mFormatID: kAudioFormatMPEG4AAC,
                mFormatFlags: 0,
                mBytesPerPacket: 0,
                mFramesPerPacket: 0,
                mBytesPerFrame: 0,
                mChannelsPerFrame: 0,
                mBitsPerChannel: 0,
                mReserved: 0
            )
            var formatInfo = AudioFormatInfo(
                mASBD: inputASBD,
                mMagicCookie: cookieBaseAddress,
                mMagicCookieSize: UInt32(cookieBytes.count)
            )
            var listSize: UInt32 = 0
            let infoStatus = withUnsafePointer(to: &formatInfo) { infoPointer in
                AudioFormatGetPropertyInfo(
                    kAudioFormatProperty_FormatList,
                    UInt32(MemoryLayout<AudioFormatInfo>.size),
                    UnsafeRawPointer(infoPointer),
                    &listSize
                )
            }
            guard infoStatus == noErr else {
                throw MP4AACSampleBufferError.formatDescriptionCreationFailed(infoStatus)
            }

            let itemStride = MemoryLayout<AudioFormatListItem>.stride
            guard itemStride > 0,
                  listSize >= UInt32(itemStride),
                  listSize % UInt32(itemStride) == 0 else {
                throw MP4AACSampleBufferError.formatDescriptionCreationFailed(kAudio_ParamError)
            }
            let itemCount = Int(listSize / UInt32(itemStride))
            guard itemCount <= 16 else {
                throw MP4AACSampleBufferError.formatDescriptionCreationFailed(kAudio_ParamError)
            }
            var formatList = [AudioFormatListItem](
                repeating: AudioFormatListItem(),
                count: itemCount
            )
            let propertyStatus = formatList.withUnsafeMutableBufferPointer { output -> OSStatus in
                guard let outputBaseAddress = output.baseAddress else {
                    return kAudio_ParamError
                }
                return withUnsafePointer(to: &formatInfo) { infoPointer in
                    AudioFormatGetProperty(
                        kAudioFormatProperty_FormatList,
                        UInt32(MemoryLayout<AudioFormatInfo>.size),
                        UnsafeRawPointer(infoPointer),
                        &listSize,
                        UnsafeMutableRawPointer(outputBaseAddress)
                    )
                }
            }
            guard propertyStatus == noErr else {
                throw MP4AACSampleBufferError.formatDescriptionCreationFailed(propertyStatus)
            }

            // Apple orders the list from the richest format to the least rich.
            // The first item for AOT 29 should therefore expose PS-expanded stereo.
            let resolved = formatList[0].mASBD
            let isAACFormat = resolved.mFormatID == kAudioFormatMPEG4AAC
                || resolved.mFormatID == kAudioFormatMPEG4AAC_HE
                || resolved.mFormatID == kAudioFormatMPEG4AAC_HE_V2
            let valuesMatch = resolved.mSampleRate.isFinite
                && abs(resolved.mSampleRate - Double(config.sampleRate)) < 0.5
                && resolved.mChannelsPerFrame == UInt32(config.channelCount)
                && resolved.mFramesPerPacket == UInt32(config.framesPerPacket)
            guard isAACFormat, valuesMatch else {
                // AudioFormatGetProperty can report noErr while returning an
                // all-zero ASBD for an invalid cookie. Never mistake that for support.
                throw MP4AACSampleBufferError.formatDescriptionCreationFailed(kAudio_ParamError)
            }
            return resolved
        }
    }
}