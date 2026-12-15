import XCTest
@testable import PanellingoKit

final class WritingDirectionTests: XCTestCase {
    func testServerValuesDecodeAndUnknownFallsBackToHorizontal() {
        XCTAssertEqual(WritingDirection(serverValue: "vertical"), .vertical)
        XCTAssertEqual(WritingDirection(serverValue: " Vertical "), .vertical)
        XCTAssertEqual(WritingDirection(serverValue: ""), .horizontal)
        XCTAssertEqual(WritingDirection(serverValue: "rtl"), .horizontal)
    }

    func testStatusAndAlignmentFallBackToTheSchemaDefaults() {
        XCTAssertEqual(RegionStatus(serverValue: "refined"), .refined)
        XCTAssertEqual(RegionStatus(serverValue: "CONFIRMED"), .confirmed)
        XCTAssertEqual(RegionStatus(serverValue: "garbage"), .draft)
        XCTAssertEqual(RegionAlignment(serverValue: "center"), .center)
        XCTAssertEqual(RegionAlignment(serverValue: "???"), .left)
    }

    func testDecodingAnUnknownDirectionFromJSONDoesNotThrow() throws {
        let json = Data(#""sideways""#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(WritingDirection.self, from: json), .horizontal)
    }

    func testTallJapaneseColumnIsVertical() {
        let box = NormalizedBox(x: 0.1, y: 0.1, w: 0.05, h: 0.3)
        XCTAssertEqual(WritingDirectionHeuristic.detect(text: "こんにちは", box: box), .vertical)
        XCTAssertEqual(WritingDirectionHeuristic.detect(text: "世界", box: box), .vertical)
    }

    func testJapaneseWithSpacesStaysHorizontal() {
        let box = NormalizedBox(x: 0.1, y: 0.1, w: 0.05, h: 0.3)
        XCTAssertEqual(WritingDirectionHeuristic.detect(text: "こんにちは 世界", box: box), .horizontal)
    }

    func testWideBoxIsHorizontalEvenForJapanese() {
        let box = NormalizedBox(x: 0.1, y: 0.1, w: 0.4, h: 0.2)
        XCTAssertEqual(WritingDirectionHeuristic.detect(text: "こんにちは", box: box), .horizontal)
    }

    func testKoreanAndLatinStayHorizontalInTallBoxes() {
        let box = NormalizedBox(x: 0.1, y: 0.1, w: 0.05, h: 0.3)
        XCTAssertEqual(WritingDirectionHeuristic.detect(text: "안녕하세요", box: box), .horizontal)
        XCTAssertEqual(WritingDirectionHeuristic.detect(text: "HELLO", box: box), .horizontal)
    }

    func testDegenerateBoxIsHorizontal() {
        XCTAssertEqual(
            WritingDirectionHeuristic.detect(text: "世界", box: NormalizedBox(x: 0.1, y: 0.1, w: 0, h: 0)),
            .horizontal
        )
    }

    func testHalfwidthKatakanaCountsAsVerticalScript() {
        let box = NormalizedBox(x: 0.1, y: 0.1, w: 0.05, h: 0.3)
        XCTAssertEqual(WritingDirectionHeuristic.detect(text: "ｺﾝﾆﾁﾊ", box: box), .vertical)
    }
}
