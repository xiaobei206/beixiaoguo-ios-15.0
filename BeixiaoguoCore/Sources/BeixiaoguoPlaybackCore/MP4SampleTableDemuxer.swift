import CoreMedia
import Foundation

public enum MP4DemuxerError: Error, Equatable, LocalizedError {
    case invalidBox(offset: Int64)
    case boxOutOfBounds(type: String)
    case missingBox(String)
    case unsupportedFragmentedMP4
    case unsupportedCodec(String)
    case unsupportedEditList
    case unsupportedTrackTransform
    case invalidSampleTable(String)
    case sampleOutOfBounds(index: Int)
    case seekTargetOutOfRange

    public var errorDescription: String? {
        switch self {
        case let .invalidBox(offset):
            return "Invalid ISO-BMFF box at byte offset \(offset)."
        case let .boxOutOfBounds(type):
            return "ISO-BMFF box \(type) exceeds its parent bounds."
        case let .missingBox(type):
            return "Required ISO-BMFF box \(type) is missing."
        case .unsupportedFragmentedMP4:
            return "Fragmented MP4 (moof/traf) is not supported by this demuxer."
        case let .unsupportedCodec(codec):
            return "MP4 sample entry \(codec) is not supported."
        case .unsupportedEditList:
            return "The MP4 edit list uses an unsupported layout or media rate."
        case .unsupportedTrackTransform:
            return "The MP4 track header uses a transform matrix not supported by the progressive MP4 renderer."
        case let .invalidSampleTable(reason):
            return "Invalid MP4 sample table: \(reason)."
        case let .sampleOutOfBounds(index):
            return "MP4 sample \(index) points outside the media file."
        case .seekTargetOutOfRange:
            return "The requested seek timestamp is outside the track presentation range."
        }
    }
}

public enum MP4TrackKind: Equatable {
    case video
    case audio
}

public struct MP4SampleDescription: Equatable {
    public let format: String
    public let codecConfiguration: Data?
    public let dataReferenceIndex: UInt16

    public var isH264: Bool { format == "avc1" || format == "avc3" }
    public var isHEVC: Bool { format == "hvc1" || format == "hev1" }
    public var isAAC: Bool { format == "mp4a" }
}

public struct MP4IndexedSample: Equatable {
    /// Zero-based sample index in decode/file order.
    public let index: Int
    public let offset: Int64
    public let size: Int
    public let decodeTime: CMTime
    public let presentationTime: CMTime
    public let duration: CMTime
    public let isSyncSample: Bool
    /// Samples outside the selected edit's presentation interval are still
    /// retained for decode/preroll, but must not be displayed.
    public let isInPresentationRange: Bool
}

public struct MP4EditSegment: Equatable {
    /// Segment duration in movie timescale units.
    public let segmentDuration: UInt64
    /// -1 denotes an empty edit.
    public let mediaTime: Int64
    public let mediaRate: Double
}

public struct MP4SeekPlan {
    public let requestedTime: CMTime
    public let decodeStartSampleIndex: Int
    public let targetSampleIndex: Int
    /// Actual presentation timestamp of the sample selected for display after seek.
    public let targetPresentationTime: CMTime
    /// Compressed samples are returned in decode order, starting at a prior sync sample.
    public let samplesToDecode: [MP4IndexedSample]
    /// Decoded frames with PTS earlier than this value are preroll only.
    public let discardDecodedFramesBefore: CMTime
}

public struct MP4SampleTableTrack {
    public let trackID: UInt32
    public let kind: MP4TrackKind
    public let mediaTimescale: Int32
    public let movieTimescale: Int32
    public let sampleDescription: MP4SampleDescription
    public let rotationDegrees: Int
    public let editList: [MP4EditSegment]
    public let samples: [MP4IndexedSample]

    /// The custom SampleBuffer renderer currently accepts only unrotated tracks.
    public var supportsCustomVideoRendering: Bool {
        kind == .video && rotationDegrees == 0
    }

    /// Sample-table-derived final presentation boundary, not a measured display timestamp.
    public var presentationEndTime: CMTime? {
        samples.filter(\.isInPresentationRange).map {
            CMTimeAdd($0.presentationTime, $0.duration)
        }.filter(\.isNumeric).max(by: {
            CMTimeCompare($0, $1) < 0
        })
    }

    public func seekPlan(to target: CMTime) throws -> MP4SeekPlan {
        guard target.isNumeric, !samples.isEmpty else {
            throw MP4DemuxerError.seekTargetOutOfRange
        }
        let presentationSamples = samples.filter(\.isInPresentationRange)
        let targetSample = presentationSamples
            .filter({ CMTimeCompare($0.presentationTime, target) >= 0 })
            .min(by: { CMTimeCompare($0.presentationTime, $1.presentationTime) < 0 })
            ?? presentationSamples.max(by: {
                CMTimeCompare($0.presentationTime, $1.presentationTime) < 0
            }).flatMap { finalSample in
                let finalSampleEnd = CMTimeAdd(finalSample.presentationTime, finalSample.duration)
                return CMTimeCompare(target, finalSampleEnd) <= 0 ? finalSample : nil
            }
        guard let targetSample else {
            throw MP4DemuxerError.seekTargetOutOfRange
        }

        var decodeStart = targetSample.index
        while decodeStart > 0 && !samples[decodeStart].isSyncSample {
            decodeStart -= 1
        }
        guard samples[decodeStart].isSyncSample else {
            throw MP4DemuxerError.invalidSampleTable("no preceding sync sample for seek")
        }

        let decodeEnd = targetSample.index
        return MP4SeekPlan(
            requestedTime: target,
            decodeStartSampleIndex: decodeStart,
            targetSampleIndex: decodeEnd,
            targetPresentationTime: targetSample.presentationTime,
            samplesToDecode: Array(samples[decodeStart...decodeEnd]),
            discardDecodedFramesBefore: targetSample.presentationTime
        )
    }
}

/// Progressive, non-fragmented ISO-BMFF sample-table demuxer.
///
/// The parser consumes an MP4ByteSource, so StreamLoader can provide exact
/// Range reads after CENC decryption without materializing the media body.
/// Fragmented MP4 and unsupported edit-list forms fail closed for AVPlayer
/// fallback. Samples remain in decode order; PTS is metadata for output reorder.
public final class MP4SampleTableDemuxer {
    public let fileLength: Int64
    public let tracks: [MP4SampleTableTrack]
    public var videoTrack: MP4SampleTableTrack? { tracks.first { $0.kind == .video } }
    public var audioTrack: MP4SampleTableTrack? { tracks.first { $0.kind == .audio } }

    private let source: any MP4ByteSource

    private init(fileLength: Int64, tracks: [MP4SampleTableTrack], source: any MP4ByteSource) {
        self.fileLength = fileLength
        self.tracks = tracks
        self.source = source
    }

    public static func open(
        source: any MP4ByteSource,
        maximumMovieBoxBytes: Int = 64 * 1024 * 1024
    ) async throws -> MP4SampleTableDemuxer {
        let fileLength = try await source.byteCount()
        guard fileLength >= 8, maximumMovieBoxBytes >= 8 else {
            throw MP4DemuxerError.invalidBox(offset: 0)
        }

        var offset: Int64 = 0
        var movieBox: Data?
        var mediaDataRanges: [Range<Int64>] = []
        var boxesVisited = 0

        // Scan every top-level box, including boxes after moov. Progressive MP4
        // commonly places mdat before or after moov; sample offsets are only
        // accepted when their complete payload lies inside an mdat.
        while offset <= fileLength - 8 {
            boxesVisited += 1
            guard boxesVisited <= 100_000 else {
                throw MP4DemuxerError.invalidSampleTable("too many top-level boxes")
            }
            let header = [UInt8](try await source.read(offset: offset, length: 8))
            let size32 = UInt32(bigEndianBytes: header, at: 0)
            let type = fourCC(header, at: 4)
            var headerSize: Int64 = 8
            var boxSize: Int64
            if size32 == 1 {
                guard offset <= fileLength - 16 else {
                    throw MP4DemuxerError.invalidBox(offset: offset)
                }
                let large = [UInt8](try await source.read(offset: offset + 8, length: 8))
                let value = UInt64(bigEndianBytes: large, at: 0)
                guard value <= UInt64(Int64.max) else {
                    throw MP4DemuxerError.invalidBox(offset: offset)
                }
                boxSize = Int64(value)
                headerSize = 16
            } else if size32 == 0 {
                boxSize = fileLength - offset
            } else {
                boxSize = Int64(size32)
            }

            guard boxSize >= headerSize, boxSize <= fileLength - offset else {
                throw MP4DemuxerError.boxOutOfBounds(type: type)
            }
            if type == "moof" {
                throw MP4DemuxerError.unsupportedFragmentedMP4
            }
            if type == "mdat" {
                mediaDataRanges.append((offset + headerSize)..<(offset + boxSize))
            } else if type == "moov" {
                guard movieBox == nil else {
                    throw MP4DemuxerError.invalidSampleTable("multiple moov boxes")
                }
                guard boxSize <= Int64(maximumMovieBoxBytes),
                      boxSize <= Int64(Int.max) else {
                    throw MP4DemuxerError.invalidSampleTable("moov exceeds configured parser memory limit")
                }
                movieBox = try await source.read(offset: offset, length: Int(boxSize))
            }
            offset += boxSize
            if size32 == 0 { break }
        }

        guard let movieBox else { throw MP4DemuxerError.missingBox("moov") }
        guard !mediaDataRanges.isEmpty else { throw MP4DemuxerError.missingBox("mdat") }
        let root = try BoxReader.parseRoot(movieBox, expectedType: "moov")
        let movieChildren = try BoxReader.children(of: root, in: movieBox)
        guard !movieChildren.contains(where: { $0.type == "mvex" }) else {
            throw MP4DemuxerError.unsupportedFragmentedMP4
        }
        guard let mvhd = movieChildren.first(where: { $0.type == "mvhd" }) else {
            throw MP4DemuxerError.missingBox("mvhd")
        }
        let movieTimescale = try BoxReader.movieTimescale(mvhd, bytes: movieBox)

        var tracks: [MP4SampleTableTrack] = []
        for trak in movieChildren where trak.type == "trak" {
            if let track = try BoxReader.parseTrack(
                trak,
                bytes: movieBox,
                fileLength: fileLength,
                movieTimescale: movieTimescale,
                mediaDataRanges: mediaDataRanges
            ) {
                tracks.append(track)
            }
        }
        guard tracks.contains(where: { $0.kind == .video }) else {
            throw MP4DemuxerError.missingBox("video trak")
        }
        return MP4SampleTableDemuxer(fileLength: fileLength, tracks: tracks, source: source)
    }

    public func readSample(_ sample: MP4IndexedSample) async throws -> Data {
        guard sample.offset >= 0, sample.size >= 0,
              Int64(sample.size) <= fileLength,
              sample.offset <= fileLength - Int64(sample.size) else {
            throw MP4DemuxerError.sampleOutOfBounds(index: sample.index)
        }
        return try await source.read(offset: sample.offset, length: sample.size)
    }
}

private struct MP4Box {
    let type: String
    let start: Int
    let size: Int
    let headerSize: Int
    var payloadStart: Int { start + headerSize }
    var end: Int { start + size }
}

private enum BoxReader {
    static func parseRoot(_ data: Data, expectedType: String) throws -> MP4Box {
        let bytes = [UInt8](data)
        let boxes = try parseBoxes(bytes, range: 0..<bytes.count)
        guard let root = boxes.first, root.type == expectedType, root.start == 0, root.end == bytes.count else {
            throw MP4DemuxerError.invalidBox(offset: 0)
        }
        return root
    }

    static func children(of box: MP4Box, in data: Data, payloadOffset: Int = 0) throws -> [MP4Box] {
        try children(of: box, bytes: [UInt8](data), payloadOffset: payloadOffset)
    }

    static func children(of box: MP4Box, bytes: [UInt8], payloadOffset: Int = 0) throws -> [MP4Box] {
        let start = box.payloadStart + payloadOffset
        guard start <= box.end, box.end <= bytes.count else {
            throw MP4DemuxerError.boxOutOfBounds(type: box.type)
        }
        return try parseBoxes(bytes, range: start..<box.end)
    }

    static func movieTimescale(_ box: MP4Box, bytes data: Data) throws -> Int32 {
        let b = [UInt8](data)
        guard box.payloadStart < box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "mvhd") }
        let version = b[box.payloadStart]
        guard version == 0 || version == 1 else { throw MP4DemuxerError.invalidSampleTable("unsupported mvhd version") }
        let offset = box.payloadStart + (version == 1 ? 20 : 12)
        guard offset + 4 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "mvhd") }
        let value = UInt32(bigEndianBytes: b, at: offset)
        guard value > 0, value <= UInt32(Int32.max) else {
            throw MP4DemuxerError.invalidSampleTable("invalid movie timescale")
        }
        return Int32(value)
    }

    static func parseTrack(
        _ trak: MP4Box,
        bytes data: Data,
        fileLength: Int64,
        movieTimescale: Int32,
        mediaDataRanges: [Range<Int64>]
    ) throws -> MP4SampleTableTrack? {
        let b = [UInt8](data)
        let trakChildren = try children(of: trak, bytes: b)
        guard let mdia = trakChildren.first(where: { $0.type == "mdia" }),
              let minf = try children(of: mdia, bytes: b).first(where: { $0.type == "minf" }),
              let stbl = try children(of: minf, bytes: b).first(where: { $0.type == "stbl" }) else {
            return nil
        }
        let mdiaChildren = try children(of: mdia, bytes: b)
        guard let mdhd = mdiaChildren.first(where: { $0.type == "mdhd" }),
              let hdlr = mdiaChildren.first(where: { $0.type == "hdlr" }) else {
            throw MP4DemuxerError.missingBox("mdhd/hdlr")
        }
        let mediaTimescale = try mediaTimescaleValue(mdhd, bytes: b)
        let handlerOffset = hdlr.payloadStart + 8
        guard handlerOffset + 4 <= hdlr.end else {
            throw MP4DemuxerError.boxOutOfBounds(type: "hdlr")
        }
        let handler = fourCC(b, at: handlerOffset)
        let kind: MP4TrackKind
        switch handler {
        case "vide": kind = .video
        case "soun": kind = .audio
        default: return nil
        }

        guard let stsd = try children(of: stbl, bytes: b).first(where: { $0.type == "stsd" }) else {
            throw MP4DemuxerError.missingBox("stsd")
        }
        let sampleDescription = try parseSampleDescription(stsd, kind: kind, bytes: b)
        let stblChildren = try children(of: stbl, bytes: b)
        guard let stts = stblChildren.first(where: { $0.type == "stts" }),
              let stsz = stblChildren.first(where: { $0.type == "stsz" }),
              let stsc = stblChildren.first(where: { $0.type == "stsc" }) else {
            throw MP4DemuxerError.missingBox("stts/stsz/stsc")
        }
        guard let chunkOffsets = stblChildren.first(where: { $0.type == "stco" || $0.type == "co64" }) else {
            throw MP4DemuxerError.missingBox("stco/co64")
        }

        let sampleSizes = try parseSampleSizes(stsz, bytes: b)
        let decodeDurations = try expandTimeToSample(stts, sampleCount: sampleSizes.count, bytes: b)
        let compositionOffsets = try expandCompositionOffsets(
            stblChildren.first(where: { $0.type == "ctts" }),
            sampleCount: sampleSizes.count,
            bytes: b
        )
        let syncSamples = try parseSyncSamples(
            stblChildren.first(where: { $0.type == "stss" }),
            sampleCount: sampleSizes.count,
            bytes: b
        )
        let chunkOffsetsValues = try parseChunkOffsets(chunkOffsets, bytes: b)
        let chunkMap = try parseSampleToChunk(stsc, bytes: b)
        let sampleOffsets = try expandSampleOffsets(
            sampleSizes: sampleSizes,
            chunkOffsets: chunkOffsetsValues,
            sampleToChunk: chunkMap
        )
        guard sampleOffsets.count == sampleSizes.count else {
            throw MP4DemuxerError.invalidSampleTable("sample/chunk mapping count mismatch")
        }

        let trackID = try parseTrackID(trakChildren, bytes: b)
        let rotationDegrees = try parseTrackRotation(trakChildren, bytes: b)
        let editList = try parseEditList(
            trakChildren.first(where: { $0.type == "edts" }),
            bytes: b
        )
        let editMapping = try EditMapping(editList: editList, mediaTimescale: mediaTimescale, movieTimescale: movieTimescale)

        var decodeCursor: Int64 = 0
        var samples: [MP4IndexedSample] = []
        samples.reserveCapacity(sampleSizes.count)
        for index in sampleSizes.indices {
            let dts = decodeCursor
            let duration = Int64(decodeDurations[index])
            guard duration >= 0, dts <= Int64.max - duration else {
                throw MP4DemuxerError.invalidSampleTable("decode time overflow")
            }
            let (basePTS, ptsOverflow) = dts.addingReportingOverflow(compositionOffsets[index])
            guard !ptsOverflow else {
                throw MP4DemuxerError.invalidSampleTable("composition timestamp overflow")
            }
            let mapped = try editMapping.map(mediaPTS: basePTS)
            let size = Int(sampleSizes[index])
            let size64 = Int64(size)
            let sampleOffset = sampleOffsets[index]
            guard size > 0,
                  sampleOffset >= 0,
                  sampleOffset <= Int64.max - size64,
                  sampleOffset + size64 <= fileLength,
                  mediaDataRanges.contains(where: {
                      sampleOffset >= $0.lowerBound && sampleOffset + size64 <= $0.upperBound
                  }) else {
                throw MP4DemuxerError.sampleOutOfBounds(index: index)
            }
            samples.append(MP4IndexedSample(
                index: index,
                offset: sampleOffset,
                size: size,
                decodeTime: CMTime(value: dts, timescale: mediaTimescale),
                presentationTime: mapped.time,
                duration: CMTime(value: duration, timescale: mediaTimescale),
                isSyncSample: syncSamples.contains(index),
                isInPresentationRange: mapped.isInRange
            ))
            decodeCursor += duration
        }

        return MP4SampleTableTrack(
            trackID: trackID,
            kind: kind,
            mediaTimescale: mediaTimescale,
            movieTimescale: movieTimescale,
            sampleDescription: sampleDescription,
            rotationDegrees: rotationDegrees,
            editList: editList,
            samples: samples
        )
    }

    private static func mediaTimescaleValue(_ box: MP4Box, bytes b: [UInt8]) throws -> Int32 {
        guard box.payloadStart < box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "mdhd") }
        let version = b[box.payloadStart]
        guard version == 0 || version == 1 else { throw MP4DemuxerError.invalidSampleTable("unsupported mdhd version") }
        let offset = box.payloadStart + (version == 1 ? 20 : 12)
        guard offset + 4 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "mdhd") }
        let value = UInt32(bigEndianBytes: b, at: offset)
        guard value > 0, value <= UInt32(Int32.max) else {
            throw MP4DemuxerError.invalidSampleTable("invalid media timescale")
        }
        return Int32(value)
    }

    private static func parseTrackID(_ children: [MP4Box], bytes b: [UInt8]) throws -> UInt32 {
        guard let tkhd = children.first(where: { $0.type == "tkhd" }) else {
            throw MP4DemuxerError.missingBox("tkhd")
        }
        guard tkhd.payloadStart < tkhd.end else { throw MP4DemuxerError.boxOutOfBounds(type: "tkhd") }
        let version = b[tkhd.payloadStart]
        guard version == 0 || version == 1 else { throw MP4DemuxerError.invalidSampleTable("unsupported tkhd version") }
        let offset = tkhd.payloadStart + (version == 1 ? 20 : 12)
        guard offset + 4 <= tkhd.end else { throw MP4DemuxerError.boxOutOfBounds(type: "tkhd") }
        return UInt32(bigEndianBytes: b, at: offset)
    }

    /// Reads the ISO-BMFF tkhd 16.16 rotation terms and 2.30 perspective term.
    /// Translation is intentionally ignored; only the orthogonal orientation
    /// is relevant to the custom renderer's transform capability.
    private static func parseTrackRotation(_ children: [MP4Box], bytes b: [UInt8]) throws -> Int {
        guard let tkhd = children.first(where: { $0.type == "tkhd" }) else {
            throw MP4DemuxerError.missingBox("tkhd")
        }
        guard tkhd.payloadStart < tkhd.end else {
            throw MP4DemuxerError.boxOutOfBounds(type: "tkhd")
        }
        let version = b[tkhd.payloadStart]
        guard version == 0 || version == 1 else {
            throw MP4DemuxerError.invalidSampleTable("unsupported tkhd version")
        }
        let matrixOffset = tkhd.payloadStart + (version == 1 ? 52 : 40)
        guard matrixOffset + 36 <= tkhd.end else {
            throw MP4DemuxerError.boxOutOfBounds(type: "tkhd")
        }
        func fixed(_ index: Int) -> Int32 {
            Int32(bitPattern: UInt32(bigEndianBytes: b, at: matrixOffset + index * 4))
        }
        let a = fixed(0)
        let bValue = fixed(1)
        let u = fixed(2)
        let c = fixed(3)
        let d = fixed(4)
        let v = fixed(5)
        let w = fixed(8)
        guard u == 0, v == 0, w == 0x4000_0000 else {
            throw MP4DemuxerError.unsupportedTrackTransform
        }
        switch (a, bValue, c, d) {
        case (0x0001_0000, 0, 0, 0x0001_0000): return 0
        case (0, 0x0001_0000, -0x0001_0000, 0): return 90
        case (-0x0001_0000, 0, 0, -0x0001_0000): return 180
        case (0, -0x0001_0000, 0x0001_0000, 0): return 270
        default: throw MP4DemuxerError.unsupportedTrackTransform
        }
    }

    private static func parseSampleDescription(_ stsd: MP4Box, kind: MP4TrackKind, bytes b: [UInt8]) throws -> MP4SampleDescription {
        let countOffset = stsd.payloadStart + 4
        guard countOffset + 4 <= stsd.end else { throw MP4DemuxerError.boxOutOfBounds(type: "stsd") }
        let count = Int(UInt32(bigEndianBytes: b, at: countOffset))
        guard count > 0 else { throw MP4DemuxerError.invalidSampleTable("stsd has no entries") }
        let entryStart = countOffset + 4
        let entry = try parseBoxes(b, range: entryStart..<stsd.end).first
        guard let entry else { throw MP4DemuxerError.missingBox("sample entry") }
        let supported: Bool
        let childOffset: Int
        switch (kind, entry.type) {
        case (.video, "avc1"), (.video, "avc3"), (.video, "hvc1"), (.video, "hev1"):
            supported = true
            childOffset = 78
        case (.audio, "mp4a"):
            supported = true
            let versionOffset = entry.payloadStart + 8
            let audioVersion = versionOffset + 2 <= entry.end ? UInt16(bigEndianBytes: b, at: versionOffset) : 0
            childOffset = audioVersion == 1 ? 44 : (audioVersion == 2 ? 64 : 28)
        default:
            throw MP4DemuxerError.unsupportedCodec(entry.type)
        }
        guard supported else { throw MP4DemuxerError.unsupportedCodec(entry.type) }

        let configType = entry.type == "avc1" || entry.type == "avc3" ? "avcC"
            : (entry.type == "hvc1" || entry.type == "hev1" ? "hvcC" : "esds")
        let childStart = entry.payloadStart + childOffset
        var codecConfiguration: Data?
        if childStart <= entry.end {
            for child in try parseBoxes(b, range: childStart..<entry.end) where child.type == configType {
                codecConfiguration = Data(b[child.payloadStart..<child.end])
                break
            }
        }

        let dataReferenceOffset = entry.payloadStart + 6
        guard dataReferenceOffset + 2 <= entry.end else {
            throw MP4DemuxerError.boxOutOfBounds(type: entry.type)
        }
        return MP4SampleDescription(
            format: entry.type,
            codecConfiguration: codecConfiguration,
            dataReferenceIndex: UInt16(bigEndianBytes: b, at: dataReferenceOffset)
        )
    }

    private static func parseSampleSizes(_ box: MP4Box, bytes b: [UInt8]) throws -> [UInt32] {
        let p = box.payloadStart
        guard p + 12 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "stsz") }
        guard b[p] == 0 else { throw MP4DemuxerError.invalidSampleTable("unsupported stsz version") }
        let fixedSize = UInt32(bigEndianBytes: b, at: p + 4)
        let countValue = UInt32(bigEndianBytes: b, at: p + 8)
        guard countValue <= 500_000 else {
            throw MP4DemuxerError.invalidSampleTable("stsz sample count exceeds the 500,000-sample memory budget")
        }
        let count = Int(countValue)
        if fixedSize != 0 { return Array(repeating: fixedSize, count: count) }
        guard p + 12 + count * 4 <= box.end else {
            throw MP4DemuxerError.boxOutOfBounds(type: "stsz")
        }
        return (0..<count).map { UInt32(bigEndianBytes: b, at: p + 12 + $0 * 4) }
    }

    private static func expandTimeToSample(_ box: MP4Box, sampleCount: Int, bytes b: [UInt8]) throws -> [UInt32] {
        let entries = try readRunTable(box, type: "stts", bytes: b, signedValues: false)
        var values: [UInt32] = []
        values.reserveCapacity(sampleCount)
        for (count, value) in entries {
            guard count > 0, value >= 0, UInt64(values.count) + UInt64(count) <= UInt64(sampleCount) else {
                throw MP4DemuxerError.invalidSampleTable("stts run length exceeds sample count")
            }
            values.append(contentsOf: repeatElement(UInt32(value), count: count))
        }
        guard values.count == sampleCount else {
            throw MP4DemuxerError.invalidSampleTable("stts does not cover every sample")
        }
        return values
    }

    private static func expandCompositionOffsets(_ box: MP4Box?, sampleCount: Int, bytes b: [UInt8]) throws -> [Int64] {
        guard let box else { return Array(repeating: 0, count: sampleCount) }
        guard box.end >= box.payloadStart, box.end - box.payloadStart >= 8 else {
            throw MP4DemuxerError.boxOutOfBounds(type: "ctts")
        }
        let version = b[box.payloadStart]
        let entries = try readRunTable(box, type: "ctts", bytes: b, signedValues: version == 1)
        var values: [Int64] = []
        values.reserveCapacity(sampleCount)
        for (count, value) in entries {
            guard count > 0, UInt64(values.count) + UInt64(count) <= UInt64(sampleCount) else {
                throw MP4DemuxerError.invalidSampleTable("ctts run length exceeds sample count")
            }
            values.append(contentsOf: repeatElement(value, count: count))
        }
        guard values.count == sampleCount else {
            throw MP4DemuxerError.invalidSampleTable("ctts does not cover every sample")
        }
        return values
    }

    private static func parseSyncSamples(_ box: MP4Box?, sampleCount: Int, bytes b: [UInt8]) throws -> Set<Int> {
        guard let box else { return Set(0..<sampleCount) }
        let p = box.payloadStart
        guard p + 8 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "stss") }
        guard b[p] == 0 else { throw MP4DemuxerError.invalidSampleTable("unsupported stss version") }
        let count = Int(UInt32(bigEndianBytes: b, at: p + 4))
        guard count <= 500_000, p + 8 + count * 4 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "stss") }
        var set = Set<Int>()
        for i in 0..<count {
            let sampleNumber = Int(UInt32(bigEndianBytes: b, at: p + 8 + i * 4))
            guard sampleNumber >= 1, sampleNumber <= sampleCount else {
                throw MP4DemuxerError.invalidSampleTable("stss sample number is outside stsz")
            }
            set.insert(sampleNumber - 1)
        }
        return set
    }

    private static func parseChunkOffsets(_ box: MP4Box, bytes b: [UInt8]) throws -> [Int64] {
        let p = box.payloadStart
        guard p + 8 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: box.type) }
        guard b[p] == 0 else { throw MP4DemuxerError.invalidSampleTable("unsupported \(box.type) version") }
        let count = Int(UInt32(bigEndianBytes: b, at: p + 4))
        guard count <= 500_000 else { throw MP4DemuxerError.invalidSampleTable("too many chunk offsets") }
        let width = box.type == "co64" ? 8 : 4
        guard p + 8 + count * width <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: box.type) }
        return try (0..<count).map { index in
            let location = p + 8 + index * width
            if width == 4 { return Int64(UInt32(bigEndianBytes: b, at: location)) }
            let value = UInt64(bigEndianBytes: b, at: location)
            guard value <= UInt64(Int64.max) else {
                throw MP4DemuxerError.invalidSampleTable("co64 offset exceeds Int64")
            }
            return Int64(value)
        }
    }

    private static func parseSampleToChunk(_ box: MP4Box, bytes b: [UInt8]) throws -> [(firstChunk: UInt32, samplesPerChunk: UInt32, descriptionIndex: UInt32)] {
        let p = box.payloadStart
        guard p + 8 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: "stsc") }
        guard b[p] == 0 else { throw MP4DemuxerError.invalidSampleTable("unsupported stsc version") }
        let count = Int(UInt32(bigEndianBytes: b, at: p + 4))
        guard count > 0, count <= 500_000, p + 8 + count * 12 <= box.end else {
            throw MP4DemuxerError.invalidSampleTable("stsc has no valid entries")
        }
        var result: [(UInt32, UInt32, UInt32)] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let e = p + 8 + index * 12
            let first = UInt32(bigEndianBytes: b, at: e)
            let perChunk = UInt32(bigEndianBytes: b, at: e + 4)
            let description = UInt32(bigEndianBytes: b, at: e + 8)
            guard first > 0, perChunk > 0, description == 1,
                  result.last.map({ $0.0 < first }) ?? (first == 1) else {
                throw MP4DemuxerError.invalidSampleTable("invalid stsc entry or unsupported sample description index")
            }
            result.append((first, perChunk, description))
        }
        return result.map { (firstChunk: $0.0, samplesPerChunk: $0.1, descriptionIndex: $0.2) }
    }

    private static func expandSampleOffsets(
        sampleSizes: [UInt32],
        chunkOffsets: [Int64],
        sampleToChunk: [(firstChunk: UInt32, samplesPerChunk: UInt32, descriptionIndex: UInt32)]
    ) throws -> [Int64] {
        var result: [Int64] = []
        result.reserveCapacity(sampleSizes.count)
        var sampleIndex = 0
        var runIndex = 0
        for (chunkIndex, chunkOffset) in chunkOffsets.enumerated() {
            let oneBasedChunk = UInt32(chunkIndex + 1)
            while runIndex + 1 < sampleToChunk.count,
                  sampleToChunk[runIndex + 1].firstChunk <= oneBasedChunk {
                runIndex += 1
            }
            guard sampleToChunk[runIndex].firstChunk <= oneBasedChunk else {
                throw MP4DemuxerError.invalidSampleTable("stsc does not define first chunk")
            }
            var cursor = chunkOffset
            for _ in 0..<sampleToChunk[runIndex].samplesPerChunk {
                guard sampleIndex < sampleSizes.count else { break }
                result.append(cursor)
                let size = Int64(sampleSizes[sampleIndex])
                guard cursor <= Int64.max - size else {
                    throw MP4DemuxerError.invalidSampleTable("chunk sample offset overflow")
                }
                cursor += size
                sampleIndex += 1
            }
            if sampleIndex == sampleSizes.count { break }
        }
        guard sampleIndex == sampleSizes.count else {
            throw MP4DemuxerError.invalidSampleTable("stsc/stco map does not cover stsz samples")
        }
        return result
    }

    private static func parseEditList(_ edts: MP4Box?, bytes b: [UInt8]) throws -> [MP4EditSegment] {
        guard let edts else { return [] }
        let children = try children(of: edts, bytes: b)
        guard let elst = children.first(where: { $0.type == "elst" }) else { return [] }
        let p = elst.payloadStart
        guard p + 8 <= elst.end else { throw MP4DemuxerError.boxOutOfBounds(type: "elst") }
        let version = b[p]
        guard version == 0 || version == 1 else { throw MP4DemuxerError.unsupportedEditList }
        let count = Int(UInt32(bigEndianBytes: b, at: p + 4))
        let width = version == 1 ? 20 : 12
        guard p + 8 + count * width <= elst.end, count <= 16 else {
            throw MP4DemuxerError.unsupportedEditList
        }
        var result: [MP4EditSegment] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let e = p + 8 + index * width
            let segmentDuration = version == 1
                ? UInt64(bigEndianBytes: b, at: e)
                : UInt64(UInt32(bigEndianBytes: b, at: e))
            let mediaTime = version == 1
                ? Int64(bitPattern: UInt64(bigEndianBytes: b, at: e + 8))
                : Int64(Int32(bitPattern: UInt32(bigEndianBytes: b, at: e + 4)))
            let rateOffset = e + (version == 1 ? 16 : 8)
            let rateInteger = Int16(bitPattern: UInt16(bigEndianBytes: b, at: rateOffset))
            let rateFraction = Int16(bitPattern: UInt16(bigEndianBytes: b, at: rateOffset + 2))
            let rate = Double(rateInteger) + Double(rateFraction) / 65_536.0
            guard rate == 1.0 else { throw MP4DemuxerError.unsupportedEditList }
            result.append(MP4EditSegment(segmentDuration: segmentDuration, mediaTime: mediaTime, mediaRate: rate))
        }
        return result
    }

    private static func readRunTable(_ box: MP4Box, type: String, bytes b: [UInt8], signedValues: Bool) throws -> [(Int, Int64)] {
        let p = box.payloadStart
        guard p + 8 <= box.end else { throw MP4DemuxerError.boxOutOfBounds(type: type) }
        if type == "stts", b[p] != 0 {
            throw MP4DemuxerError.invalidSampleTable("unsupported stts version")
        }
        if type == "ctts", b[p] > 1 {
            throw MP4DemuxerError.invalidSampleTable("unsupported ctts version")
        }
        let count = Int(UInt32(bigEndianBytes: b, at: p + 4))
        guard count <= 500_000, p + 8 + count * 8 <= box.end else {
            throw MP4DemuxerError.boxOutOfBounds(type: type)
        }
        return (0..<count).map { index in
            let e = p + 8 + index * 8
            let sampleCount = Int(UInt32(bigEndianBytes: b, at: e))
            let raw = UInt32(bigEndianBytes: b, at: e + 4)
            return (sampleCount, signedValues ? Int64(Int32(bitPattern: raw)) : Int64(raw))
        }
    }

    private struct EditMapping {
        let mediaTimescale: Int32
        let movieTimescale: Int32
        let emptyDurationMovieUnits: Int64
        let mediaStart: Int64
        let mediaEnd: Int64?

        init(editList: [MP4EditSegment], mediaTimescale: Int32, movieTimescale: Int32) throws {
            self.mediaTimescale = mediaTimescale
            self.movieTimescale = movieTimescale
            if editList.isEmpty {
                emptyDurationMovieUnits = 0
                mediaStart = 0
                mediaEnd = nil
                return
            }

            var empty: UInt64 = 0
            var mediaEdit: MP4EditSegment?
            for item in editList {
                guard item.mediaRate == 1.0 else {
                    throw MP4DemuxerError.unsupportedEditList
                }
                if item.mediaTime == -1 {
                    guard mediaEdit == nil,
                          empty <= UInt64.max - item.segmentDuration else {
                        throw MP4DemuxerError.unsupportedEditList
                    }
                    empty += item.segmentDuration
                } else if item.mediaTime >= 0, mediaEdit == nil {
                    mediaEdit = item
                } else {
                    throw MP4DemuxerError.unsupportedEditList
                }
            }

            guard let mediaEdit,
                  empty <= UInt64(Int64.max),
                  mediaEdit.segmentDuration <= UInt64(Int64.max) else {
                throw MP4DemuxerError.unsupportedEditList
            }
            emptyDurationMovieUnits = Int64(empty)
            mediaStart = mediaEdit.mediaTime
            if mediaEdit.segmentDuration == 0 {
                // ISO-BMFF defines a zero-duration media edit as extending
                // through the remaining media presentation.
                mediaEnd = nil
            } else {
                let durationInMediaScale = CMTimeConvertScale(
                    CMTime(value: Int64(mediaEdit.segmentDuration), timescale: movieTimescale),
                    timescale: mediaTimescale,
                    method: .roundTowardPositiveInfinity
                )
                guard durationInMediaScale.isNumeric,
                      durationInMediaScale.value >= 0,
                      mediaEdit.mediaTime <= Int64.max - durationInMediaScale.value else {
                    throw MP4DemuxerError.unsupportedEditList
                }
                mediaEnd = mediaEdit.mediaTime + durationInMediaScale.value
            }
        }

        func map(mediaPTS: Int64) throws -> (time: CMTime, isInRange: Bool) {
            let relative = CMTimeSubtract(
                CMTime(value: mediaPTS, timescale: mediaTimescale),
                CMTime(value: mediaStart, timescale: mediaTimescale)
            )
            let emptyTime = CMTime(value: emptyDurationMovieUnits, timescale: movieTimescale)
            let result = CMTimeAdd(emptyTime, relative)
            guard result.isNumeric else {
                throw MP4DemuxerError.invalidSampleTable("edit-list time mapping overflow")
            }
            let inRange = mediaPTS >= mediaStart && (mediaEnd.map { mediaPTS < $0 } ?? true)
            return (result, inRange)
        }
    }
}

private func parseBoxes(_ bytes: [UInt8], range: Range<Int>) throws -> [MP4Box] {
    guard range.lowerBound >= 0, range.upperBound <= bytes.count, range.lowerBound <= range.upperBound else {
        throw MP4DemuxerError.invalidBox(offset: Int64(range.lowerBound))
    }
    var boxes: [MP4Box] = []
    var offset = range.lowerBound
    while offset < range.upperBound {
        guard range.upperBound - offset >= 8 else {
            throw MP4DemuxerError.invalidBox(offset: Int64(offset))
        }
        let size32 = UInt32(bigEndianBytes: bytes, at: offset)
        let type = fourCC(bytes, at: offset + 4)
        var header = 8
        let size: Int
        if size32 == 1 {
            guard range.upperBound - offset >= 16 else {
                throw MP4DemuxerError.invalidBox(offset: Int64(offset))
            }
            let large = UInt64(bigEndianBytes: bytes, at: offset + 8)
            guard large <= UInt64(Int.max) else {
                throw MP4DemuxerError.invalidBox(offset: Int64(offset))
            }
            size = Int(large)
            header = 16
        } else if size32 == 0 {
            size = range.upperBound - offset
        } else {
            size = Int(size32)
        }
        guard size >= header, size <= range.upperBound - offset else {
            throw MP4DemuxerError.boxOutOfBounds(type: type)
        }
        boxes.append(MP4Box(type: type, start: offset, size: size, headerSize: header))
        offset += size
        if size32 == 0 { break }
    }
    return boxes
}

private func fourCC(_ bytes: [UInt8], at offset: Int) -> String {
    guard offset >= 0, offset + 4 <= bytes.count else { return "" }
    return String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) ?? ""
}

private extension UInt32 {
    init(bigEndianBytes bytes: [UInt8], at offset: Int) {
        self = (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }
}

private extension UInt64 {
    init(bigEndianBytes bytes: [UInt8], at offset: Int) {
        self = (UInt64(UInt32(bigEndianBytes: bytes, at: offset)) << 32)
            | UInt64(UInt32(bigEndianBytes: bytes, at: offset + 4))
    }
}

private extension UInt16 {
    init(bigEndianBytes bytes: [UInt8], at offset: Int) {
        self = (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }
}
