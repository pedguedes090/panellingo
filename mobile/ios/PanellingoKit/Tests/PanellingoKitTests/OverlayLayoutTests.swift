import XCTest
@testable import PanellingoKit

final class OverlayLayoutTests: XCTestCase {
    /// Synthetic metrics: a monospace-ish block that wraps at `maxWidth`.
    private func measurer(
        textLength: Int,
        maxWidth: Double,
        characterWidth: Double = 0.6,
        lineHeight: Double = 1.25
    ) -> (Double) -> TextMetrics {
        { size in
            let advance = max(size * characterWidth, 0.001)
            let perLine = max(1, Int(maxWidth / advance))
            let lines = max(1, (textLength + perLine - 1) / perLine)
            return TextMetrics(
                width: min(maxWidth, Double(min(textLength, perLine)) * advance),
                height: Double(lines) * size * lineHeight
            )
        }
    }

    func testStartingSizeFollowsTheTighterAxis() {
        // min(height * 0.42, width * 0.18) = 18 for a square 100pt box.
        XCTAssertEqual(OverlayFontFitter.startingSize(in: PixelRect(x: 0, y: 0, width: 100, height: 100)), 18, accuracy: 1e-9)
        // A narrow box is width-bound.
        XCTAssertEqual(OverlayFontFitter.startingSize(in: PixelRect(x: 0, y: 0, width: 20, height: 400)), 9, accuracy: 1e-9)
        // Never above the cap.
        XCTAssertEqual(OverlayFontFitter.startingSize(in: PixelRect(x: 0, y: 0, width: 2000, height: 2000)), 20, accuracy: 1e-9)
    }

    func testOverflowUsesAOnePointSlack() {
        let rect = PixelRect(x: 0, y: 0, width: 60, height: 30)
        XCTAssertFalse(OverlayFontFitter.overflows(TextMetrics(width: 60.5, height: 30.5), in: rect))
        XCTAssertTrue(OverlayFontFitter.overflows(TextMetrics(width: 61.5, height: 10), in: rect))
        XCTAssertTrue(OverlayFontFitter.overflows(TextMetrics(width: 10, height: 31.5), in: rect))
    }

    func testShortLineGrowsToTheMaximum() {
        let rect = PixelRect(x: 0, y: 0, width: 200, height: 200)
        let size = OverlayFontFitter.fit(text: "ĐÙNG!!", in: rect, measure: measurer(textLength: 6, maxWidth: rect.width))
        XCTAssertEqual(size, OverlayFontFitter.maximumSize, accuracy: 1e-9)
    }

    func testDenseBlockShrinksToTheMinimumSize() {
        let rect = PixelRect(x: 0, y: 0, width: 60, height: 30)
        let text = String(repeating: "あ", count: 400)
        let size = OverlayFontFitter.fit(text: text, in: rect, measure: measurer(textLength: text.count, maxWidth: rect.width))
        XCTAssertEqual(size, OverlayFontFitter.minimumSize, accuracy: 1e-9)
    }

    func testFitStaysInsideTheBoundsForAMediumBlock() {
        let rect = PixelRect(x: 0, y: 0, width: 120, height: 90)
        let text = String(repeating: "a", count: 40)
        let measure = measurer(textLength: text.count, maxWidth: rect.width)
        let size = OverlayFontFitter.fit(text: text, in: rect, measure: measure)
        XCTAssertGreaterThanOrEqual(size, OverlayFontFitter.minimumSize)
        XCTAssertLessThanOrEqual(size, OverlayFontFitter.maximumSize)
        XCTAssertFalse(OverlayFontFitter.overflows(measure(size), in: rect))
    }

    func testDegenerateRectFallsBackToTheMinimumSize() {
        let rect = PixelRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(
            OverlayFontFitter.fit(text: "x", in: rect, measure: measurer(textLength: 1, maxWidth: 1)),
            OverlayFontFitter.minimumSize,
            accuracy: 1e-9
        )
        XCTAssertEqual(
            OverlayFontFitter.fit(text: "x", in: .zero, measure: { _ in .zero }),
            OverlayFontFitter.minimumSize,
            accuracy: 1e-9
        )
    }

    func testVerticalLayoutSwapsTheConstraints() {
        let rect = PixelRect(x: 3, y: 4, width: 40, height: 200)
        let swapped = OverlayFontFitter.layoutRect(for: rect, vertical: true)
        XCTAssertEqual(swapped.width, 200, accuracy: 1e-9)
        XCTAssertEqual(swapped.height, 40, accuracy: 1e-9)
        XCTAssertEqual(OverlayFontFitter.layoutRect(for: rect, vertical: false), rect)
    }

    func testVerticalTextIsMeasuredAgainstTheRotatedAxes() {
        // 40 wide x 200 tall: as a vertical column the text has 200pt of "width".
        let rect = PixelRect(x: 0, y: 0, width: 40, height: 200)
        let text = String(repeating: "あ", count: 12)
        let size = OverlayFontFitter.fit(
            text: text,
            in: rect,
            vertical: true,
            measure: measurer(textLength: text.count, maxWidth: rect.height)
        )
        let layout = OverlayFontFitter.layoutRect(for: rect, vertical: true)
        XCTAssertFalse(OverlayFontFitter.overflows(measurer(textLength: text.count, maxWidth: 200)(size), in: layout))
        XCTAssertGreaterThan(size, OverlayFontFitter.minimumSize)
    }

    func testPlacementCarriesGeometryRotationAndFontSize() {
        let canvas = PixelRect(x: 0, y: 0, width: 400, height: 600)
        let box = NormalizedBox(x: 0.25, y: 0.1, w: 0.5, h: 0.1, angle: 0.2)
        let placement = OverlayLayout.placement(
            for: box,
            in: canvas,
            direction: .horizontal,
            text: "hello",
            measure: measurer(textLength: 5, maxWidth: 200)
        )
        XCTAssertEqual(placement.frame.x, 100, accuracy: 1e-9)
        XCTAssertEqual(placement.frame.y, 60, accuracy: 1e-9)
        XCTAssertEqual(placement.frame.width, 200, accuracy: 1e-9)
        XCTAssertEqual(placement.frame.height, 60, accuracy: 1e-9)
        // 0.2 degrees is below the renderer's threshold: no rotation.
        XCTAssertEqual(placement.rotationDegrees, 0, accuracy: 1e-9)
        XCTAssertFalse(placement.vertical)
        XCTAssertFalse(placement.layoutFrame.isEmpty)
    }

    func testPlacementKeepsRealRotationAndVerticalAxes() {
        let canvas = PixelRect(x: 0, y: 0, width: 400, height: 600)
        let box = NormalizedBox(x: 0.1, y: 0.1, w: 0.1, h: 0.5, angle: -8)
        let placement = OverlayLayout.placement(
            for: box,
            in: canvas,
            direction: .vertical,
            text: "こんにちは",
            measure: measurer(textLength: 5, maxWidth: 300)
        )
        XCTAssertEqual(placement.rotationDegrees, -8, accuracy: 1e-9)
        XCTAssertTrue(placement.vertical)
        XCTAssertEqual(placement.layoutFrame.width, placement.frame.height, accuracy: 1e-9)
        XCTAssertEqual(placement.layoutFrame.height, placement.frame.width, accuracy: 1e-9)
    }
}
