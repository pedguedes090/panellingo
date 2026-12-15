import Foundation

/// The translation-memory key for a source line.
///
/// The server writes `normalize_source()` into `segments.source_norm` — NFKC,
/// trimmed, lowercased — and looks up bubbles by that key before calling the
/// OCR engine. Reproducing it exactly is what makes a hit on the phone reusable
/// on the server and vice versa.
public enum SourceNormalizer {
    public static func normalize(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}

/// A non-empty, normalised source line, safe to use as a dictionary key or a
/// SwiftData predicate value.
public struct TranslationMemoryKey: Hashable, Sendable, Codable, CustomStringConvertible {
    public let value: String

    /// Fails on text that normalises to nothing: whitespace is not a bubble.
    public init?(text: String) {
        let normalized = SourceNormalizer.normalize(text)
        guard !normalized.isEmpty else { return nil }
        value = normalized
    }

    public init?(rawValue: String) {
        self.init(text: rawValue)
    }

    public var description: String { value }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let normalized = SourceNormalizer.normalize(try container.decode(String.self))
        guard !normalized.isEmpty else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "translation memory key must not be empty"
            )
        }
        value = normalized
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// What the local translation memory already knows about a source line.
public struct MemoryHit: Hashable, Sendable {
    public var translation: String
    public var status: RegionStatus
    public var version: Int

    public init(translation: String, status: RegionStatus = .draft, version: Int = 1) {
        self.translation = translation
        self.status = status
        self.version = version
    }
}
