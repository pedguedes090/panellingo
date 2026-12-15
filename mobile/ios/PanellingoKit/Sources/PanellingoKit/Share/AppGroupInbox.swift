import Foundation

/// One page the Share Extension handed to the app.
public struct InboxItem: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var createdAt: Date
    public var seriesID: String
    public var chapter: Int?
    public var page: Int?
    public var width: Int
    public var height: Int
    public var sourceApp: String?
    public var fileName: String

    public init(
        id: String,
        createdAt: Date,
        seriesID: String = "default",
        chapter: Int? = nil,
        page: Int? = nil,
        width: Int = 0,
        height: Int = 0,
        sourceApp: String? = nil,
        fileName: String = AppGroupInbox.imageFileName
    ) {
        self.id = id
        self.createdAt = createdAt
        self.seriesID = seriesID
        self.chapter = chapter
        self.page = page
        self.width = width
        self.height = height
        self.sourceApp = sourceApp
        self.fileName = fileName
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case seriesID = "series_id"
        case chapter
        case page
        case width
        case height
        case sourceApp = "source_app"
        case fileName = "file_name"
    }
}

/// File handoff between the Share Extension and the app, over an App Group
/// container.
///
/// Each item is a directory holding `image.png` and `item.json`, written to a
/// staging directory first and then moved into place, so a reader never sees a
/// half-written page. The extension may be killed mid-write; anything without a
/// readable `item.json` is treated as garbage and skipped rather than crashing.
public struct AppGroupInbox: Sendable {
    public static let directoryName = "Inbox"
    public static let imageFileName = "image.png"
    public static let manifestFileName = "item.json"

    /// The App Group container root, from
    /// `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`.
    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = rootURL
    }

    public var directoryURL: URL {
        rootURL.appendingPathComponent(Self.directoryName, isDirectory: true)
    }

    public func itemDirectoryURL(for id: String) -> URL {
        directoryURL.appendingPathComponent(id, isDirectory: true)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    @discardableResult
    public func enqueue(
        imageData: Data,
        seriesID: String = "default",
        chapter: Int? = nil,
        page: Int? = nil,
        width: Int = 0,
        height: Int = 0,
        sourceApp: String? = nil,
        createdAt: Date = Date(),
        id: String = UUID().uuidString.lowercased()
    ) throws -> InboxItem {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let staging = directoryURL.appendingPathComponent(".staging-\(id)", isDirectory: true)
        let destination = itemDirectoryURL(for: id)
        try? fileManager.removeItem(at: staging)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        let item = InboxItem(
            id: id,
            createdAt: createdAt,
            seriesID: seriesID,
            chapter: chapter,
            page: page,
            width: width,
            height: height,
            sourceApp: sourceApp
        )
        try imageData.write(to: staging.appendingPathComponent(Self.imageFileName), options: .atomic)
        try Self.encoder.encode(item).write(
            to: staging.appendingPathComponent(Self.manifestFileName),
            options: .atomic
        )

        try? fileManager.removeItem(at: destination)
        try fileManager.moveItem(at: staging, to: destination)
        return item
    }

    /// Pending pages, oldest first.
    public func pending() throws -> [InboxItem] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directoryURL.path) else { return [] }
        let entries = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        var items: [InboxItem] = []
        for entry in entries {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let manifest = entry.appendingPathComponent(Self.manifestFileName)
            guard let data = try? Data(contentsOf: manifest) else { continue }
            guard let item = try? Self.decoder.decode(InboxItem.self, from: data) else { continue }
            guard fileManager.fileExists(atPath: entry.appendingPathComponent(item.fileName).path) else { continue }
            items.append(item)
        }
        return items.sorted { first, second in
            if first.createdAt != second.createdAt { return first.createdAt < second.createdAt }
            return first.id < second.id
        }
    }

    public func imageData(for item: InboxItem) throws -> Data {
        try Data(contentsOf: itemDirectoryURL(for: item.id).appendingPathComponent(item.fileName))
    }

    public func imageURL(for item: InboxItem) -> URL {
        itemDirectoryURL(for: item.id).appendingPathComponent(item.fileName)
    }

    public func remove(_ item: InboxItem) throws {
        let directory = itemDirectoryURL(for: item.id)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// Drop the whole queue, including directories an interrupted write left behind.
    public func removeAll() throws {
        guard FileManager.default.fileExists(atPath: directoryURL.path) else { return }
        try FileManager.default.removeItem(at: directoryURL)
    }
}
