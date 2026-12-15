import Foundation

/// One text block as the on-device OCR saw it. Geometry only — no translation,
/// no identity, because nothing has been stored yet.
public struct DetectedRegion: Hashable, Sendable {
    public var source: String
    public var box: NormalizedBox
    public var writingDirection: WritingDirection
    public var alignment: RegionAlignment
    public var textColor: String?
    public var backgroundColor: String?

    public init(
        source: String,
        box: NormalizedBox,
        writingDirection: WritingDirection = .horizontal,
        alignment: RegionAlignment = .left,
        textColor: String? = nil,
        backgroundColor: String? = nil
    ) {
        self.source = source
        self.box = box
        self.writingDirection = writingDirection
        self.alignment = alignment
        self.textColor = textColor
        self.backgroundColor = backgroundColor
    }
}

/// Where a region's translation came from.
public enum TranslationOrigin: String, Hashable, Sendable, Codable {
    /// Reused from the translation memory; nothing was translated on this run.
    case memory
    /// Freshly produced by the translator.
    case engine
    /// The OCR produced no usable key (punctuation, blank).
    case empty
}

/// A region after the memory lookup and the batch translation: ready to be
/// stored and drawn.
public struct PlannedRegion: Hashable, Sendable {
    public var source: String
    public var translation: String
    public var box: NormalizedBox
    public var writingDirection: WritingDirection
    public var alignment: RegionAlignment
    public var textColor: String?
    public var backgroundColor: String?
    public var status: RegionStatus
    public var version: Int
    public var origin: TranslationOrigin

    public init(
        source: String,
        translation: String,
        box: NormalizedBox,
        writingDirection: WritingDirection = .horizontal,
        alignment: RegionAlignment = .left,
        textColor: String? = nil,
        backgroundColor: String? = nil,
        status: RegionStatus = .draft,
        version: Int = 1,
        origin: TranslationOrigin = .engine
    ) {
        self.source = source
        self.translation = translation
        self.box = box
        self.writingDirection = writingDirection
        self.alignment = alignment
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.status = status
        self.version = version
        self.origin = origin
    }

}

/// Text recognition. Implemented by `VisionOcrEngine` in the app; the Kit only
/// needs bytes in and regions out, so tests can use a fake.
public protocol OcrEngine: Sendable {
    func recognize(imageData: Data) async throws -> [DetectedRegion]
}

/// Batch translation of source lines into the target language.
public protocol Translator: Sendable {
    /// Translate `sources` in one go. The result must line up with the input:
    /// same count, same order.
    func translate(_ sources: [String], seriesID: String) async throws -> [String]
}

/// Read side of the local translation memory.
public protocol TranslationMemoryProviding: Sendable {
    func hit(for key: TranslationMemoryKey, seriesID: String) async throws -> MemoryHit?
}

public enum PipelineError: Error, Hashable, Sendable {
    /// A translator answered with a different number of lines than it was given.
    case translationCountMismatch(expected: Int, actual: Int)
    case emptyBatch
}

extension PipelineError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .translationCountMismatch(expected, actual):
            return "The translator returned \(actual) lines for \(expected) requests."
        case .emptyBatch:
            return "There is nothing to translate."
        }
    }
}

/// The on-device cascade: OCR regions -> translation-memory lookup -> one batch
/// translation for the misses -> storable regions.
///
/// This is deliberately a value type over two protocols: the app plugs in
/// SwiftData and the Apple Translation framework, and the tests plug in fakes,
/// so the ordering and reuse rules are provable without a device.
public struct RegionPipeline: Sendable {
    private let memory: any TranslationMemoryProviding
    private let translator: any Translator
    private let translatorName: String

    public init(
        memory: any TranslationMemoryProviding,
        translator: any Translator,
        translatorName: String = "apple-translation"
    ) {
        self.memory = memory
        self.translator = translator
        self.translatorName = translatorName
    }

    /// Name recorded on the segments this pipeline writes.
    public var engineName: String { translatorName }

    public func plan(_ detected: [DetectedRegion], seriesID: String) async throws -> [PlannedRegion] {
        guard !detected.isEmpty else { return [] }

        var keys: [TranslationMemoryKey?] = []
        keys.reserveCapacity(detected.count)
        var orderedKeys: [TranslationMemoryKey] = []
        var seen = Set<TranslationMemoryKey>()
        for region in detected {
            let key = TranslationMemoryKey(text: region.source)
            keys.append(key)
            if let key, seen.insert(key).inserted {
                orderedKeys.append(key)
            }
        }

        var hits: [TranslationMemoryKey: MemoryHit] = [:]
        for key in orderedKeys {
            if let hit = try await memory.hit(for: key, seriesID: seriesID), !hit.translation.isEmpty {
                hits[key] = hit
            }
        }

        // One translation request per distinct missing line, in first-appearance
        // order, so two bubbles with the same text are paid for once.
        var missKeys: [TranslationMemoryKey] = []
        var requestByKey: [TranslationMemoryKey: String] = [:]
        for (index, key) in keys.enumerated() {
            guard let key, hits[key] == nil, requestByKey[key] == nil else { continue }
            missKeys.append(key)
            requestByKey[key] = detected[index].source
        }

        var translations: [TranslationMemoryKey: String] = [:]
        if !missKeys.isEmpty {
            let requests = missKeys.compactMap { requestByKey[$0] }
            let answers = try await translator.translate(requests, seriesID: seriesID)
            guard answers.count == requests.count else {
                throw PipelineError.translationCountMismatch(expected: requests.count, actual: answers.count)
            }
            for (key, answer) in zip(missKeys, answers) {
                translations[key] = answer
            }
        }

        var planned: [PlannedRegion] = []
        planned.reserveCapacity(detected.count)
        for (index, region) in detected.enumerated() {
            var result = PlannedRegion(
                source: region.source,
                translation: "",
                box: region.box,
                writingDirection: region.writingDirection,
                alignment: region.alignment,
                textColor: region.textColor,
                backgroundColor: region.backgroundColor,
                status: .draft,
                version: 1,
                origin: .empty
            )
            if let key = keys[index] {
                if let hit = hits[key] {
                    result.translation = hit.translation
                    result.status = hit.status
                    result.version = hit.version
                    result.origin = .memory
                } else if let translation = translations[key] {
                    result.translation = translation
                    result.status = .draft
                    result.origin = .engine
                }
            }
            planned.append(result)
        }
        return planned
    }
}
