import Foundation
import SwiftData
import PanellingoKit

/// Translation-memory lookup over SwiftData.
///
/// A fresh `ModelContext` per call keeps the type `Sendable` (the container is),
/// so `RegionPipeline` can query it from any executor without touching the main
/// context the UI is editing.
struct SwiftDataTranslationMemory: TranslationMemoryProviding {
    let container: ModelContainer

    init(container: ModelContainer = AppStore.container) {
        self.container = container
    }

    func hit(for key: TranslationMemoryKey, seriesID: String) async throws -> MemoryHit? {
        let context = ModelContext(container)
        let normalized = key.value
        let series = seriesID
        var descriptor = FetchDescriptor<SegmentEntity>(
            predicate: #Predicate<SegmentEntity> { segment in
                segment.sourceNorm == normalized && segment.seriesID == series
            },
            sortBy: [SortDescriptor(\SegmentEntity.updatedAt, order: .reverse)]
        )
        // A handful of recent rows is enough: confirmed wins, else the newest.
        descriptor.fetchLimit = 8
        let matches = try context.fetch(descriptor)
        guard !matches.isEmpty else { return nil }
        let best = matches.first(where: { $0.status == .confirmed }) ?? matches[0]
        guard !best.translation.isEmpty else { return nil }
        return MemoryHit(translation: best.translation, status: best.status, version: best.version)
    }
}

/// Writes for one page: the image row and its segments.
@MainActor
struct SegmentWriter {
    let context: ModelContext
    let engine: String

    /// Find the page by content hash; a repeated import or a re-shared page must
    /// not run OCR twice.
    func existingImage(hash: String) throws -> ComicImageEntity? {
        var descriptor = FetchDescriptor<ComicImageEntity>(
            predicate: #Predicate<ComicImageEntity> { image in image.hash == hash }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func ensureSeries(identifier: String) throws -> SeriesEntity {
        var descriptor = FetchDescriptor<SeriesEntity>(
            predicate: #Predicate<SeriesEntity> { series in series.identifier == identifier }
        )
        descriptor.fetchLimit = 1
        if let existing = try context.fetch(descriptor).first {
            return existing
        }
        let created = SeriesEntity(identifier: identifier, title: identifier)
        context.insert(created)
        return created
    }

    @discardableResult
    func store(
        hash: String,
        fileName: String,
        width: Int,
        height: Int,
        seriesID: String,
        chapter: Int?,
        page: Int?,
        regions: [PlannedRegion]
    ) throws -> ComicImageEntity {
        let series = try ensureSeries(identifier: seriesID)
        let image = ComicImageEntity(
            hash: hash,
            seriesID: seriesID,
            chapter: chapter,
            page: page,
            width: width,
            height: height,
            engine: engine,
            fileName: fileName
        )
        image.series = series
        context.insert(image)

        for (ordinal, region) in regions.enumerated() {
            let segment = SegmentEntity(
                key: "\(hash)#\(ordinal)",
                imageHash: hash,
                seriesID: seriesID,
                chapter: chapter,
                page: page,
                ord: ordinal,
                box: region.box,
                source: region.source,
                translation: region.translation,
                engine: engine,
                writingDirection: region.writingDirection,
                alignment: region.alignment,
                textColor: region.textColor,
                backgroundColor: region.backgroundColor,
                status: region.status,
                version: region.version
            )
            segment.image = image
            context.insert(segment)
        }
        try context.save()
        return image
    }

    /// A hand edit: the line becomes `confirmed` and the memory keeps it.
    func confirm(segment: SegmentEntity, translation: String) throws {
        segment.confirm(translation: translation)
        try context.save()
    }
}

/// Read-only queries used by export and by the server pull.
@MainActor
struct SegmentReader {
    let context: ModelContext

    func storedSegments(seriesID: String?) throws -> [StoredSegment] {
        let descriptor: FetchDescriptor<SegmentEntity>
        if let seriesID {
            descriptor = FetchDescriptor<SegmentEntity>(
                predicate: #Predicate<SegmentEntity> { segment in segment.seriesID == seriesID },
                sortBy: [
                    SortDescriptor(\SegmentEntity.seriesID),
                    SortDescriptor(\SegmentEntity.imageHash),
                    SortDescriptor(\SegmentEntity.ord)
                ]
            )
        } else {
            descriptor = FetchDescriptor<SegmentEntity>(
                sortBy: [
                    SortDescriptor(\SegmentEntity.seriesID),
                    SortDescriptor(\SegmentEntity.imageHash),
                    SortDescriptor(\SegmentEntity.ord)
                ]
            )
        }
        return try context.fetch(descriptor).map(\.storedSegment)
    }

    func imageSizes() throws -> [String: COCOImageSize] {
        let images = try context.fetch(FetchDescriptor<ComicImageEntity>())
        var sizes: [String: COCOImageSize] = [:]
        for image in images {
            sizes[image.hash] = image.imageSize
        }
        return sizes
    }

    func terms(seriesID: String?) throws -> [TermRecord] {
        let descriptor: FetchDescriptor<TermEntity>
        if let seriesID {
            descriptor = FetchDescriptor<TermEntity>(
                predicate: #Predicate<TermEntity> { term in term.seriesID == seriesID },
                sortBy: [SortDescriptor(\TermEntity.sourceTerm)]
            )
        } else {
            descriptor = FetchDescriptor<TermEntity>(sortBy: [SortDescriptor(\TermEntity.sourceTerm)])
        }
        return try context.fetch(descriptor).map(\.record)
    }
}
