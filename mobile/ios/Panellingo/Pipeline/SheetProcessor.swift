import Foundation
import PanellingoKit
import SwiftData
import UIKit

/// Runs one shared or imported page through the on-device pipeline:
/// downscale -> hash -> (already stored?) -> OCR -> memory lookup + translate -> store.
@MainActor
final class SheetProcessor: ObservableObject {
    enum Stage: String {
        case idle = ""
        case downscaling = "Preparing the page…"
        case recognising = "Reading the text…"
        case translating = "Translating…"
        case saving = "Saving…"
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var lastError: String?

    private let container: ModelContainer
    private let context: ModelContext
    private let ocr: any OcrEngine
    private let memory: any TranslationMemoryProviding

    init(
        container: ModelContainer = AppStore.container,
        ocr: any OcrEngine = VisionOcrEngine(),
        memory: (any TranslationMemoryProviding)? = nil
    ) {
        self.container = container
        self.context = container.mainContext
        self.ocr = ocr
        self.memory = memory ?? SwiftDataTranslationMemory(container: container)
    }

    func process(
        image: UIImage,
        seriesID: String,
        chapter: Int?,
        page: Int?,
        translator: any Translator
    ) async throws -> ComicImageEntity {
        lastError = nil
        stage = .downscaling
        defer { stage = .idle }

        guard let data = ImageDownscaler.pngData(from: image) else {
            throw OcrError.unsupportedImage
        }
        let scaled = ImageDownscaler.downscaled(image)
        let hash = ContentHasher.sha256Hex(data)
        let pipeline = RegionPipeline(memory: memory, translator: translator)
        let writer = SegmentWriter(context: context, engine: pipeline.engineName)

        // The image hash is the same cache key the server uses: a re-shared page
        // is rendered from the database instead of being OCR'd again.
        if let existing = try writer.existingImage(hash: hash) {
            if !existing.segments.isEmpty {
                return existing
            }
            // A previous run found no text and stored a stub row; the unique hash
            // means it has to go before this attempt can insert.
            context.delete(existing)
            try context.save()
        }

        let fileName = try ImageStore.write(pngData: data, hash: hash)
        stage = .recognising
        let detected = try await ocr.recognize(imageData: data)
        guard !detected.isEmpty else {
            let image = try writer.store(
                hash: hash,
                fileName: fileName,
                width: Int(scaled.size.width),
                height: Int(scaled.size.height),
                seriesID: seriesID,
                chapter: chapter,
                page: page,
                regions: []
            )
            return image
        }

        stage = .translating
        let planned = try await pipeline.plan(detected, seriesID: seriesID)

        stage = .saving
        return try writer.store(
            hash: hash,
            fileName: fileName,
            width: Int(scaled.size.width),
            height: Int(scaled.size.height),
            seriesID: seriesID,
            chapter: chapter,
            page: page,
            regions: planned
        )
    }

    /// Save a hand edit locally, then forward it when the row came from a server.
    /// A 409 keeps the local text and flags the line for review, exactly like the
    /// browser extension: the device's memory is the source of truth.
    func confirm(segment: SegmentEntity, translation: String) async {
        do {
            try SegmentWriter(context: context, engine: segment.engine)
                .confirm(segment: segment, translation: translation)
        } catch {
            lastError = error.localizedDescription
            return
        }

        guard let remoteID = segment.remoteID, let remoteVersion = segment.remoteVersion else { return }
        let result = await ServerSync.push(
            segmentID: remoteID,
            translation: translation,
            version: remoteVersion
        )
        switch result {
        case let .success(version):
            segment.remoteVersion = version
            segment.needsReview = false
        case let .failure(error):
            if let apiError = error as? APIError, apiError.isConflict {
                segment.needsReview = true
            } else {
                lastError = error.localizedDescription
            }
        }
        try? context.save()
    }

    func image(for entity: ComicImageEntity) -> UIImage? {
        ImageStore.image(for: entity.fileName)
    }
}
