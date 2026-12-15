import Foundation

/// Size of a laid-out text block at one font size, measured with the same font
/// the overlay will draw with. The fitter never touches UIKit: the caller
/// supplies a measuring closure, so the maths is testable with synthetic metrics.
public struct TextMetrics: Hashable, Sendable {
    public var width: Double
    public var height: Double

    public static let zero = TextMetrics(width: 0, height: 0)

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// Picks the largest font size whose wrapped text still fits the box, mirroring
/// `fitText()` in `extension/content/render.js`: start from the tighter of the
/// two axis constraints, shrink while the text overflows, then grow while it
/// does not.
public enum OverlayFontFitter {
    public static let minimumSize: Double = 9
    public static let maximumSize: Double = 32
    public static let startingCap: Double = 20
    /// Characters x size squared over box area, i.e. glyph coverage. Above this
    /// the box is too dense for the starting size and one step down is taken.
    public static let densityLimit: Double = 12
    /// A point of slack: layout engines round text bounds.
    public static let overflowSlack: Double = 1
    public static let shrinkBudget = 30
    public static let growBudget = 20

    /// Constraint rectangle for the text. Vertical text is measured as if it
    /// were horizontal and then rotated, so the axes swap.
    public static func layoutRect(for rect: PixelRect, vertical: Bool) -> PixelRect {
        vertical ? rect.withSwappedAxes() : rect
    }

    public static func startingSize(in rect: PixelRect) -> Double {
        let heightBite = rect.height * 0.42
        let widthBite = rect.width * 0.18
        return min(startingCap, max(minimumSize, min(heightBite, widthBite).rounded()))
    }

    public static func overflows(_ metrics: TextMetrics, in rect: PixelRect) -> Bool {
        metrics.height > rect.height + overflowSlack || metrics.width > rect.width + overflowSlack
    }

    public static func fit(
        text: String,
        in rect: PixelRect,
        vertical: Bool = false,
        measure: (Double) -> TextMetrics
    ) -> Double {
        guard !rect.isEmpty, rect.width >= 2, rect.height >= 2 else { return minimumSize }
        let layout = layoutRect(for: rect, vertical: vertical)
        var size = startingSize(in: layout)

        let characters = Double(text.count)
        let density = (characters * size * size) / max(1, layout.width * layout.height)
        if density > densityLimit {
            size = max(minimumSize, (size * 0.8).rounded())
        }

        var shrinkSteps = 0
        while size > minimumSize, shrinkSteps < shrinkBudget, overflows(measure(size), in: layout) {
            size -= 1
            shrinkSteps += 1
        }

        var growSteps = 0
        while size < maximumSize, growSteps < growBudget {
            let candidate = size + 1
            if overflows(measure(candidate), in: layout) { break }
            size = candidate
            growSteps += 1
        }

        return size
    }
}

/// Everything one overlay box needs, resolved once per layout pass.
public struct OverlayPlacement: Hashable, Sendable {
    /// The bubble in canvas coordinates, before rotation.
    public let frame: PixelRect
    /// The same frame with axes swapped for vertical text.
    public let layoutFrame: PixelRect
    public let rotationDegrees: Double
    public let vertical: Bool
    public let fontSize: Double

    public init(frame: PixelRect, layoutFrame: PixelRect, rotationDegrees: Double, vertical: Bool, fontSize: Double) {
        self.frame = frame
        self.layoutFrame = layoutFrame
        self.rotationDegrees = rotationDegrees
        self.vertical = vertical
        self.fontSize = fontSize
    }
}

public enum OverlayLayout {
    /// Resolve a normalised box against the displayed image rect.
    public static func placement(
        for box: NormalizedBox,
        in canvas: PixelRect,
        direction: WritingDirection,
        text: String,
        measure: (Double) -> TextMetrics
    ) -> OverlayPlacement {
        let frame = box.pixelRect(in: canvas)
        let vertical = direction.isVertical
        let fontSize = OverlayFontFitter.fit(text: text, in: frame, vertical: vertical, measure: measure)
        return OverlayPlacement(
            frame: frame,
            layoutFrame: OverlayFontFitter.layoutRect(for: frame, vertical: vertical),
            rotationDegrees: box.isRotated ? box.angle : 0,
            vertical: vertical,
            fontSize: fontSize
        )
    }
}
