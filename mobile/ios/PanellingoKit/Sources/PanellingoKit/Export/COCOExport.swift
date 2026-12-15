import Foundation

public struct COCOImageSize: Hashable, Sendable, Codable {
    public var width: Int
    public var height: Int

    public init(width: Int = 0, height: Int = 0) {
        self.width = width
        self.height = height
    }
}

public struct COCOInfo: Hashable, Sendable, Codable {
    public var description: String
    public var version: String

    public init(description: String = "Panellingo translation memory", version: String = "1.0") {
        self.description = description
        self.version = version
    }
}

public struct COCOImage: Hashable, Sendable, Codable {
    public var id: Int
    public var fileName: String
    public var width: Int
    public var height: Int
    public var seriesID: String

    public init(id: Int, fileName: String, width: Int, height: Int, seriesID: String) {
        self.id = id
        self.fileName = fileName
        self.width = width
        self.height = height
        self.seriesID = seriesID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case fileName = "file_name"
        case width
        case height
        case seriesID = "series_id"
    }
}

public struct COCOAttributes: Hashable, Sendable, Codable {
    public var source: String
    public var translation: String
    public var status: RegionStatus
    public var writingDirection: WritingDirection

    public init(
        source: String,
        translation: String,
        status: RegionStatus,
        writingDirection: WritingDirection
    ) {
        self.source = source
        self.translation = translation
        self.status = status
        self.writingDirection = writingDirection
    }

    private enum CodingKeys: String, CodingKey {
        case source
        case translation
        case status
        case writingDirection = "writing_direction"
    }
}

public struct COCOAnnotation: Hashable, Sendable, Codable {
    public var id: Int
    public var imageID: Int
    public var categoryID: Int
    /// `[x, y, w, h]` in image pixels, rounded to two decimals.
    public var bbox: [Double]
    public var area: Double
    public var isCrowd: Int
    public var attributes: COCOAttributes

    public init(
        id: Int,
        imageID: Int,
        categoryID: Int = 1,
        bbox: [Double],
        area: Double,
        isCrowd: Int = 0,
        attributes: COCOAttributes
    ) {
        self.id = id
        self.imageID = imageID
        self.categoryID = categoryID
        self.bbox = bbox
        self.area = area
        self.isCrowd = isCrowd
        self.attributes = attributes
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case imageID = "image_id"
        case categoryID = "category_id"
        case bbox
        case area
        case isCrowd = "iscrowd"
        case attributes
    }
}

public struct COCOCategory: Hashable, Sendable, Codable {
    public var id: Int
    public var name: String
    public var supercategory: String

    public init(id: Int = 1, name: String = "text", supercategory: String = "translation") {
        self.id = id
        self.name = name
        self.supercategory = supercategory
    }
}

public struct COCODocument: Hashable, Sendable, Codable {
    public var info: COCOInfo
    public var licenses: [JSONValue]
    public var images: [COCOImage]
    public var annotations: [COCOAnnotation]
    public var categories: [COCOCategory]

    public init(
        info: COCOInfo = COCOInfo(),
        licenses: [JSONValue] = [],
        images: [COCOImage] = [],
        annotations: [COCOAnnotation] = [],
        categories: [COCOCategory] = [COCOCategory()]
    ) {
        self.info = info
        self.licenses = licenses
        self.images = images
        self.annotations = annotations
        self.categories = categories
    }
}

/// COCO export, reproducing `export_coco()` from
/// `modules/translation/repository/store.py`: one image per `image_hash` in first
/// appearance order, one annotation per segment, boxes scaled by the stored
/// image size and rounded to two decimals.
public enum COCOExport {
    public static func document(
        from segments: [StoredSegment],
        imageSizes: [String: COCOImageSize]
    ) -> COCODocument {
        var images: [COCOImage] = []
        var imageIDByHash: [String: Int] = [:]
        var annotations: [COCOAnnotation] = []
        annotations.reserveCapacity(segments.count)

        for segment in segments {
            let hash = segment.imageHash.isEmpty ? "segment-\(segment.id)" : segment.imageHash
            let imageID: Int
            if let existing = imageIDByHash[hash] {
                imageID = existing
            } else {
                let size = imageSizes[hash] ?? COCOImageSize()
                let image = COCOImage(
                    id: images.count + 1,
                    fileName: "\(hash).png",
                    width: size.width,
                    height: size.height,
                    seriesID: segment.seriesID
                )
                images.append(image)
                imageIDByHash[hash] = image.id
                imageID = image.id
            }

            let size = imageSizes[hash] ?? COCOImageSize()
            let width = Double(size.width)
            let height = Double(size.height)
            let box = segment.box
            annotations.append(
                COCOAnnotation(
                    id: annotations.count + 1,
                    imageID: imageID,
                    categoryID: 1,
                    bbox: [
                        round2(box.x * width),
                        round2(box.y * height),
                        round2(box.w * width),
                        round2(box.h * height)
                    ],
                    area: round2(box.w * box.h * width * height),
                    isCrowd: 0,
                    attributes: COCOAttributes(
                        source: segment.source,
                        translation: segment.translation,
                        status: segment.status,
                        writingDirection: segment.writingDirection
                    )
                )
            )
        }

        return COCODocument(
            info: COCOInfo(),
            licenses: [],
            images: images,
            annotations: annotations,
            categories: [COCOCategory()]
        )
    }

    public static func data(
        from segments: [StoredSegment],
        imageSizes: [String: COCOImageSize]
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(document(from: segments, imageSizes: imageSizes))
    }

    public static func string(
        from segments: [StoredSegment],
        imageSizes: [String: COCOImageSize]
    ) throws -> String {
        String(decoding: try data(from: segments, imageSizes: imageSizes), as: UTF8.self)
    }

    /// Two decimals, halves to even — the rounding Python's `round()` applies.
    static func round2(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (value * 100).rounded(.toNearestOrEven) / 100
    }
}
