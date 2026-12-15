import Foundation

/// A colour as eight-bit channels, parsed from the `#rrggbb` strings the engines
/// attach to a region.
public struct RGB: Hashable, Sendable {
    public var red: Int
    public var green: Int
    public var blue: Int

    public init(red: Int, green: Int, blue: Int) {
        self.red = min(max(red, 0), 255)
        self.green = min(max(green, 0), 255)
        self.blue = min(max(blue, 0), 255)
    }

    public static let black = RGB(red: 0, green: 0, blue: 0)
    public static let white = RGB(red: 255, green: 255, blue: 255)

    public var hex: String {
        String(format: "#%02x%02x%02x", red, green, blue)
    }
}

/// WCAG relative luminance and contrast, i.e. the check the overlay uses before
/// trusting colours it detected on the page. A palette that fails it is ignored
/// and the default high-contrast theme is kept.
public enum ColourContrast {
    /// WCAG AA for normal-size text.
    public static let legibilityThreshold: Double = 4.5

    /// `#rrggbb`, with or without the leading hash. Three-digit shorthand and
    /// named colours are rejected, exactly like the browser overlay's parser.
    public static func rgb(fromHex value: String?) -> RGB? {
        guard let value else { return nil }
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 else { return nil }
        var channels: [Int] = []
        channels.reserveCapacity(3)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let channel = Int(text[index..<next], radix: 16) else { return nil }
            channels.append(channel)
            index = next
        }
        guard channels.count == 3 else { return nil }
        return RGB(red: channels[0], green: channels[1], blue: channels[2])
    }

    public static func relativeLuminance(_ colour: RGB) -> Double {
        func linear(_ channel: Int) -> Double {
            let value = Double(channel) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(colour.red) + 0.7152 * linear(colour.green) + 0.0722 * linear(colour.blue)
    }

    public static func ratio(_ first: RGB, _ second: RGB) -> Double {
        let a = relativeLuminance(first)
        let b = relativeLuminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public static func ratio(background: String?, text: String?) -> Double {
        guard let backgroundColour = rgb(fromHex: background), let textColour = rgb(fromHex: text) else {
            return 0
        }
        return ratio(backgroundColour, textColour)
    }

    public static func isLegible(background: String?, text: String?, minimum: Double = legibilityThreshold) -> Bool {
        ratio(background: background, text: text) >= minimum
    }

    public static func isLegible(background: RGB, text: RGB, minimum: Double = legibilityThreshold) -> Bool {
        ratio(background, text) >= minimum
    }
}
