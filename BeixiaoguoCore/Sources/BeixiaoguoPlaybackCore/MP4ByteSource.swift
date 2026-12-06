import Foundation

/// Exact-range access to a progressive MP4 byte source. Implementations must
/// return the requested bytes in file order and keep media-body storage under
/// the caller's explicit memory policy.
public protocol MP4ByteSource: Sendable {
    /// Total source length in bytes.
    func byteCount() async throws -> Int64

    /// Reads exactly `length` bytes beginning at `offset`.
    /// Implementations may reuse an in-memory prefix/cache but must not silently
    /// return a truncated range.
    func read(offset: Int64, length: Int) async throws -> Data
}

public enum MP4ByteSourceError: Error, Equatable, LocalizedError {
    case invalidRange
    case rangeOutOfBounds
    case incompleteRead(expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidRange:
            return "The requested MP4 byte range is invalid."
        case .rangeOutOfBounds:
            return "The requested MP4 byte range exceeds the source length."
        case let .incompleteRead(expected, actual):
            return "MP4 byte source returned an incomplete range (expected \\(expected), got \\(actual))."
        }
    }
}
