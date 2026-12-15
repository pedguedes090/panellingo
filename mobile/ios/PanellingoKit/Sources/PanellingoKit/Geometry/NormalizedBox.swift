import Foundation

/// A rectangle in image-relative coordinates: `0...1` on both axes, y growing
/// downwards, `angle` in clockwise degrees around the box centre.
///
/// This mirrors `Box` in `server/.../domain/entities.py` and the `box_json`
/// column, so a box that arrives from `/v1/translate` can be stored and sent
/// back without translation. Vision reports its boxes in the opposite Y
/// direction; use ``fromVision(x:y:w:h:angle:)`` for those.
public struct NormalizedBox: Hashable, Sendable, Codable {
    /// Rotations smaller than this are noise, not skew. Matches the overlay
    /// renderer in `extension/content/render.js`.
    public static let rotationThreshold: Double = 0.5
    /// The renderer never draws a degenerate edge: a zero-width bubble still
    /// gets a sliver so its text stays on screen.
    public static let minimumExtent: Double = 0.01

    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var angle: Double

    public static let zero = NormalizedBox(x: 0, y: 0, w: 0, h: 0)

    public init(x: Double, y: Double, w: Double, h: Double, angle: Double = 0) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.angle = angle
    }

    public init(fromCenterX centerX: Double, centerY: Double, w: Double, h: Double, angle: Double = 0) {
        self.init(x: centerX - w / 2, y: centerY - h / 2, w: w, h: h, angle: angle)
    }

    public var maxX: Double { x + w }
    public var maxY: Double { y + h }
    public var centerX: Double { x + w / 2 }
    public var centerY: Double { y + h / 2 }

    /// The stored angle only matters when it is a real skew.
    public var isRotated: Bool { abs(angle) >= Self.rotationThreshold }

    /// Pull the rectangle inside the unit square without resizing it.
    public func clamped() -> NormalizedBox {
        let clampedX = Self.clampUnit(x)
        let clampedY = Self.clampUnit(y)
        return NormalizedBox(
            x: clampedX,
            y: clampedY,
            w: min(Self.clampUnit(w), 1 - clampedX),
            h: min(Self.clampUnit(h), 1 - clampedY),
            angle: angle
        )
    }

    /// Grow around the centre by `factor`, keeping the result inside `limit`.
    /// Used to add breathing room around an OCR box before it is re-translated.
    public func padded(by factor: Double, limitX: Double = 1, limitY: Double = 1) -> NormalizedBox {
        let scaledW = w * factor
        let scaledH = h * factor
        let paddedX = min(max(centerX - scaledW / 2, 0), max(limitX - scaledW, 0))
        let paddedY = min(max(centerY - scaledH / 2, 0), max(limitY - scaledH, 0))
        return NormalizedBox(x: paddedX, y: paddedY, w: scaledW, h: scaledH, angle: angle)
    }

    /// Smallest rectangle covering both boxes. The angle is dropped: a union of
    /// two differently rotated boxes has no single rotation.
    public func union(_ other: NormalizedBox) -> NormalizedBox {
        let minX = min(x, other.x)
        let minY = min(y, other.y)
        let maxX = max(self.maxX, other.maxX)
        let maxY = max(self.maxY, other.maxY)
        return NormalizedBox(x: minX, y: minY, w: maxX - minX, h: maxY - minY)
    }

    public func intersects(_ other: NormalizedBox) -> Bool {
        x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
    }

    /// The box as a rectangle inside a canvas that represents the whole image.
    public func pixelRect(in canvas: PixelRect) -> PixelRect {
        let clamped = self.clamped()
        return PixelRect(
            x: canvas.x + clamped.x * canvas.width,
            y: canvas.y + clamped.y * canvas.height,
            width: max(clamped.w, Self.minimumExtent) * canvas.width,
            height: max(clamped.h, Self.minimumExtent) * canvas.height
        )
    }

    /// Convert a Vision observation box (origin bottom-left) into the server's
    /// convention (origin top-left).
    public static func fromVision(x: Double, y: Double, w: Double, h: Double, angle: Double = 0) -> NormalizedBox {
        NormalizedBox(
            x: clampUnit(x),
            y: clampUnit(1 - (y + h)),
            w: clampUnit(w),
            h: clampUnit(h),
            angle: angle
        )
    }

    private static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    // A payload without geometry keys is not an error: the server stores `{}` for
    // a malformed `box_json` and old rows can be missing `angle`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        x = try container.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try container.decodeIfPresent(Double.self, forKey: .y) ?? 0
        w = try container.decodeIfPresent(Double.self, forKey: .w) ?? 0
        h = try container.decodeIfPresent(Double.self, forKey: .h) ?? 0
        angle = try container.decodeIfPresent(Double.self, forKey: .angle) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
        try container.encode(w, forKey: .w)
        try container.encode(h, forKey: .h)
        try container.encode(angle, forKey: .angle)
    }

    private enum CodingKeys: String, CodingKey {
        case x, y, w, h, angle
    }
}

/// A rectangle in points or pixels. Deliberately not `CGRect`: the Kit is
/// compiled for macOS by `swift test` and for iOS by the app, and keeping the
/// geometry type in the package keeps the maths testable without a screen.
public struct PixelRect: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let zero = PixelRect(x: 0, y: 0, width: 0, height: 0)

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    /// Same origin, axes exchanged. Vertical text is laid out horizontally in a
    /// rotated coordinate system, so its constraints swap with it.
    public func withSwappedAxes() -> PixelRect {
        PixelRect(x: x, y: y, width: height, height: width)
    }

    /// Where an image of `width` x `height` lands inside `container` when it is
    /// scaled to fit and centred. Overlay boxes must use this rect, not the
    /// container, or they drift whenever the aspect ratios differ.
    public static func aspectFit(width: Double, height: Double, in container: PixelRect) -> PixelRect {
        guard width > 0, height > 0, !container.isEmpty else {
            return PixelRect(x: container.x, y: container.y, width: 0, height: 0)
        }
        let scale = min(container.width / width, container.height / height)
        let fittedWidth = width * scale
        let fittedHeight = height * scale
        return PixelRect(
            x: container.x + (container.width - fittedWidth) / 2,
            y: container.y + (container.height - fittedHeight) / 2,
            width: fittedWidth,
            height: fittedHeight
        )
    }
}
