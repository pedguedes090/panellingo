import Foundation
import SwiftData
import PanellingoKit

@Model
final class SeriesEntity {
    @Attribute(.unique) var identifier: String
    var title: String
    var site: String
    var createdAt: Date

    @Relationship(deleteRule: .cascade, inverse: \ComicImageEntity.series)
    var images: [ComicImageEntity] = []

    @Relationship(deleteRule: .cascade, inverse: \TermEntity.series)
    var terms: [TermEntity] = []

    init(identifier: String, title: String = "", site: String = "", createdAt: Date = Date()) {
        self.identifier = identifier
        self.title = title
        self.site = site
        self.createdAt = createdAt
    }

    var displayTitle: String {
        title.isEmpty ? identifier : title
    }

    var sortedImages: [ComicImageEntity] {
        images.sorted { first, second in
            if (first.chapter ?? 0) != (second.chapter ?? 0) {
                return (first.chapter ?? 0) < (second.chapter ?? 0)
            }
            return (first.page ?? 0) < (second.page ?? 0)
        }
    }
}

@Model
final class ComicImageEntity {
    @Attribute(.unique) var hash: String
    var seriesID: String
    var chapter: Int?
    var page: Int?
    var width: Int
    var height: Int
    var engine: String
    /// File name under `ImageStore.directory()`; the bytes never live in the DB.
    var fileName: String
    var createdAt: Date

    var series: SeriesEntity?

    @Relationship(deleteRule: .cascade, inverse: \SegmentEntity.image)
    var segments: [SegmentEntity] = []

    init(
        hash: String,
        seriesID: String,
        chapter: Int? = nil,
        page: Int? = nil,
        width: Int,
        height: Int,
        engine: String,
        fileName: String,
        createdAt: Date = Date()
    ) {
        self.hash = hash
        self.seriesID = seriesID
        self.chapter = chapter
        self.page = page
        self.width = width
        self.height = height
        self.engine = engine
        self.fileName = fileName
        self.createdAt = createdAt
    }

    var orderedSegments: [SegmentEntity] {
        segments.sorted { $0.ord < $1.ord }
    }

    var imageSize: COCOImageSize {
        COCOImageSize(width: width, height: height)
    }

    var caption: String {
        var parts: [String] = []
        if let chapter { parts.append("ch. \(chapter)") }
        if let page { parts.append("p. \(page)") }
        if parts.isEmpty { parts.append("unfiled") }
        return parts.joined(separator: " · ")
    }
}

@Model
final class SegmentEntity {
    @Attribute(.unique) var key: String
    var imageHash: String
    var seriesID: String
    var chapter: Int?
    var page: Int?
    var ord: Int

    var boxX: Double
    var boxY: Double
    var boxWidth: Double
    var boxHeight: Double
    var boxAngle: Double

    var sourceRaw: String
    var sourceNorm: String
    var translation: String
    var engine: String
    var writingDirectionRaw: String
    var alignmentRaw: String
    var textColor: String?
    var backgroundColor: String?
    var statusRaw: String
    var version: Int
    /// `segments.id` on the server once this row has been synced.
    var remoteID: Int?
    /// The server's `version`, kept apart from the local one so a push can send
    /// the version the server knows.
    var remoteVersion: Int?
    /// A push was rejected with 409: the local edit is kept and flagged.
    var needsReview: Bool
    var createdAt: Date
    var updatedAt: Date

    var image: ComicImageEntity?

    init(
        key: String,
        imageHash: String,
        seriesID: String,
        chapter: Int? = nil,
        page: Int? = nil,
        ord: Int = 0,
        box: NormalizedBox = .zero,
        source: String,
        translation: String,
        engine: String,
        writingDirection: WritingDirection = .horizontal,
        alignment: RegionAlignment = .left,
        textColor: String? = nil,
        backgroundColor: String? = nil,
        status: RegionStatus = .draft,
        version: Int = 1,
        remoteID: Int? = nil,
        remoteVersion: Int? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.key = key
        self.imageHash = imageHash
        self.seriesID = seriesID
        self.chapter = chapter
        self.page = page
        self.ord = ord
        self.boxX = box.x
        self.boxY = box.y
        self.boxWidth = box.w
        self.boxHeight = box.h
        self.boxAngle = box.angle
        self.sourceRaw = source
        self.sourceNorm = SourceNormalizer.normalize(source)
        self.translation = translation
        self.engine = engine
        self.writingDirectionRaw = writingDirection.rawValue
        self.alignmentRaw = alignment.rawValue
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.statusRaw = status.rawValue
        self.version = version
        self.remoteID = remoteID
        self.remoteVersion = remoteVersion
        self.needsReview = false
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var box: NormalizedBox {
        get {
            NormalizedBox(x: boxX, y: boxY, w: boxWidth, h: boxHeight, angle: boxAngle)
        }
        set {
            boxX = newValue.x
            boxY = newValue.y
            boxWidth = newValue.w
            boxHeight = newValue.h
            boxAngle = newValue.angle
        }
    }

    var writingDirection: WritingDirection {
        get { WritingDirection(serverValue: writingDirectionRaw) }
        set { writingDirectionRaw = newValue.rawValue }
    }

    var alignment: RegionAlignment {
        get { RegionAlignment(serverValue: alignmentRaw) }
        set { alignmentRaw = newValue.rawValue }
    }

    var status: RegionStatus {
        get { RegionStatus(serverValue: statusRaw) }
        set { statusRaw = newValue.rawValue }
    }

    /// A hand edit is final: bump the version, mark it confirmed and re-key it.
    func confirm(translation newTranslation: String, at date: Date = Date()) {
        translation = newTranslation
        status = .confirmed
        version += 1
        updatedAt = date
    }

    var storedSegment: StoredSegment {
        StoredSegment(
            id: remoteID ?? 0,
            imageHash: imageHash,
            seriesID: seriesID,
            chapter: chapter,
            page: page,
            ord: ord,
            box: box,
            source: sourceRaw,
            translation: translation,
            engine: engine,
            writingDirection: writingDirection,
            alignment: alignment,
            textColor: textColor,
            backgroundColor: backgroundColor,
            status: status,
            version: version,
            createdAt: Self.timestamp(createdAt),
            updatedAt: Self.timestamp(updatedAt)
        )
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withSpaceBetweenDateAndTime]
        return formatter.string(from: date)
    }
}

@Model
final class TermEntity {
    @Attribute(.unique) var key: String
    var seriesID: String
    var sourceTerm: String
    var targetTerm: String
    var pos: String
    var notes: String
    var aliasesRaw: String
    var remoteID: Int?
    var series: SeriesEntity?

    init(
        seriesID: String,
        sourceTerm: String,
        targetTerm: String,
        pos: String = "",
        notes: String = "",
        aliases: [String] = [],
        remoteID: Int? = nil
    ) {
        self.key = Self.makeKey(seriesID: seriesID, sourceTerm: sourceTerm)
        self.seriesID = seriesID
        self.sourceTerm = sourceTerm
        self.targetTerm = targetTerm
        self.pos = pos
        self.notes = notes
        self.aliasesRaw = aliases.joined(separator: "\n")
        self.remoteID = remoteID
    }

    var aliases: [String] {
        aliasesRaw
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    var record: TermRecord {
        TermRecord(
            id: remoteID,
            seriesID: seriesID,
            sourceTerm: sourceTerm,
            targetTerm: targetTerm,
            pos: pos,
            notes: notes,
            aliases: aliases
        )
    }

    static func makeKey(seriesID: String, sourceTerm: String) -> String {
        "\(seriesID)\u{1}\(SourceNormalizer.normalize(sourceTerm))"
    }
}
