import Foundation

/// One region as `/v1/translate` returns it: geometry, both texts, the style the
/// engine detected, and the optimistic-lock version.
public struct TranslatedRegion: Hashable, Sendable, Codable {
    public var id: Int?
    public var source: String
    public var translation: String
    public var box: NormalizedBox
    public var writingDirection: WritingDirection
    public var alignment: RegionAlignment
    public var textColor: String?
    public var backgroundColor: String?
    public var status: RegionStatus
    public var version: Int
    public var cached: Bool
    public var refined: Bool

    public init(
        id: Int? = nil,
        source: String = "",
        translation: String = "",
        box: NormalizedBox = .zero,
        writingDirection: WritingDirection = .horizontal,
        alignment: RegionAlignment = .left,
        textColor: String? = nil,
        backgroundColor: String? = nil,
        status: RegionStatus = .draft,
        version: Int = 1,
        cached: Bool = false,
        refined: Bool = false
    ) {
        self.id = id
        self.source = source
        self.translation = translation
        self.box = box
        self.writingDirection = writingDirection
        self.alignment = alignment
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.status = status
        self.version = version
        self.cached = cached
        self.refined = refined
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case source
        case translation
        case box
        case writingDirection = "writing_direction"
        case alignment
        case textColor = "text_color"
        case backgroundColor = "background_color"
        case status
        case version
        case cached
        case refined
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        translation = try container.decodeIfPresent(String.self, forKey: .translation) ?? ""
        box = try container.decodeIfPresent(NormalizedBox.self, forKey: .box) ?? .zero
        writingDirection = try container.decodeIfPresent(WritingDirection.self, forKey: .writingDirection) ?? .horizontal
        alignment = try container.decodeIfPresent(RegionAlignment.self, forKey: .alignment) ?? .left
        textColor = try container.decodeIfPresent(String.self, forKey: .textColor)
        backgroundColor = try container.decodeIfPresent(String.self, forKey: .backgroundColor)
        status = try container.decodeIfPresent(RegionStatus.self, forKey: .status) ?? .draft
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        cached = try container.decodeIfPresent(Bool.self, forKey: .cached) ?? false
        refined = try container.decodeIfPresent(Bool.self, forKey: .refined) ?? false
    }
}

/// A segment row: the shape of `/v1/segments`, of `/v1/segments/{id}` and of one
/// line of `/v1/export?format=jsonl`. The database column `source_raw` is exposed
/// as `source` here because that is what the browser extension calls it.
public struct StoredSegment: Hashable, Sendable, Codable {
    public var id: Int
    public var imageHash: String
    public var seriesID: String
    public var chapter: Int?
    public var page: Int?
    public var ord: Int
    public var box: NormalizedBox
    public var source: String
    public var translation: String
    public var engine: String
    public var writingDirection: WritingDirection
    public var alignment: RegionAlignment
    public var textColor: String?
    public var backgroundColor: String?
    public var status: RegionStatus
    public var version: Int
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: Int = 0,
        imageHash: String = "",
        seriesID: String = "default",
        chapter: Int? = nil,
        page: Int? = nil,
        ord: Int = 0,
        box: NormalizedBox = .zero,
        source: String = "",
        translation: String = "",
        engine: String = "",
        writingDirection: WritingDirection = .horizontal,
        alignment: RegionAlignment = .left,
        textColor: String? = nil,
        backgroundColor: String? = nil,
        status: RegionStatus = .draft,
        version: Int = 1,
        createdAt: String = "",
        updatedAt: String = ""
    ) {
        self.id = id
        self.imageHash = imageHash
        self.seriesID = seriesID
        self.chapter = chapter
        self.page = page
        self.ord = ord
        self.box = box
        self.source = source
        self.translation = translation
        self.engine = engine
        self.writingDirection = writingDirection
        self.alignment = alignment
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.status = status
        self.version = version
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case imageHash = "image_hash"
        case seriesID = "series_id"
        case chapter
        case page
        case ord
        case box
        case source = "source_raw"
        case translation
        case engine
        case writingDirection = "writing_direction"
        case alignment
        case textColor = "text_color"
        case backgroundColor = "background_color"
        case status
        case version
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        imageHash = try container.decodeIfPresent(String.self, forKey: .imageHash) ?? ""
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID) ?? "default"
        chapter = try container.decodeIfPresent(Int.self, forKey: .chapter)
        page = try container.decodeIfPresent(Int.self, forKey: .page)
        ord = try container.decodeIfPresent(Int.self, forKey: .ord) ?? 0
        box = try container.decodeIfPresent(NormalizedBox.self, forKey: .box) ?? .zero
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        translation = try container.decodeIfPresent(String.self, forKey: .translation) ?? ""
        engine = try container.decodeIfPresent(String.self, forKey: .engine) ?? ""
        writingDirection = try container.decodeIfPresent(WritingDirection.self, forKey: .writingDirection) ?? .horizontal
        alignment = try container.decodeIfPresent(RegionAlignment.self, forKey: .alignment) ?? .left
        textColor = try container.decodeIfPresent(String.self, forKey: .textColor)
        backgroundColor = try container.decodeIfPresent(String.self, forKey: .backgroundColor)
        status = try container.decodeIfPresent(RegionStatus.self, forKey: .status) ?? .draft
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }
}

/// One row of `segment_history`: the version a hand edit replaced.
public struct SegmentHistoryEntry: Hashable, Sendable, Codable {
    public var segmentID: Int
    public var version: Int
    public var translation: String
    public var status: RegionStatus
    public var editedBy: String
    public var createdAt: String

    public init(
        segmentID: Int = 0,
        version: Int = 1,
        translation: String = "",
        status: RegionStatus = .draft,
        editedBy: String = "",
        createdAt: String = ""
    ) {
        self.segmentID = segmentID
        self.version = version
        self.translation = translation
        self.status = status
        self.editedBy = editedBy
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case segmentID = "segment_id"
        case version
        case translation
        case status
        case editedBy = "edited_by"
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        segmentID = try container.decodeIfPresent(Int.self, forKey: .segmentID) ?? 0
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        translation = try container.decodeIfPresent(String.self, forKey: .translation) ?? ""
        status = try container.decodeIfPresent(RegionStatus.self, forKey: .status) ?? .draft
        editedBy = try container.decodeIfPresent(String.self, forKey: .editedBy) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
}

/// A glossary row plus its aliases, as `/v1/terms` returns it.
public struct TermRecord: Hashable, Sendable, Codable {
    public var id: Int?
    public var seriesID: String
    public var sourceTerm: String
    public var targetTerm: String
    public var pos: String
    public var notes: String
    public var aliases: [String]
    public var createdAt: String

    public init(
        id: Int? = nil,
        seriesID: String = "",
        sourceTerm: String = "",
        targetTerm: String = "",
        pos: String = "",
        notes: String = "",
        aliases: [String] = [],
        createdAt: String = ""
    ) {
        self.id = id
        self.seriesID = seriesID
        self.sourceTerm = sourceTerm
        self.targetTerm = targetTerm
        self.pos = pos
        self.notes = notes
        self.aliases = aliases
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case seriesID = "series_id"
        case sourceTerm = "source_term"
        case targetTerm = "target_term"
        case pos
        case notes
        case aliases
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id)
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID) ?? ""
        sourceTerm = try container.decodeIfPresent(String.self, forKey: .sourceTerm) ?? ""
        targetTerm = try container.decodeIfPresent(String.self, forKey: .targetTerm) ?? ""
        pos = try container.decodeIfPresent(String.self, forKey: .pos) ?? ""
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
}

/// A series row. `/v1/series` adds a `segments` count that `/v1/series` upserts
/// do not return, so the count is optional.
public struct SeriesRecord: Hashable, Sendable, Codable {
    public var id: String
    public var title: String
    public var site: String
    public var createdAt: String
    public var segmentCount: Int?

    public init(
        id: String = "",
        title: String = "",
        site: String = "",
        createdAt: String = "",
        segmentCount: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.site = site
        self.createdAt = createdAt
        self.segmentCount = segmentCount
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case site
        case createdAt = "created_at"
        case segmentCount = "segments"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        site = try container.decodeIfPresent(String.self, forKey: .site) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        segmentCount = try container.decodeIfPresent(Int.self, forKey: .segmentCount)
    }
}

/// An `images` row. `width`/`height` are what COCO export multiplies boxes by.
public struct ImageRecord: Hashable, Sendable, Codable {
    public var hash: String
    public var seriesID: String
    public var chapter: Int?
    public var page: Int?
    public var width: Int
    public var height: Int
    public var engine: String
    public var createdAt: String

    public init(
        hash: String = "",
        seriesID: String = "default",
        chapter: Int? = nil,
        page: Int? = nil,
        width: Int = 0,
        height: Int = 0,
        engine: String = "",
        createdAt: String = ""
    ) {
        self.hash = hash
        self.seriesID = seriesID
        self.chapter = chapter
        self.page = page
        self.width = width
        self.height = height
        self.engine = engine
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case hash
        case seriesID = "series_id"
        case chapter
        case page
        case width
        case height
        case engine
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hash = try container.decodeIfPresent(String.self, forKey: .hash) ?? ""
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID) ?? "default"
        chapter = try container.decodeIfPresent(Int.self, forKey: .chapter)
        page = try container.decodeIfPresent(Int.self, forKey: .page)
        width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
        engine = try container.decodeIfPresent(String.self, forKey: .engine) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
}
