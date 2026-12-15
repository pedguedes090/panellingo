import Foundation

/// `POST /v1/translate`. The image travels as base64, with or without a data-URL
/// prefix; the server strips the prefix before decoding.
public struct TranslateRequest: Hashable, Sendable, Codable {
    public var image: String
    public var seriesID: String
    public var chapter: Int?
    public var page: Int?
    public var pad: Double?

    /// The server accepts 1.0...3.0 and rejects anything outside it.
    public static let padRange: ClosedRange<Double> = 1.0...3.0

    public init(
        imageBase64: String,
        seriesID: String = "default",
        chapter: Int? = nil,
        page: Int? = nil,
        pad: Double? = nil
    ) {
        self.image = imageBase64
        self.seriesID = seriesID
        self.chapter = chapter
        self.page = page
        self.pad = pad
    }

    public init(
        imageData: Data,
        seriesID: String = "default",
        chapter: Int? = nil,
        page: Int? = nil,
        pad: Double? = nil
    ) {
        self.init(
            imageBase64: imageData.base64EncodedString(),
            seriesID: seriesID,
            chapter: chapter,
            page: page,
            pad: pad
        )
    }

    /// Strip a `data:image/png;base64,` prefix and decode. Mirrors
    /// `decode_base64_image()` so a payload built here is accepted by the server.
    public static func imageBytes(from value: String) -> Data? {
        let raw: String
        if value.hasPrefix("data:"), let comma = value.firstIndex(of: ",") {
            raw = String(value[value.index(after: comma)...])
        } else {
            raw = value
        }
        return Data(base64Encoded: raw)
    }

    public var imageBytes: Data? { Self.imageBytes(from: image) }

    private enum CodingKeys: String, CodingKey {
        case image
        case seriesID = "series_id"
        case chapter
        case page
        case pad
    }
}

/// `POST /v1/translate` response.
public struct TranslateResponse: Hashable, Sendable, Codable {
    public var source: String
    public var translation: String
    public var engine: String
    public var cached: Bool
    public var imageWidth: Int
    public var imageHeight: Int
    public var detectedLanguage: String
    public var regions: [TranslatedRegion]
    public var timingsMs: [String: Double]

    public init(
        source: String = "",
        translation: String = "",
        engine: String = "",
        cached: Bool = false,
        imageWidth: Int = 0,
        imageHeight: Int = 0,
        detectedLanguage: String = "",
        regions: [TranslatedRegion] = [],
        timingsMs: [String: Double] = [:]
    ) {
        self.source = source
        self.translation = translation
        self.engine = engine
        self.cached = cached
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.detectedLanguage = detectedLanguage
        self.regions = regions
        self.timingsMs = timingsMs
    }

    private enum CodingKeys: String, CodingKey {
        case source
        case translation
        case engine
        case cached
        case imageWidth = "image_width"
        case imageHeight = "image_height"
        case detectedLanguage = "detected_language"
        case regions
        case timingsMs = "timings_ms"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        translation = try container.decodeIfPresent(String.self, forKey: .translation) ?? ""
        engine = try container.decodeIfPresent(String.self, forKey: .engine) ?? ""
        cached = try container.decodeIfPresent(Bool.self, forKey: .cached) ?? false
        imageWidth = try container.decodeIfPresent(Int.self, forKey: .imageWidth) ?? 0
        imageHeight = try container.decodeIfPresent(Int.self, forKey: .imageHeight) ?? 0
        detectedLanguage = try container.decodeIfPresent(String.self, forKey: .detectedLanguage) ?? ""
        regions = try container.decodeIfPresent([TranslatedRegion].self, forKey: .regions) ?? []
        timingsMs = try container.decodeIfPresent([String: Double].self, forKey: .timingsMs) ?? [:]
    }
}

/// `PATCH /v1/segments/{id}`. `version` is the optimistic lock: a stale value is
/// answered with 409 and the edit is kept locally.
public struct SegmentUpdateRequest: Hashable, Sendable, Codable {
    public var translation: String
    public var version: Int
    public var editedBy: String

    public init(translation: String, version: Int, editedBy: String = "") {
        self.translation = translation
        self.version = version
        self.editedBy = editedBy
    }

    private enum CodingKeys: String, CodingKey {
        case translation
        case version
        case editedBy = "edited_by"
    }
}

/// `POST /v1/terms`.
public struct TermRequest: Hashable, Sendable, Codable {
    public var sourceTerm: String
    public var targetTerm: String
    public var seriesID: String
    public var pos: String
    public var notes: String
    public var aliases: [String]

    public init(
        sourceTerm: String,
        targetTerm: String,
        seriesID: String = "",
        pos: String = "",
        notes: String = "",
        aliases: [String] = []
    ) {
        self.sourceTerm = sourceTerm
        self.targetTerm = targetTerm
        self.seriesID = seriesID
        self.pos = pos
        self.notes = notes
        self.aliases = aliases
    }

    private enum CodingKeys: String, CodingKey {
        case sourceTerm = "source_term"
        case targetTerm = "target_term"
        case seriesID = "series_id"
        case pos
        case notes
        case aliases
    }
}

/// `POST /v1/series`.
public struct SeriesRequest: Hashable, Sendable, Codable {
    public var id: String
    public var title: String
    public var site: String

    public init(id: String, title: String = "", site: String = "") {
        self.id = id
        self.title = title
        self.site = site
    }
}

/// `POST /v1/settings`. `series_id` scopes the values to one series; an empty
/// string is the global scope.
public struct SettingsRequest: Hashable, Sendable, Codable {
    public var values: [String: String]
    public var userID: String
    public var seriesID: String

    public init(values: [String: String], userID: String = "", seriesID: String = "") {
        self.values = values
        self.userID = userID
        self.seriesID = seriesID
    }

    private enum CodingKeys: String, CodingKey {
        case values
        case userID = "user_id"
        case seriesID = "series_id"
    }
}

/// `POST /v1/refine`.
public struct RefineRequest: Hashable, Sendable, Codable {
    public var seriesID: String
    public var chapter: Int?
    public var force: Bool

    public init(seriesID: String, chapter: Int? = nil, force: Bool = false) {
        self.seriesID = seriesID
        self.chapter = chapter
        self.force = force
    }

    private enum CodingKeys: String, CodingKey {
        case seriesID = "series_id"
        case chapter
        case force
    }
}

/// `POST /v1/refine` response: how many drafts the post-edit rewrote.
public struct RefineOutcome: Hashable, Sendable, Codable {
    public var updated: Int
    public var candidates: Int

    public init(updated: Int = 0, candidates: Int = 0) {
        self.updated = updated
        self.candidates = candidates
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        updated = try container.decodeIfPresent(Int.self, forKey: .updated) ?? 0
        candidates = try container.decodeIfPresent(Int.self, forKey: .candidates) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case updated
        case candidates
    }
}

/// `AckResponse`: `{"ok": true, "detail": {...}}`.
public struct AckResponse: Hashable, Sendable, Codable {
    public var ok: Bool
    public var detail: JSONValue?

    public init(ok: Bool = true, detail: JSONValue? = nil) {
        self.ok = ok
        self.detail = detail
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        detail = try container.decodeIfPresent(JSONValue.self, forKey: .detail)
    }

    private enum CodingKeys: String, CodingKey {
        case ok
        case detail
    }
}

/// `POST /v1/terms` answers `{"ok": true, "id": 7}`.
public struct TermCreatedResponse: Hashable, Sendable, Codable {
    public var ok: Bool
    public var id: Int

    public init(ok: Bool = true, id: Int = 0) {
        self.ok = ok
        self.id = id
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case ok
        case id
    }
}

/// `GET /v1/ping`.
public struct PingResponse: Hashable, Sendable, Codable {
    public var ok: Bool
    public var version: String
    public var engine: String
    public var postEdit: Bool
    public var subscribers: Int

    public init(ok: Bool = false, version: String = "", engine: String = "", postEdit: Bool = false, subscribers: Int = 0) {
        self.ok = ok
        self.version = version
        self.engine = engine
        self.postEdit = postEdit
        self.subscribers = subscribers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        version = try container.decodeIfPresent(String.self, forKey: .version) ?? ""
        engine = try container.decodeIfPresent(String.self, forKey: .engine) ?? ""
        postEdit = try container.decodeIfPresent(Bool.self, forKey: .postEdit) ?? false
        subscribers = try container.decodeIfPresent(Int.self, forKey: .subscribers) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case ok
        case version
        case engine
        case postEdit = "post_edit"
        case subscribers
    }
}

/// One `settings` row.
public struct SettingEntry: Hashable, Sendable, Codable {
    public var userID: String
    public var seriesID: String
    public var key: String
    public var value: String

    public init(userID: String = "", seriesID: String = "", key: String = "", value: String = "") {
        self.userID = userID
        self.seriesID = seriesID
        self.key = key
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case seriesID = "series_id"
        case key
        case value
    }
}

/// `GET /v1/settings`: the rows at this scope plus the merged view.
public struct SettingsEnvelope: Hashable, Sendable, Codable {
    public var settings: [SettingEntry]
    public var effective: [String: String]

    public init(settings: [SettingEntry] = [], effective: [String: String] = [:]) {
        self.settings = settings
        self.effective = effective
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        settings = try container.decodeIfPresent([SettingEntry].self, forKey: .settings) ?? []
        effective = try container.decodeIfPresent([String: String].self, forKey: .effective) ?? [:]
    }

    private enum CodingKeys: String, CodingKey {
        case settings
        case effective
    }
}

/// `{"segments": [...]}`.
public struct SegmentsEnvelope: Hashable, Sendable, Codable {
    public var segments: [StoredSegment]

    public init(segments: [StoredSegment] = []) {
        self.segments = segments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        segments = try container.decodeIfPresent([StoredSegment].self, forKey: .segments) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case segments
    }
}

/// `{"segment": {...}}`.
public struct SegmentEnvelope: Hashable, Sendable, Codable {
    public var segment: StoredSegment

    public init(segment: StoredSegment = StoredSegment()) {
        self.segment = segment
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        segment = try container.decodeIfPresent(StoredSegment.self, forKey: .segment) ?? StoredSegment()
    }

    private enum CodingKeys: String, CodingKey {
        case segment
    }
}

/// `{"history": [...]}`.
public struct HistoryEnvelope: Hashable, Sendable, Codable {
    public var history: [SegmentHistoryEntry]

    public init(history: [SegmentHistoryEntry] = []) {
        self.history = history
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        history = try container.decodeIfPresent([SegmentHistoryEntry].self, forKey: .history) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case history
    }
}

/// `{"terms": [...]}`.
public struct TermsEnvelope: Hashable, Sendable, Codable {
    public var terms: [TermRecord]

    public init(terms: [TermRecord] = []) {
        self.terms = terms
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        terms = try container.decodeIfPresent([TermRecord].self, forKey: .terms) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case terms
    }
}

/// `{"series": [...]}`.
public struct SeriesEnvelope: Hashable, Sendable, Codable {
    public var series: [SeriesRecord]

    public init(series: [SeriesRecord] = []) {
        self.series = series
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        series = try container.decodeIfPresent([SeriesRecord].self, forKey: .series) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case series
    }
}

/// Dataset export formats accepted by `/v1/export`.
public enum ExportFormat: String, Hashable, Sendable, CaseIterable, Codable {
    case jsonl
    case coco

    public var mediaType: String {
        switch self {
        case .jsonl: return "application/x-ndjson"
        case .coco: return "application/json"
        }
    }

    public var fileExtension: String {
        switch self {
        case .jsonl: return "jsonl"
        case .coco: return "json"
        }
    }
}
