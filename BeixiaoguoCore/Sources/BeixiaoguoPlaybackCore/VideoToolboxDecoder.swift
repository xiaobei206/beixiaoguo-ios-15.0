import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public enum VideoToolboxDecoderError: Error, Equatable, LocalizedError {
    case unsupportedCodec(UInt32)
    case missingVideoFormatDescription
    case sessionCreationFailed(OSStatus)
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
        infoFlags: infoFlags,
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
/// Hardware acceleration is requested opportunistically where the SDK exposes
/// the enable key. On iOS 15–16, the session uses the system default (nil
/// specification) and reports codec capability without claiming runtime proof.
public final class VideoToolboxDecoder: @unchecked Sendable {
    public typealias OutputHandler = (Result<DecodedVideoFrame, VideoToolboxDecoderError>) -> Void

    private let lock = NSLock()
    private let callbackContext = VideoToolboxCallbackContext()
    private let outputHandler: OutputHandler
    private var session: VTDecompressionSession?
    private var generation: UInt64 = 1
    private var invalidated = false
    private var droppedFrameCount = 0
    private var diagnosticHandler: ((String) -> Void)?
    private var droppedFrameHandler: ((CMTime, VTDecodeInfoFlags, UInt64) -> Void)?

    /// The presentation timestamp is returned separately so the pipeline can
    /// retire the compressed sample and release both frame-budget permits.
    public var onFrameDropped: ((CMTime, VTDecodeInfoFlags, UInt64) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return droppedFrameHandler
        }
        set {
            lock.lock()
            droppedFrameHandler = newValue
            lock.unlock()
        }
    }

    /// nil means VideoToolbox does not expose a runtime hardware-status query
    /// on this OS version; it must not be interpreted as software decoding.
    public private(set) var isHardwareAccelerated: Bool?
    public private(set) var hardwareStatusKnown: Bool
    public private(set) var hardwareCodecSupported: Bool

    public var onDiagnostic: ((String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return diagnosticHandler
        }
        set {
            lock.lock()
            diagnosticHandler = newValue
            lock.unlock()
        }
    }

    /// Codec capability is not proof that a particular session is executing in hardware.
    public var hardwareDiagnosticDescription: String {
        if hardwareStatusKnown {
            return isHardwareAccelerated == true
                ? "运行时已确认硬件解码"
                : "运行时未确认硬件解码"
        }
        if #available(iOS 17.0, *) {
            return "硬解运行时状态未知（codec 支持：\(hardwareCodecSupported ? "true" : "false")）"
        }
        return "系统默认硬解（codec 支持：\(hardwareCodecSupported ? "true" : "false")）"
    }

    public init(
        formatDescription: CMFormatDescription,
        requireHardware: Bool = true,
        outputHandler: @escaping OutputHandler
    ) throws {
        self.outputHandler = outputHandler
        self.isHardwareAccelerated = nil
        self.hardwareStatusKnown = false
        self.hardwareCodecSupported = false
        callbackContext.decoder = self

        // Kept for source compatibility with the initial prototype. Hardware
        // is now requested opportunistically, never made a session prerequisite.
        _ = requireHardware

        let codec = CMFormatDescriptionGetMediaSubType(formatDescription)
        guard codec == kCMVideoCodecType_H264 || codec == kCMVideoCodecType_HEVC else {
            throw VideoToolboxDecoderError.unsupportedCodec(codec)
        }

        hardwareCodecSupported = VTIsHardwareDecodeSupported(codec)

        let decoderSpecification: CFDictionary?
        if #available(iOS 17.0, *) {
            decoderSpecification = [
                kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String: true
            ] as CFDictionary
        } else {
            // The Enable/Require specification keys are newer SDK APIs.
            // On iOS 15–16, nil asks VideoToolbox to use its system default.
            decoderSpecification = nil
        }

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

        if #available(iOS 17.0, *) {
            var hardwareValue: CFTypeRef?
            let propertyStatus = VTSessionCopyProperty(
                createdSession,
                key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                allocator: kCFAllocatorDefault,
                valueOut: &hardwareValue
            )
            if propertyStatus == noErr, let hardwareNumber = hardwareValue as? NSNumber {
                self.isHardwareAccelerated = hardwareNumber.boolValue
                self.hardwareStatusKnown = true
            }
            // A diagnostic query failure must not disable otherwise valid
            // decoding. Keep the state unknown rather than inventing a value.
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
        infoFlags: VTDecodeInfoFlags,
        imageBuffer: CVImageBuffer?,
        presentationTime: CMTime,
        duration: CMTime
    ) {
        lock.lock()
        let isCurrent = !invalidated && callbackGeneration == generation
        guard isCurrent else {
            lock.unlock()
            return
        }
        if infoFlags.contains(.frameDropped) {
            droppedFrameCount += 1
            let count = droppedFrameCount
            let diagnostic = diagnosticHandler
            let dropped = droppedFrameHandler
            lock.unlock()
            diagnostic?("VT_FRAME_DROPPED count=\(count) flags=0x\(String(infoFlags.rawValue, radix: 16)) pts=\(CMTimeGetSeconds(presentationTime))")
            dropped?(presentationTime, infoFlags, callbackGeneration)
            return
        }
        lock.unlock()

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
