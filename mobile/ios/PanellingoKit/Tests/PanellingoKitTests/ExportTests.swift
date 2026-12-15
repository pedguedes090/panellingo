import XCTest
@testable import PanellingoKit

final class ExportTests: XCTestCase {
    private func segment(
        id: Int = 1,
        hash: String = "hash-a",
        series: String = "one-piece",
        chapter: Int? = 1,
        source: String = "こんにちは",
        translation: String = "Xin chào",
        status: RegionStatus = .refined,
        box: NormalizedBox = NormalizedBox(x: 0.1, y: 0.2, w: 0.3, h: 0.4),
        direction: WritingDirection = .horizontal
    ) -> StoredSegment {
        StoredSegment(
            id: id,
            imageHash: hash,
            seriesID: series,
            chapter: chapter,
            page: 1,
            ord: id,
            box: box,
            source: source,
            translation: translation,
            engine: "apple-translation",
            writingDirection: direction,
            status: status,
            version: 1,
            createdAt: "2024-01-01 00:00:00",
            updatedAt: "2024-01-01 00:00:00"
        )
    }

    // MARK: - Segment JSONL

    func testSegmentJSONLIsOneObjectPerLineAndNewlineTerminated() throws {
        let text = try JSONLExport.segments([segment(id: 1), segment(id: 2, source: "世界", translation: "thế giới")])
        XCTAssertTrue(text.hasSuffix("\n"))
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        XCTAssertEqual(lines.count, 2)

        let first = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        XCTAssertEqual(first["id"] as? Int, 1)
        XCTAssertEqual(first["source_raw"] as? String, "こんにちは")
        XCTAssertEqual(first["box"].flatMap { $0 as? [String: Double] }?["w"], 0.3)
    }

    func testEmptySegmentExportIsEmptyNotANewline() throws {
        XCTAssertEqual(try JSONLExport.segments([]), "")
        XCTAssertEqual(try JSONLExport.pairs([]), "")
        XCTAssertEqual(try JSONLExport.terms([]), "")
    }

    // MARK: - pairs.jsonl

    func testPairsDeduplicateByNormalisedSource() {
        let rows = JSONLExport.pairRows(from: [
            segment(id: 1, source: "ＨＥＬＬＯ", translation: "xin chào", status: .draft),
            segment(id: 2, source: " hello ", translation: "chào bạn", status: .refined)
        ])
        XCTAssertEqual(rows.count, 1)
        // The last non-confirmed draft of a source wins, as in dataset.py.
        XCTAssertEqual(rows[0].translation, "chào bạn")
        XCTAssertEqual(rows[0].status, .refined)
    }

    func testAConfirmedLineBeatsAMachineDraft() {
        let rows = JSONLExport.pairRows(from: [
            segment(id: 1, source: "海賊", translation: "hải tặc", status: .confirmed),
            segment(id: 2, source: "海賊", translation: "cướp biển", status: .refined)
        ])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].translation, "hải tặc")
        XCTAssertEqual(rows[0].status, .confirmed)
    }

    func testBlankTranslationsAndBlankSourcesAreDropped() {
        let rows = JSONLExport.pairRows(from: [
            segment(id: 1, source: "空", translation: "  \n "),
            segment(id: 2, source: "   ", translation: "không"),
            segment(id: 3, source: "本", translation: "sách")
        ])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].source, "本")
    }

    func testPairsAreSortedBySeriesThenSource() throws {
        let rows = JSONLExport.pairRows(from: [
            segment(id: 1, series: "zeta", source: "b"),
            segment(id: 2, series: "alpha", source: "c"),
            segment(id: 3, series: "alpha", source: "a")
        ])
        XCTAssertEqual(rows.map(\.seriesID), ["alpha", "alpha", "zeta"])
        XCTAssertEqual(rows.map(\.source), ["a", "c", "b"])

        let text = try JSONLExport.pairs([
            segment(id: 1, series: "zeta", source: "b"),
            segment(id: 2, series: "alpha", source: "c"),
            segment(id: 3, series: "alpha", source: "a")
        ])
        let decoded = try text.split(separator: "\n").map {
            try JSONDecoder().decode(TranslationPair.self, from: Data($0.utf8))
        }
        XCTAssertEqual(decoded.map(\.source), ["a", "c", "b"])
        XCTAssertEqual(decoded.first?.seriesID, "alpha")
        XCTAssertEqual(decoded.first?.chapter, 1)
    }

    func testPairLineUsesTheDatasetKeys() throws {
        let text = try JSONLExport.pairs([segment()])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(object["series_id"] as? String, "one-piece")
        XCTAssertEqual(object["source"] as? String, "こんにちは")
        XCTAssertEqual(object["status"] as? String, "refined")
        XCTAssertNotNil(object["chapter"])
    }

    func testTermsJSONL() throws {
        let term = TermRecord(id: 1, seriesID: "s", sourceTerm: "海賊", targetTerm: "hải tặc", aliases: ["海賊王"])
        let text = try JSONLExport.terms([term])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(object["source_term"] as? String, "海賊")
        XCTAssertEqual(object["aliases"] as? [String], ["海賊王"])
    }

    // MARK: - COCO

    func testCOCOScalesBoxesByTheStoredImageSize() {
        let document = COCOExport.document(
            from: [segment(box: NormalizedBox(x: 0.25, y: 0.5, w: 0.5, h: 0.25))],
            imageSizes: ["hash-a": COCOImageSize(width: 400, height: 800)]
        )
        XCTAssertEqual(document.images.count, 1)
        XCTAssertEqual(document.images[0].id, 1)
        XCTAssertEqual(document.images[0].fileName, "hash-a.png")
        XCTAssertEqual(document.images[0].width, 400)
        XCTAssertEqual(document.images[0].seriesID, "one-piece")
        XCTAssertEqual(document.annotations.count, 1)
        let annotation = document.annotations[0]
        XCTAssertEqual(annotation.bbox, [100, 400, 200, 200])
        XCTAssertEqual(annotation.area, 40000, accuracy: 0.01)
        XCTAssertEqual(annotation.imageID, 1)
        XCTAssertEqual(annotation.categoryID, 1)
        XCTAssertEqual(annotation.isCrowd, 0)
        XCTAssertEqual(annotation.attributes.status, .refined)
        XCTAssertEqual(document.categories.first?.name, "text")
        XCTAssertEqual(document.licenses, [])
        XCTAssertEqual(document.info.version, "1.0")
    }

    func testCocoRoundsToTwoDecimals() {
        XCTAssertEqual(COCOExport.round2(0.0049), 0, accuracy: 1e-12)
        XCTAssertEqual(COCOExport.round2(1.239), 1.24, accuracy: 1e-12)
        XCTAssertEqual(COCOExport.round2(2.3450001), 2.35, accuracy: 1e-12)
        XCTAssertEqual(COCOExport.round2(.nan), 0, accuracy: 1e-12)

        let document = COCOExport.document(
            from: [segment(box: NormalizedBox(x: 0.123456, y: 0.1, w: 0.3333, h: 0.1))],
            imageSizes: ["hash-a": COCOImageSize(width: 333, height: 1000)]
        )
        // 0.123456 * 333 = 41.1108...
        XCTAssertEqual(document.annotations[0].bbox[0], 41.11, accuracy: 1e-9)
    }

    func testOneCocoImagePerHashInFirstAppearanceOrder() {
        let document = COCOExport.document(
            from: [
                segment(id: 1, hash: "b", status: .refined),
                segment(id: 2, hash: "a"),
                segment(id: 3, hash: "b")
            ],
            imageSizes: [
                "a": COCOImageSize(width: 10, height: 20),
                "b": COCOImageSize(width: 30, height: 40)
            ]
        )
        XCTAssertEqual(document.images.map(\.fileName), ["b.png", "a.png"])
        XCTAssertEqual(document.images.map(\.id), [1, 2])
        XCTAssertEqual(document.annotations.map(\.imageID), [1, 2, 1])
        XCTAssertEqual(document.annotations.map(\.id), [1, 2, 3])
    }

    func testMissingImageSizeFallsBackToZeroAndASyntheticFileName() {
        let document = COCOExport.document(
            from: [segment(id: 77, hash: "", box: NormalizedBox(x: 0.5, y: 0.5, w: 0.5, h: 0.5))],
            imageSizes: [:]
        )
        XCTAssertEqual(document.images.first?.fileName, "segment-77.png")
        XCTAssertEqual(document.images.first?.width, 0)
        XCTAssertEqual(document.annotations.first?.bbox, [0, 0, 0, 0])
        XCTAssertEqual(document.annotations.first?.area, 0)
    }

    func testEmptyCocoHasEmptyCollections() throws {
        let document = COCOExport.document(from: [], imageSizes: [:])
        XCTAssertEqual(document.images, [])
        XCTAssertEqual(document.annotations, [])
        let text = try COCOExport.string(from: [], imageSizes: [:])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual((object["images"] as? [Any])?.count, 0)
        XCTAssertEqual((object["annotations"] as? [Any])?.count, 0)
        XCTAssertEqual((object["categories"] as? [Any])?.count, 1)
    }

    func testCocoJSONUsesTheCocoKeys() throws {
        let text = try COCOExport.string(
            from: [segment(direction: .vertical)],
            imageSizes: ["hash-a": COCOImageSize(width: 100, height: 200)]
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertNotNil(object["info"])
        let image = try XCTUnwrap((object["images"] as? [[String: Any]])?.first)
        XCTAssertNotNil(image["file_name"])
        XCTAssertNotNil(image["series_id"])
        let annotation = try XCTUnwrap((object["annotations"] as? [[String: Any]])?.first)
        XCTAssertNotNil(annotation["image_id"])
        XCTAssertNotNil(annotation["category_id"])
        XCTAssertNotNil(annotation["iscrowd"])
        let attributes = try XCTUnwrap(annotation["attributes"] as? [String: Any])
        XCTAssertEqual(attributes["writing_direction"] as? String, "vertical")
        XCTAssertEqual(attributes["status"] as? String, "refined")
    }
}
