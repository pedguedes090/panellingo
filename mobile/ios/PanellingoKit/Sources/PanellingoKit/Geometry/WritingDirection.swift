import Foundation

/// Glyph flow inside a region. The server stores `horizontal` or `vertical`;
/// anything else is treated as horizontal so an unknown value cannot rotate a
/// page by accident.
public enum WritingDirection: String, Hashable, Sendable, CaseIterable, Codable {
    case horizontal
    case vertical

    public init(serverValue: String) {
        self = WritingDirection(rawValue: serverValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .horizontal
    }

    public var isVertical: Bool { self == .vertical }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self.init(serverValue: raw)
    }
}

/// Where the translated line sits inside its box. Only `left`, `center` and
/// `right` are produced by the engines today; `justify` is accepted because the
/// column exists in the schema.
public enum RegionAlignment: String, Hashable, Sendable, CaseIterable, Codable {
    case left
    case center
    case right
    case justify

    public init(serverValue: String) {
        self = RegionAlignment(rawValue: serverValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .left
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self.init(serverValue: raw)
    }
}

/// Lifecycle of a translation: untouched engine output, LLM post-edited, or
/// corrected by a human. A `confirmed` line is never overwritten by a machine.
public enum RegionStatus: String, Hashable, Sendable, CaseIterable, Codable {
    case draft
    case refined
    case confirmed

    public init(serverValue: String) {
        self = RegionStatus(rawValue: serverValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .draft
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self.init(serverValue: raw)
    }
}

/// Vision reports geometry and text, not writing direction. Japanese and Chinese
/// pages set vertical text in tall, narrow columns; Korean and Latin pages are
/// horizontal even when the box is tall, so the script decides.
public enum WritingDirectionHeuristic {
    /// A column of vertical CJK is noticeably taller than it is wide.
    public static let verticalAspectThreshold: Double = 1.35

    public static func detect(text: String, box: NormalizedBox) -> WritingDirection {
        guard box.w > 0, box.h > 0 else { return .horizontal }
        guard box.h / box.w >= verticalAspectThreshold else { return .horizontal }
        guard text.unicodeScalars.contains(where: isVerticalScript) else { return .horizontal }
        // Vertical CJK does not separate words with spaces; horizontal CJK can.
        if text.contains(" ") { return .horizontal }
        return .vertical
    }

    private static func isVerticalScript(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x303F:  // CJK symbols and punctuation
            return true
        case 0x3040...0x309F:  // hiragana
            return true
        case 0x30A0...0x30FF:  // katakana
            return true
        case 0x3400...0x4DBF:  // CJK extension A
            return true
        case 0x4E00...0x9FFF:  // CJK unified ideographs
            return true
        case 0xF900...0xFAFF:  // CJK compatibility ideographs
            return true
        case 0xFF66...0xFF9D:  // halfwidth katakana
            return true
        default:
            // Hangul (U+AC00...U+D7AF) is intentionally excluded: Korean is set
            // horizontally even in tall speech bubbles.
            return false
        }
    }
}
