import XCTest
@testable import PanellingoKit

final class NormalizedBoxTests: XCTestCase {
    func testClampedPullsBoxesInsideTheUnitSquare() {
        let box = NormalizedBox(x: 0.9, y: -0.2, w: 0.5, h: 0.4)
        let clamped = box.clamped()
        XCTAssertEqual(clamped.x, 0.9, accuracy: 1e-9)
        XCTAssertEqual(clamped.y, 0, accuracy: 1e-9)
        XCTAssertEqual(clamped.w, 0.1, accuracy: 1e-9)
        XCTAssertEqual(clamped.h, 0.4, accuracy: 1e-9)
    }

    func testClampedHandlesNonFiniteInput() {
        let clamped = NormalizedBox(x: .nan, y: .infinity, w: 0.2, h: 0.2).clamped()
        XCTAssertEqual(clamped.x, 0, accuracy: 1e-9)
        XCTAssertEqual(clamped.y, 0, accuracy: 1e-9)
        XCTAssertEqual(clamped.w, 0.2, accuracy: 1e-9)
    }

    func testPaddedGrowsAroundTheCentreAndStaysInsideTheLimit() {
        let box = NormalizedBox(x: 0.4, y: 0.4, w: 0.2, h: 0.2)
        let padded = box.padded(by: 2)
        XCTAssertEqual(padded.centerX, box.centerX, accuracy: 1e-9)
        XCTAssertEqual(padded.centerY, box.centerY, accuracy: 1e-9)
        XCTAssertEqual(padded.w, 0.4, accuracy: 1e-9)

        let edge = NormalizedBox(x: 0.0, y: 0.0, w: 0.2, h: 0.2).padded(by: 2)
        XCTAssertEqual(edge.x, 0, accuracy: 1e-9)
        XCTAssertEqual(edge.w, 0.4, accuracy: 1e-9)
    }

    func testUnionCoversBothBoxesAndDropsTheAngle() {
        let first = NormalizedBox(x: 0.1, y: 0.1, w: 0.2, h: 0.1, angle: 5)
        let second = NormalizedBox(x: 0.2, y: 0.15, w: 0.3, h: 0.2)
        let union = first.union(second)
        XCTAssertEqual(union.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(union.y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(union.w, 0.4, accuracy: 1e-9)
        XCTAssertEqual(union.h, 0.25, accuracy: 1e-9)
        XCTAssertEqual(union.angle, 0, accuracy: 1e-9)
    }

    func testUnionOfStackedLinesMatchesLineBlock() {
        let line1 = NormalizedBox(x: 0.2, y: 0.2, w: 0.3, h: 0.05)
        let line2 = NormalizedBox(x: 0.22, y: 0.26, w: 0.28, h: 0.05)
        let block = line1.union(line2)
        XCTAssertEqual(block.y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(block.maxY, 0.31, accuracy: 1e-9)
    }

    func testIntersects() {
        let a = NormalizedBox(x: 0, y: 0, w: 0.5, h: 0.5)
        let b = NormalizedBox(x: 0.4, y: 0.4, w: 0.2, h: 0.2)
        let c = NormalizedBox(x: 0.6, y: 0.6, w: 0.2, h: 0.2)
        XCTAssertTrue(a.intersects(b))
        XCTAssertFalse(a.intersects(c))
    }

    func testFromCentreRoundTripsTheCentre() {
        let box = NormalizedBox(fromCenterX: 0.55, centerY: 0.45, w: 0.1, h: 0.2)
        XCTAssertEqual(box.centerX, 0.55, accuracy: 1e-9)
        XCTAssertEqual(box.centerY, 0.45, accuracy: 1e-9)
        XCTAssertEqual(box.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(box.y, 0.35, accuracy: 1e-9)
    }

    func testRotationOnlyCountsAboveTheRendererThreshold() {
        XCTAssertFalse(NormalizedBox(x: 0, y: 0, w: 0.1, h: 0.1, angle: 0.4).isRotated)
        // The contract is the extension renderer's: abs(angle) >= 0.5 rotates,
        // so the boundary itself counts as rotated - 0.49 does not.
        XCTAssertFalse(NormalizedBox(x: 0, y: 0, w: 0.1, h: 0.1, angle: -0.49).isRotated)
        XCTAssertTrue(NormalizedBox(x: 0, y: 0, w: 0.1, h: 0.1, angle: 0.51).isRotated)
        XCTAssertTrue(NormalizedBox(x: 0, y: 0, w: 0.1, h: 0.1, angle: -12).isRotated)
    }

    func testPixelRectUsesTheCanvasOriginAndASliverForDegenerateEdges() {
        let canvas = PixelRect(x: 10, y: 20, width: 200, height: 100)
        let rect = NormalizedBox(x: 0.5, y: 0.25, w: 0.1, h: 0.5).pixelRect(in: canvas)
        XCTAssertEqual(rect.x, 110, accuracy: 1e-9)
        XCTAssertEqual(rect.y, 45, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 20, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 50, accuracy: 1e-9)

        let flat = NormalizedBox(x: 0.1, y: 0.1, w: 0, h: 0.1).pixelRect(in: canvas)
        XCTAssertEqual(flat.width, NormalizedBox.minimumExtent * 200, accuracy: 1e-9)
        XCTAssertGreaterThan(flat.width, 0)
    }

    func testVisionBoxIsFlippedVertically() {
        // Vision: y is the distance from the bottom edge.
        let box = NormalizedBox.fromVision(x: 0.1, y: 0.7, w: 0.2, h: 0.1)
        XCTAssertEqual(box.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(box.y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.w, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.h, 0.1, accuracy: 1e-9)

        // A box at the very top of the page has y = 0 after the flip.
        XCTAssertEqual(NormalizedBox.fromVision(x: 0, y: 0.9, w: 1, h: 0.1).y, 0, accuracy: 1e-9)
        // A box at the very bottom keeps y + h = 1.
        let bottom = NormalizedBox.fromVision(x: 0, y: 0, w: 1, h: 0.1)
        XCTAssertEqual(bottom.y, 0.9, accuracy: 1e-9)
    }

    func testVisionFlipClampsOutOfRangeGeometry() {
        let box = NormalizedBox.fromVision(x: -0.5, y: 1.2, w: 2, h: 0.5)
        XCTAssertEqual(box.x, 0, accuracy: 1e-9)
        XCTAssertEqual(box.y, 0, accuracy: 1e-9)
        XCTAssertEqual(box.w, 1, accuracy: 1e-9)
        XCTAssertEqual(box.h, 0.5, accuracy: 1e-9)
    }

    func testDecodingToleratesMissingGeometryAndAngle() throws {
        let json = Data(#"{"x":0.2,"y":0.3,"w":0.4,"h":0.1}"#.utf8)
        let box = try JSONDecoder().decode(NormalizedBox.self, from: json)
        XCTAssertEqual(box.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.angle, 0, accuracy: 1e-9)

        let empty = try JSONDecoder().decode(NormalizedBox.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, .zero)
    }

    func testEncodingKeepsTheServerKeys() throws {
        let data = try JSONEncoder().encode(NormalizedBox(x: 0.1, y: 0.2, w: 0.3, h: 0.4, angle: 7))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Double])
        XCTAssertEqual(object["x"], 0.1)
        XCTAssertEqual(object["y"], 0.2)
        XCTAssertEqual(object["w"], 0.3)
        XCTAssertEqual(object["h"], 0.4)
        XCTAssertEqual(object["angle"], 7)
        XCTAssertEqual(object.count, 5)
    }

    func testAspectFitCentresAPortraitPageInALandscapeContainer() {
        let container = PixelRect(x: 0, y: 0, width: 400, height: 200)
        let fitted = PixelRect.aspectFit(width: 1000, height: 1000, in: container)
        XCTAssertEqual(fitted.width, 200, accuracy: 1e-9)
        XCTAssertEqual(fitted.height, 200, accuracy: 1e-9)
        XCTAssertEqual(fitted.x, 100, accuracy: 1e-9)
        XCTAssertEqual(fitted.y, 0, accuracy: 1e-9)
    }

    func testAspectFitOfATallerPageLeavesSideBars() {
        let container = PixelRect(x: 0, y: 0, width: 400, height: 800)
        let fitted = PixelRect.aspectFit(width: 1000, height: 2000, in: container)
        XCTAssertEqual(fitted.width, 400, accuracy: 1e-9)
        XCTAssertEqual(fitted.height, 800, accuracy: 1e-9)
    }

    func testAspectFitRejectsDegenerateInput() {
        let fitted = PixelRect.aspectFit(width: 0, height: 10, in: PixelRect(x: 5, y: 5, width: 100, height: 100))
        XCTAssertTrue(fitted.isEmpty)
        XCTAssertEqual(fitted.x, 5, accuracy: 1e-9)
    }
}
