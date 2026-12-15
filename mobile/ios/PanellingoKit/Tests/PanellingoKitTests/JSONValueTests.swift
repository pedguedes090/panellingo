import XCTest
@testable import PanellingoKit

final class JSONValueTests: XCTestCase {
    func testDecodesEveryShapeAndRoundTrips() throws {
        let json = """
        {
          "ok": true,
          "segments": 12,
          "rate": 0.75,
          "engine": "lens",
          "missing": null,
          "nested": {"list": [1, "two", false]}
        }
        """
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        XCTAssertEqual(value["ok"]?.boolValue, true)
        XCTAssertEqual(value["segments"]?.intValue, 12)
        XCTAssertEqual(value["rate"]?.doubleValue ?? 0, 0.75, accuracy: 1e-9)
        XCTAssertEqual(value["engine"]?.stringValue, "lens")
        XCTAssertEqual(value["missing"], JSONValue.null)
        XCTAssertEqual(value["nested"]?["list"]?.arrayValue?.count, 3)
        XCTAssertEqual(value["nested"]?["list"]?.arrayValue?[1].stringValue, "two")

        let encoded = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: encoded)
        XCTAssertEqual(decoded, value)
    }

    func testAccessorsReturnNilForTheWrongCase() throws {
        let value = JSONValue.string("x")
        XCTAssertEqual(value.stringValue, "x")
        XCTAssertNil(value.intValue)
        XCTAssertNil(value.boolValue)
        XCTAssertNil(value.arrayValue)
        XCTAssertNil(value.objectValue)
        XCTAssertNil(value["anything"])

        XCTAssertNil(JSONValue.number(.infinity).intValue)
        XCTAssertEqual(JSONValue.number(3.9).intValue, 3)
    }

    func testDecodesAStatsPayload() throws {
        let json = """
        {
          "segments": 54, "images": 12, "series": 2, "terms": 8,
          "confirmed": 20, "refined": 30, "draft": 4,
          "cache_hit_rate": 0.8123, "image_cache_hit_rate": 0.25,
          "glossary_hits": 6, "glossary_hit_rate": 0.1111
        }
        """
        let stats = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        XCTAssertEqual(stats["segments"]?.intValue, 54)
        XCTAssertEqual(stats["cache_hit_rate"]?.doubleValue ?? 0, 0.8123, accuracy: 1e-9)
        XCTAssertNil(stats["users"])
    }

    func testNullEncodesAsJsonNull() throws {
        let data = try JSONEncoder().encode(JSONValue.null)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "null")
    }
}
