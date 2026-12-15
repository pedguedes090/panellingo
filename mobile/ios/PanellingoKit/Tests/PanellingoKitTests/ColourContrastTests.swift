import XCTest
@testable import PanellingoKit

final class ColourContrastTests: XCTestCase {
    func testHexParsingAcceptsSixDigitsWithOrWithoutHash() {
        XCTAssertEqual(ColourContrast.rgb(fromHex: "#ff8000"), RGB(red: 255, green: 128, blue: 0))
        XCTAssertEqual(ColourContrast.rgb(fromHex: "00ff00"), RGB(red: 0, green: 255, blue: 0))
        XCTAssertEqual(ColourContrast.rgb(fromHex: "  #000000  "), RGB(red: 0, green: 0, blue: 0))
    }

    func testHexParsingRejectsEverythingElse() {
        XCTAssertNil(ColourContrast.rgb(fromHex: nil))
        XCTAssertNil(ColourContrast.rgb(fromHex: ""))
        XCTAssertNil(ColourContrast.rgb(fromHex: "#fff"))
        XCTAssertNil(ColourContrast.rgb(fromHex: "#gggggg"))
        XCTAssertNil(ColourContrast.rgb(fromHex: "rgb(0,0,0)"))
        XCTAssertNil(ColourContrast.rgb(fromHex: "#0000000"))
    }

    func testLuminanceExtremes() {
        XCTAssertEqual(ColourContrast.relativeLuminance(.black), 0, accuracy: 1e-9)
        XCTAssertEqual(ColourContrast.relativeLuminance(.white), 1, accuracy: 1e-9)
    }

    func testBlackOnWhiteIsTheMaximumRatio() {
        XCTAssertEqual(ColourContrast.ratio(.black, .white), 21, accuracy: 1e-6)
        XCTAssertEqual(ColourContrast.ratio(.white, .black), 21, accuracy: 1e-6)
        XCTAssertEqual(ColourContrast.ratio(.white, .white), 1, accuracy: 1e-9)
    }

    func testLegibilityGateUsesTheDetectedStrings() {
        XCTAssertTrue(ColourContrast.isLegible(background: "#ffffff", text: "#000000"))
        XCTAssertFalse(ColourContrast.isLegible(background: "#808080", text: "#8f8f8f"))
        // A missing colour is not legible: the overlay keeps its own theme.
        XCTAssertFalse(ColourContrast.isLegible(background: nil, text: "#000000"))
        XCTAssertFalse(ColourContrast.isLegible(background: "#ffffff", text: nil))
        XCTAssertEqual(ColourContrast.ratio(background: "#ffffff", text: nil), 0, accuracy: 1e-9)
    }

    func testThresholdCanBeLoweredForLargeText() {
        let grey = RGB(red: 128, green: 128, blue: 128)
        XCTAssertFalse(ColourContrast.isLegible(background: .white, text: grey))
        XCTAssertTrue(ColourContrast.isLegible(background: .white, text: grey, minimum: 3))
    }

    func testHexRoundTripClampsChannels() {
        XCTAssertEqual(RGB(red: 300, green: -4, blue: 128).hex, "#ff0080")
        XCTAssertEqual(ColourContrast.rgb(fromHex: "#ff0080")?.hex, "#ff0080")
    }
}
