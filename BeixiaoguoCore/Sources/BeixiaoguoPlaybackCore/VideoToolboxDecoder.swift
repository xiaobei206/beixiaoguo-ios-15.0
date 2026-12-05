import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public enum VideoToolboxDecoderError: Error, Equatable, LocalizedError {
    case unsupportedCodec(UInt32)
    case missingVideoFormatDescription
    case sessionCreationFailed(OSStatus)
    case hardwareStatusQueryFailed(OSStatus)
    case hardwareDecoderNotActive
    case decodeSubmissionFailed(OSStatus)
    case missingOutputImage
    case decoderInvalidated

    public var errorDescription: String? {
        switch self {
        case let .unsupportedCodec(codec):
            return "Unsupported VideoToolbox codec subtype: \(codec)"
        case .missingVideoFormatDescription:
            return "The compressed sample is missing a video format description."
        case let .sessionCreationFailed(status):
            return "VTDecompressionSessionCreate failed with OSStatus \(status)."
        case let .hardwareStatusQueryFailed(status):
            return "Could not query the real VideoToolbox hardware-decoder state (\(status))."
        case .hardwareDecoderNotActive:
            return "VideoToolbox did not confirm hardware-accelerated video decoding."
        case let .decodeSubmissionFailed(status):
            return "VTDecompressionSessionDecodeFrame failed with OSStatus \(status)."
        case .missingOutputImage:
            return "VideoToolbox completed a frame without returning an image buffer."
        case .decoderInvalidated:
            return "The VideoToolbox decoder session has been invalidated."
        }
    }
}

/// One fully decoded frame. The caller must insert it into the PTS reorder
/// buffer before display selection; do not enqueue all outputs directly.
public struct DecodedVideoFrame {
    public let imageBuffer: CVImageBuffer
    public let presentationTime: CMTime
    public let duration: CMTime
    public let generation: UInt64
}

private final class VideoToolboxCallbackContext {
    weak var decoder: VideoToolboxDecoder?
}

private final class VideoToolboxFrameContext {
    let generation: UInt64

    init(generation: UInt64) {
        self.generation = generation
    }
}

private func beixiaoguoVideoToolboxOutputCallback(
    decompressionOutputRefCon: UnsafeMutableRawPointer?,
    sourceFrameRefCon: UnsafeMutableRawPointer?,
    status: OSStatus,
    infoFlags: VTDecodeInfoFlags,
    imageBuffer: CVImageBuffer?,
    presentationTimeStamp: CMTime,
    presentationDuration: CMTime
) {
    guard let sourceFrameRefCon else { return }
    let frameContext = Unmanaged<VideoToolboxFrameContext>
        .fromOpaque(sourceFrameRefCon)
        .takeRetainedValue()

    guard let decompressionOutputRefCon else { return }
    let callbackContext = Unmanaged<VideoToolboxCallbackContext>
        .fromOpaque(decompressionOutputRefCon)
        .takeUnretainedValue()

    callbackContext.decoder?.receiveDecodedFrame(
        generation: frameContext.generation,
        status: status,
        imageBuffer: imageBuffer,
        presentationTime: presentationTimeStamp,
        duration: presentationDuration
    )
}

/// A VideoToolbox H.264 / HEVC decompressor.
///
/// Input samples are submitted in decode/DTS order exactly as supplied by the
/// demuxer. This class never drops compressed access units. Asynchronous
/// outputs are reported with their PTS so the caller can reorder B-frames.
/// The decoder requests hardware acceleration and records the actual property
/// returned by VideoToolbox; session creation alone is not treated as proof.
public final class VideoToolboxDecoder {
    public typealias OutputHandler = (Result<DecodedVideoFrame, VideoToolboxDecoderError>) -> Void

    private let lock = NSLock()
    private let callbackContext = VideoToolboxCallbackContext()
    private let outputHandler: OutputHandler
    private var session: VTDecompressionSession?
    private var generation: UInt64 = 1
    private var invalidated = false

    public private(set) var isHardwareAccelerated: Bool
    public private(set) var hardwareStatusKnown: Bool

    public init(
        formatDescription: CMFormatDescription,
        requireHardware: Bool = true,
        outputHandler: @escaping OutputHandler
    ) throws {
        self.outputHandler = outputHandler
        self.isHardwareAccelerated = false
        self.hardwareStatusKnown = false
        callbackContext.decoder = self

        let codec = CMFormatDescriptionGetMediaSubType(formatDescription)
        guard codec == kCMVideoCodecType_H264 || codec == kCMVideoCodecType_HEVC else {
            throw VideoToolboxDecoderError.unsupportedCodec(codec)
        }

        let decoderSpecification: CFDictionary? = requireHardware
            ? [
                kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String: true
              ] as CFDictionary
            : [
                kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String: true
              ] as CFDictionary

        let pixelBufferAttributes: CFDictionary = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ] as CFDictionary

        var callbackRecord = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: beixiaoguoVideoToolboxOutputCallback,
            decompressionOutputRefCon: Unmanaged.passUnretained(callbackContext).toOpaque()
        )
        var createdSession: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: decoderSpecification,
            imageBufferAttributes: pixelBufferAttributes,
            outputCallback: &callbackRecord,
            decompressionSessionOut: &createdSession
        )
        guard createStatus == noErr, let createdSession else {
            throw VideoToolboxDecoderError.sessionCreationFailed(createStatus)
        }

        var hardwareValue: CFTypeRef?
        let propertyStatus = VTSessionCopyProperty(
            createdSession,
            key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
            allocator: kCFAllocatorDefault,
            valueOut: &hardwareValue
        )
        guard propertyStatus == noErr else {
            VTDecompressionSessionInvalidate(createdSession)
            throw VideoToolboxDecoderError.hardwareStatusQueryFailed(propertyStatus)
        }

        let hardware = (hardwareValue as? NSNumber)?.boolValue ?? false
        self.isHardwareAccelerated = hardware
        self.hardwareStatusKnown = true

        guard !requireHardware || hardware else {
            VTDecompressionSessionInvalidate(createdSession)
            throw VideoToolboxDecoderError.hardwareDecoderNotActive
        }

        session = createdSession
    }

    deinit {
        invalidate()
    }

    /// Submit the original compressed sample unchanged. DTS/decode order is the
    /// caller's responsibility; PTS is carried through the VT callback.
    public func decode(_ sampleBuffer: CMSampleBuffer) throws {
        lock.lock()
        guard !invalidated, let session else {
            lock.unlock()
            throw VideoToolboxDecoderError.decoderInvalidated
        }
        let frameContext = VideoToolboxFrameContext(generation: generation)
        lock.unlock()

        let frameRefCon = Unmanaged.passRetained(frameContext).toOpaque()
        var infoFlags: VTDecodeInfoFlags = []
        let status = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: ._EnableAsynchronousDecompression,
            frameRefcon: frameRefCon,
            infoFlagsOut: &infoFlags
        )
        guard status == noErr else {
            Unmanaged<VideoToolboxFrameContext>.fromOpaque(frameRefCon).release()
            throw VideoToolboxDecoderError.decodeSubmissionFailed(status)
        }
    }

    /// Wait for all submitted asynchronous frames before invalidating. This is
    /// used during pause/seek/background recovery, not in the per-frame path.
    public func finishAndWait() {
        lock.lock()
        let currentSession = session
        lock.unlock()
        guard let currentSession else { return }
        VTDecompressionSessionFinishDelayedFrames(currentSession)
        VTDecompressionSessionWaitForAsynchronousFrames(currentSession)
    }

    /// Invalidating increments the generation first so late callbacks from the
    /// old session cannot reach the new playback timeline.
    public func invalidate() {
        lock.lock()
        guard !invalidated else {
            lock.unlock()
            return
        }
        invalidated = true
        generation &+= 1
        let oldSession = session
        session = nil
        lock.unlock()

        if let oldSession {
            VTDecompressionSessionFinishDelayedFrames(oldSession)
            VTDecompressionSessionWaitForAsynchronousFrames(oldSession)
            VTDecompressionSessionInvalidate(oldSession)
        }
    }

    fileprivate func receiveDecodedFrame(
        generation callbackGeneration: UInt64,
        status: OSStatus,
        imageBuffer: CVImageBuffer?,
        presentationTime: CMTime,
        duration: CMTime
    ) {
        lock.lock()
        let isCurrent = !invalidated && callbackGeneration == generation
        lock.unlock()
        guard isCurrent else { return }

        guard status == noErr else {
            outputHandler(.failure(.decodeSubmissionFailed(status)))
            return
        }
        guard let imageBuffer else {
            outputHandler(.failure(.missingOutputImage))
            return
        }

        outputHandler(.success(DecodedVideoFrame(
            imageBuffer: imageBuffer,
            presentationTime: presentationTime,
            duration: duration,
            generation: callbackGeneration
        )))
    }
}
