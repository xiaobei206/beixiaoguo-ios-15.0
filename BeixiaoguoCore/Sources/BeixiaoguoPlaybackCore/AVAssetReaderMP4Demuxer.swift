import AVFoundation
import CoreMedia
import Foundation

public enum PlaybackDemuxerError: Error, Equatable, LocalizedError {
    case fileURLRequired
    case videoTrackMissing
    case cannotAddVideoOutput
    case cannotAddAudioOutput
    case readerStartFailed(String)
    case readerFailed(String)
    case invalidSampleBuffer

    public var errorDescription: String? {
        switch self {
        case .fileURLRequired:
            return "M0 AVAssetReader requires a local file URL."
        case .videoTrackMissing:
            return "The MP4 file does not contain a video track."
        case .cannotAddVideoOutput:
            return "AVAssetReader rejected its compressed video output."
        case .cannotAddAudioOutput:
            return "AVAssetReader rejected its compressed audio output."
        case let .readerStartFailed(message):
            return "AVAssetReader could not start: \(message)"
        case let .readerFailed(message):
            return "AVAssetReader failed: \(message)"
        case .invalidSampleBuffer:
            return "AVAssetReader returned an invalid sample buffer."
        }
    }
}

/// Timing metadata preserved from the demuxed compressed sample.
/// DTS is the input/decode ordering signal; PTS is used only after decoding
/// to restore presentation order. The demuxer never discards reference samples.
public struct PlaybackSampleTiming: Equatable {
    public let decodeTime: CMTime
    public let presentationTime: CMTime
    public let duration: CMTime
    public let isSyncSample: Bool

    public init(
        decodeTime: CMTime,
        presentationTime: CMTime,
        duration: CMTime,
        isSyncSample: Bool
    ) {
        self.decodeTime = decodeTime
        self.presentationTime = presentationTime
        self.duration = duration
        self.isSyncSample = isSyncSample
    }
}

/// A compressed sample and its original CoreMedia timing/format information.
/// The CMSampleBuffer remains owned by CoreMedia; callers must keep the object
/// alive until VTDecompressionSessionDecodeFrame has accepted the sample.
public final class CompressedMediaSample {
    public let sampleBuffer: CMSampleBuffer
    public let timing: PlaybackSampleTiming
    public let formatDescription: CMFormatDescription?

    public init(sampleBuffer: CMSampleBuffer) throws {
        guard CMSampleBufferIsValid(sampleBuffer) else {
            throw PlaybackDemuxerError.invalidSampleBuffer
        }

        let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? NSArray
        let firstAttachment = attachments?.firstObject as? NSDictionary
        let isNotSync = (firstAttachment?[kCMSampleAttachmentKey_NotSync as String] as? NSNumber)?.boolValue ?? false

        self.sampleBuffer = sampleBuffer
        self.timing = PlaybackSampleTiming(
            decodeTime: CMSampleBufferGetDecodeTimeStamp(sampleBuffer),
            presentationTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            duration: CMSampleBufferGetDuration(sampleBuffer),
            isSyncSample: !isNotSync
        )
        self.formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer)
    }
}

/// M0 progressive-MP4 demuxer backed by AVAssetReaderTrackOutput with nil
/// outputSettings. This returns compressed samples rather than decoded images.
///
/// Video and audio reads must be serialized by the caller. Samples are returned
/// in the track's decode order; do not sort or discard video input by PTS.
/// This local-file prototype does not claim RAM-only custom-resource-loader
/// support. That is a separate M3 compatibility test against StreamLoader.
public final class AVAssetReaderMP4Demuxer {
    public let asset: AVURLAsset
    public let reader: AVAssetReader
    public let videoTrack: AVAssetTrack
    public let audioTrack: AVAssetTrack?

    private let videoOutput: AVAssetReaderTrackOutput
    private let audioOutput: AVAssetReaderTrackOutput?

    public var status: AVAssetReader.Status { reader.status }
    public var error: Error? { reader.error }
    public var duration: CMTime { asset.duration }

    public init(fileURL: URL) throws {
        guard fileURL.isFileURL else {
            throw PlaybackDemuxerError.fileURLRequired
        }

        let asset = AVURLAsset(url: fileURL)
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            throw PlaybackDemuxerError.videoTrackMissing
        }

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw PlaybackDemuxerError.cannotAddVideoOutput
        }
        reader.add(videoOutput)

        let audioTrack = asset.tracks(withMediaType: .audio).first
        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                throw PlaybackDemuxerError.cannotAddAudioOutput
            }
            reader.add(output)
            audioOutput = output
        }

        guard reader.startReading() else {
            throw PlaybackDemuxerError.readerStartFailed(
                reader.error?.localizedDescription ?? "unknown error"
            )
        }

        self.asset = asset
        self.reader = reader
        self.videoTrack = videoTrack
        self.audioTrack = audioTrack
        self.videoOutput = videoOutput
        self.audioOutput = audioOutput
    }

    public func copyNextVideoSample() throws -> CompressedMediaSample? {
        guard let sampleBuffer = videoOutput.copyNextSampleBuffer() else {
            try throwIfReaderFailed()
            return nil
        }
        return try CompressedMediaSample(sampleBuffer: sampleBuffer)
    }

    public func copyNextAudioSample() throws -> CompressedMediaSample? {
        guard let audioOutput else { return nil }
        guard let sampleBuffer = audioOutput.copyNextSampleBuffer() else {
            try throwIfReaderFailed()
            return nil
        }
        return try CompressedMediaSample(sampleBuffer: sampleBuffer)
    }

    public func cancelReading() {
        reader.cancelReading()
    }

    private func throwIfReaderFailed() throws {
        guard reader.status == .failed else { return }
        throw PlaybackDemuxerError.readerFailed(
            reader.error?.localizedDescription ?? "unknown error"
        )
    }
}
