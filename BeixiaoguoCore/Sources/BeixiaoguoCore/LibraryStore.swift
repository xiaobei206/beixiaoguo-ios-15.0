import Foundation

public struct LibraryItem: Codable, Hashable, Identifiable, Sendable {
    public var seriesID: String
    public var title: String
    public var coverURL: String
    public var subtitle: String
    public var id: String { seriesID }

    public init(seriesID: String, title: String, coverURL: String = "", subtitle: String = "") {
        self.seriesID = seriesID
        self.title = title
        self.coverURL = coverURL
        self.subtitle = subtitle
    }
}

public struct WatchRecord: Codable, Hashable, Identifiable, Sendable {
    public var seriesID: String
    public var title: String
    public var coverURL: String
    public var episodeID: String
    public var episodeNumber: Int
    public var position: Double
    public var duration: Double
    public var updatedAt: Date
    public var id: String { seriesID }

    public init(seriesID: String, title: String, coverURL: String, episodeID: String,
                episodeNumber: Int, position: Double, duration: Double, updatedAt: Date = Date()) {
        self.seriesID = seriesID
        self.title = title
        self.coverURL = coverURL
        self.episodeID = episodeID
        self.episodeNumber = episodeNumber
        self.position = max(0, position.isFinite ? position : 0)
        self.duration = max(0, duration.isFinite ? duration : 0)
        self.updatedAt = updatedAt
    }
}

public struct ProgressSnapshot {
    public let seriesID: String
    public let title: String
    public let coverURL: String
    public let episodeID: String
    public let episodeNumber: Int
    public let position: Double
    public let duration: Double

    public init(seriesID: String, title: String, coverURL: String, episodeID: String,
                episodeNumber: Int, position: Double, duration: Double) {
        self.seriesID = seriesID
        self.title = title
        self.coverURL = coverURL
        self.episodeID = episodeID
        self.episodeNumber = episodeNumber
        self.position = position
        self.duration = duration
    }
}

final class LocalLibraryStore {
    private let directory: URL
    private let writeQueue = DispatchQueue(label: "com.beixiaoguo.library-store.write")

    init() {
        let root = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory

        var location = root.appendingPathComponent("Beixiaoguo", isDirectory: true)
        try? FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? location.setResourceValues(values)
        directory = location
    }

    func load<T: Decodable>(_ type: T.Type, name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Enqueues an immutable value snapshot; writes are serialized in call order.
    func save<T: Encodable & Sendable>(_ value: T, name: String) {
        writeQueue.async { [directory] in
            do {
                let data = try JSONEncoder().encode(value)
                try data.write(to: directory.appendingPathComponent(name), options: .atomic)
            } catch {
                debugLog("LibraryStore write failed name=\(name) error=\(error.localizedDescription)")
            }
        }
    }

    /// Waits for all previously enqueued writes. Call from lifecycle/background
    /// completion paths, never from a frame or scrolling callback.
    func flush() {
        writeQueue.sync {}
    }

    /// Calls completion on the serial write queue after all enqueued writes finish.
    /// This variant lets app lifecycle code avoid synchronously blocking MainActor.
    func flush(completion: @escaping () -> Void) {
        writeQueue.async(execute: completion)
    }
}
