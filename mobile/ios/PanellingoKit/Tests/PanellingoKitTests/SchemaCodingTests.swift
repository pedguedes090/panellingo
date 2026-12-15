import XCTest
@testable import PanellingoKit

final class SchemaCodingTests: XCTestCase {
    func testTranslateResponseDecodesRegionsWithGeometryAndStyle() throws {
        let json = """
        {
          "source": "こんにちは",
          "translation": "Xin chào",
          "engine": "lens",
          "cached": true,
          "image_width": 800,
          "image_height": 1200,
          "regions": [
            {
              "id": 12,
              "source": "こんにちは",
              "translation": "Xin chào",
              "box": {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.05, "angle": -3.5},
              "writing_direction": "vertical",
              "alignment": "center",
              "text_color": "#111111",
              "background_color": "#ffffff",
              "status": "refined",
              "version": 3,
              "cached": true,
              "refined": true
            }
          ],
          "timings_ms": {"ocr": 390.5, "post_edit": 516}
        }
        """
        let response = try JSONDecoder().decode(TranslateResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.engine, "lens")
        XCTAssertTrue(response.cached)
        XCTAssertEqual(response.imageWidth, 800)
        XCTAssertEqual(response.imageHeight, 1200)
        XCTAssertEqual(response.timingsMs["ocr"] ?? 0, 390.5, accuracy: 1e-9)
        XCTAssertEqual(response.timingsMs["post_edit"] ?? 0, 516, accuracy: 1e-9)
        // The route never fills detected_language, so it must default.
        XCTAssertEqual(response.detectedLanguage, "")

        let region = try XCTUnwrap(response.regions.first)
        XCTAssertEqual(region.id, 12)
        XCTAssertEqual(region.box.angle, -3.5, accuracy: 1e-9)
        XCTAssertEqual(region.writingDirection, .vertical)
        XCTAssertEqual(region.alignment, .center)
        XCTAssertEqual(region.textColor, "#111111")
        XCTAssertEqual(region.status, .refined)
        XCTAssertEqual(region.version, 3)
        XCTAssertTrue(region.refined)
    }

    func testTranslateResponseToleratesAnEmptyOrPartialBody() throws {
        let empty = try JSONDecoder().decode(TranslateResponse.self, from: Data("{}".utf8))
        XCTAssertEqual(empty.regions, [])
        XCTAssertEqual(empty.timingsMs, [:])
        XCTAssertEqual(empty.imageWidth, 0)
    }

    func testStoredSegmentDecodesTheExportRow() throws {
        let json = """
        {
          "id": 7, "image_hash": "abc123", "series_id": "one-piece",
          "chapter": 12, "page": 3, "ord": 1,
          "box": {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.4, "angle": 0.0},
          "source_raw": "こんにちは", "translation": "Xin chào", "engine": "lens",
          "writing_direction": "vertical", "alignment": "left",
          "text_color": null, "background_color": "#ffffff",
          "status": "confirmed", "version": 2,
          "created_at": "2024-01-01 00:00:00", "updated_at": "2024-01-02 00:00:00"
        }
        """
        let segment = try JSONDecoder().decode(StoredSegment.self, from: Data(json.utf8))
        XCTAssertEqual(segment.id, 7)
        XCTAssertEqual(segment.imageHash, "abc123")
        XCTAssertEqual(segment.seriesID, "one-piece")
        XCTAssertEqual(segment.chapter, 12)
        XCTAssertEqual(segment.page, 3)
        XCTAssertEqual(segment.ord, 1)
        XCTAssertEqual(segment.source, "こんにちは")
        XCTAssertEqual(segment.status, .confirmed)
        XCTAssertNil(segment.textColor)
        XCTAssertEqual(segment.backgroundColor, "#ffffff")
        XCTAssertEqual(segment.updatedAt, "2024-01-02 00:00:00")
    }

    func testStoredSegmentKeepsTheServerKeyNamesWhenEncoded() throws {
        let segment = StoredSegment(
            id: 1,
            imageHash: "hash",
            seriesID: "series",
            chapter: nil,
            page: nil,
            ord: 0,
            box: NormalizedBox(x: 0, y: 0, w: 1, h: 1),
            source: "source",
            translation: "translation",
            engine: "engine",
            status: .draft,
            version: 4
        )
        let data = try JSONEncoder().encode(segment)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["source_raw"] as? String, "source")
        XCTAssertNotNil(object["image_hash"])
        XCTAssertNotNil(object["series_id"])
        XCTAssertNotNil(object["writing_direction"])
        XCTAssertNotNil(object["created_at"])
        XCTAssertEqual(object["version"] as? Int, 4)
        XCTAssertNil(object["source"], "the wire format uses source_raw")
    }

    func testStoredSegmentRoundTrips() throws {
        let original = StoredSegment(
            id: 3,
            imageHash: "h",
            seriesID: "s",
            chapter: 1,
            page: 2,
            ord: 5,
            box: NormalizedBox(x: 0.1, y: 0.1, w: 0.2, h: 0.2, angle: 2),
            source: "src",
            translation: "dst",
            engine: "apple-translation",
            writingDirection: .vertical,
            alignment: .right,
            textColor: "#000000",
            backgroundColor: "#ffffff",
            status: .confirmed,
            version: 9,
            createdAt: "a",
            updatedAt: "b"
        )
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(StoredSegment.self, from: data), original)
    }

    func testTranslateRequestEncodesSnakeCaseAndDecodesItsOwnImage() throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47])
        let request = TranslateRequest(imageData: bytes, seriesID: "one-piece", chapter: 12, page: 3, pad: 1.5)
        let data = try JSONEncoder().encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["series_id"] as? String, "one-piece")
        XCTAssertEqual(object["chapter"] as? Int, 12)
        XCTAssertEqual(object["page"] as? Int, 3)
        XCTAssertEqual(object["pad"] as? Double, 1.5)
        XCTAssertEqual(request.imageBytes, bytes)
    }

    func testBase64PayloadStripsADataURLPrefix() {
        let bytes = Data([1, 2, 3, 4])
        let encoded = bytes.base64EncodedString()
        XCTAssertEqual(TranslateRequest.imageBytes(from: encoded), bytes)
        XCTAssertEqual(TranslateRequest.imageBytes(from: "data:image/png;base64,\(encoded)"), bytes)
        XCTAssertNil(TranslateRequest.imageBytes(from: "not base64!!"))
        XCTAssertEqual(TranslateRequest.padRange, 1.0...3.0)
    }

    func testHistoryTermAndSeriesRowsDecode() throws {
        let history = try JSONDecoder().decode(
            SegmentHistoryEntry.self,
            from: Data(#"{"segment_id": 4, "version": 2, "translation": "cũ", "status": "draft", "edited_by": "u1", "created_at": "2024"}"#.utf8)
        )
        XCTAssertEqual(history.segmentID, 4)
        XCTAssertEqual(history.editedBy, "u1")

        let term = try JSONDecoder().decode(
            TermRecord.self,
            from: Data(#"{"id": 2, "series_id": "s", "source_term": "海賊", "target_term": "hải tặc", "pos": "noun", "notes": "", "aliases": ["海賊王"], "created_at": "2024"}"#.utf8)
        )
        XCTAssertEqual(term.aliases, ["海賊王"])
        XCTAssertEqual(term.targetTerm, "hải tặc")

        let series = try JSONDecoder().decode(
            SeriesRecord.self,
            from: Data(#"{"id": "s", "title": "One Piece", "site": "example", "created_at": "2024", "segments": 42}"#.utf8)
        )
        XCTAssertEqual(series.segmentCount, 42)

        let bare = try JSONDecoder().decode(SeriesRecord.self, from: Data(#"{"id": "s"}"#.utf8))
        XCTAssertNil(bare.segmentCount)
    }

    func testEnvelopesDecodeTheirPayload() throws {
        let segments = try JSONDecoder().decode(
            SegmentsEnvelope.self,
            from: Data(#"{"segments": [{"id": 1, "box": {"x": 0, "y": 0, "w": 1, "h": 1}}]}"#.utf8)
        )
        XCTAssertEqual(segments.segments.count, 1)
        XCTAssertEqual(segments.segments[0].id, 1)

        let empty = try JSONDecoder().decode(SegmentsEnvelope.self, from: Data("{}".utf8))
        XCTAssertEqual(empty.segments, [])

        let settings = try JSONDecoder().decode(
            SettingsEnvelope.self,
            from: Data(#"{"settings": [{"user_id": "", "series_id": "s", "key": "font", "value": "14"}], "effective": {"font": "14"}}"#.utf8)
        )
        XCTAssertEqual(settings.effective["font"], "14")
        XCTAssertEqual(settings.settings.first?.seriesID, "s")

        let history = try JSONDecoder().decode(HistoryEnvelope.self, from: Data("{}".utf8))
        XCTAssertEqual(history.history, [])

        let terms = try JSONDecoder().decode(TermsEnvelope.self, from: Data(#"{"terms": []}"#.utf8))
        XCTAssertEqual(terms.terms, [])

        let series = try JSONDecoder().decode(SeriesEnvelope.self, from: Data(#"{"series": [{"id": "a", "title": "A"}]}"#.utf8))
        XCTAssertEqual(series.series.count, 1)
    }

    func testPingAckAndRefinePayloadsDecode() throws {
        let ping = try JSONDecoder().decode(
            PingResponse.self,
            from: Data(#"{"ok": true, "version": "1.1.0", "engine": "lens", "post_edit": true, "subscribers": 2}"#.utf8)
        )
        XCTAssertTrue(ping.postEdit)
        XCTAssertEqual(ping.subscribers, 2)

        let ack = try JSONDecoder().decode(
            AckResponse.self,
            from: Data(#"{"ok": true, "detail": {"effective": {"font": "14"}}}"#.utf8)
        )
        XCTAssertTrue(ack.ok)
        XCTAssertEqual(ack.detail?["effective"]?["font"]?.stringValue, "14")

        let outcome = try JSONDecoder().decode(RefineOutcome.self, from: Data(#"{"updated": 12, "candidates": 20}"#.utf8))
        XCTAssertEqual(outcome.updated, 12)
        XCTAssertEqual(outcome.candidates, 20)

        let created = try JSONDecoder().decode(TermCreatedResponse.self, from: Data(#"{"ok": true, "id": 5}"#.utf8))
        XCTAssertEqual(created.id, 5)
    }

    func testExportFormatsExposeTheirWireValues() {
        XCTAssertEqual(ExportFormat.jsonl.rawValue, "jsonl")
        XCTAssertEqual(ExportFormat.coco.mediaType, "application/json")
        XCTAssertEqual(ExportFormat.jsonl.mediaType, "application/x-ndjson")
        XCTAssertEqual(ExportFormat.coco.fileExtension, "json")
    }
}
