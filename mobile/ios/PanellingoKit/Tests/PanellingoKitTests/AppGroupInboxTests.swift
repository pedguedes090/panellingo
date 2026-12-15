import XCTest
@testable import PanellingoKit

final class AppGroupInboxTests: XCTestCase {
    private var root: URL!
    private var inbox: AppGroupInbox!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("panellingo-inbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        inbox = AppGroupInbox(rootURL: root)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        inbox = nil
        root = nil
    }

    func testEnqueueThenReadBackTheImage() throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let item = try inbox.enqueue(
            imageData: bytes,
            seriesID: "one-piece",
            chapter: 12,
            page: 3,
            width: 800,
            height: 1200,
            sourceApp: "com.apple.mobileslideshow"
        )

        let pending = try inbox.pending()
        XCTAssertEqual(pending.count, 1)
        let stored = try XCTUnwrap(pending.first)
        XCTAssertEqual(stored.id, item.id)
        XCTAssertEqual(stored.seriesID, "one-piece")
        XCTAssertEqual(stored.chapter, 12)
        XCTAssertEqual(stored.page, 3)
        XCTAssertEqual(stored.width, 800)
        XCTAssertEqual(stored.height, 1200)
        XCTAssertEqual(stored.sourceApp, "com.apple.mobileslideshow")
        XCTAssertEqual(stored.fileName, AppGroupInbox.imageFileName)
        XCTAssertEqual(try inbox.imageData(for: stored), bytes)
    }

    func testPendingIsOrderedByCreationTime() throws {
        let early = Date(timeIntervalSince1970: 1_000)
        let late = Date(timeIntervalSince1970: 2_000)
        let second = try inbox.enqueue(imageData: Data([2]), createdAt: late, id: "b")
        let first = try inbox.enqueue(imageData: Data([1]), createdAt: early, id: "a")

        XCTAssertEqual(try inbox.pending().map(\.id), [first.id, second.id])
    }

    func testPendingIsEmptyWhenNothingWasShared() throws {
        XCTAssertEqual(try inbox.pending(), [])
        let fresh = AppGroupInbox(rootURL: root.appendingPathComponent("absent", isDirectory: true))
        XCTAssertEqual(try fresh.pending(), [])
    }

    func testRemovingAnItemEmptiesTheQueue() throws {
        let item = try inbox.enqueue(imageData: Data([1]))
        try inbox.remove(item)
        XCTAssertEqual(try inbox.pending(), [])
        // Removing twice is not an error.
        try inbox.remove(item)
    }

    func testRemoveAllDropsEverything() throws {
        try inbox.enqueue(imageData: Data([1]))
        try inbox.enqueue(imageData: Data([2]))
        try inbox.removeAll()
        XCTAssertEqual(try inbox.pending(), [])
    }

    func testADirectoryWithoutAManifestIsIgnored() throws {
        try FileManager.default.createDirectory(
            at: inbox.itemDirectoryURL(for: "broken"),
            withIntermediateDirectories: true
        )
        try Data([1, 2, 3]).write(to: inbox.itemDirectoryURL(for: "broken").appendingPathComponent("image.png"))
        XCTAssertEqual(try inbox.pending(), [])
    }

    func testAnItemWhoseImageVanishedIsIgnored() throws {
        let item = try inbox.enqueue(imageData: Data([1]))
        try FileManager.default.removeItem(at: inbox.imageURL(for: item))
        XCTAssertEqual(try inbox.pending(), [])
    }

    func testTheStagingDirectoryIsNeverReadableAsAnItem() throws {
        let item = try inbox.enqueue(imageData: Data([1]))
        // A staging directory left behind by a killed extension is hidden.
        try FileManager.default.createDirectory(
            at: inbox.directoryURL.appendingPathComponent(".staging-\(UUID().uuidString)"),
            withIntermediateDirectories: true
        )
        XCTAssertEqual(try inbox.pending().map(\.id), [item.id])
    }

    func testTheManifestIsHumanReadableAndStable() throws {
        let item = try inbox.enqueue(
            imageData: Data([1]),
            seriesID: "s",
            width: 10,
            height: 20,
            createdAt: Date(timeIntervalSince1970: 0),
            id: "fixed"
        )
        let manifest = inbox.itemDirectoryURL(for: item.id).appendingPathComponent(AppGroupInbox.manifestFileName)
        let text = try String(contentsOf: manifest, encoding: .utf8)
        XCTAssertTrue(text.contains("\"id\""))
        XCTAssertTrue(text.contains("\"series_id\""))
        XCTAssertTrue(text.contains("1970-01-01"))
        XCTAssertTrue(text.contains("\"created_at\""))
    }
}
