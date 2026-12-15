import Foundation

/// One training pair: `pairs.jsonl` of the dataset package.
public struct TranslationPair: Hashable, Sendable, Codable {
    public var source: String
    public var translation: String
    public var seriesID: String
    public var chapter: Int?
    public var status: RegionStatus

    public init(
        source: String,
        translation: String,
        seriesID: String,
        chapter: Int? = nil,
        status: RegionStatus = .draft
    ) {
        self.source = source
        self.translation = translation
        self.seriesID = seriesID
        self.chapter = chapter
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case source
        case translation
        case seriesID = "series_id"
        case chapter
        case status
    }
}

/// JSONL serialisers.
///
/// Two shapes exist on the server and both are reproduced here:
/// * ``segments(_:)`` mirrors `GET /v1/export?format=jsonl` — one full row per
///   segment, newline-terminated.
/// * ``pairs(_:)`` mirrors `pairs.jsonl` from `panellingo dataset` — deduplicated
///   by normalised source, a confirmed line beating a machine draft.
public enum JSONLExport {
    /// One compact JSON object per line, with the trailing newline the export
    /// route appends (and nothing at all when there are no rows).
    public static func segments(_ segments: [StoredSegment]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var lines: [String] = []
        lines.reserveCapacity(segments.count)
        for segment in segments {
            let data = try encoder.encode(segment)
            lines.append(String(decoding: data, as: UTF8.self))
        }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func terms(_ terms: [TermRecord]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var lines: [String] = []
        lines.reserveCapacity(terms.count)
        for term in terms {
            let data = try encoder.encode(term)
            lines.append(String(decoding: data, as: UTF8.self))
        }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Deduplicate and order the pairs exactly like `_pairs()` in
    /// `modules/translation/dataset.py`.
    public static func pairRows(from segments: [StoredSegment]) -> [TranslationPair] {
        var best: [String: TranslationPair] = [:]
        for segment in segments {
            let key = SourceNormalizer.normalize(segment.source)
            guard !key.isEmpty else { continue }
            guard !segment.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            // A hand-confirmed line wins over a machine draft of the same source.
            if best[key]?.status == .confirmed { continue }
            best[key] = TranslationPair(
                source: segment.source,
                translation: segment.translation,
                seriesID: segment.seriesID,
                chapter: segment.chapter,
                status: segment.status
            )
        }
        return best.values.sorted { first, second in
            if first.seriesID != second.seriesID { return first.seriesID < second.seriesID }
            return first.source < second.source
        }
    }

    public static func pairs(_ segments: [StoredSegment]) throws -> String {
        let rows = pairRows(from: segments)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var lines: [String] = []
        lines.reserveCapacity(rows.count)
        for row in rows {
            let data = try encoder.encode(row)
            lines.append(String(decoding: data, as: UTF8.self))
        }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }
}
