import Foundation
import ImageIO
import PanellingoKit
import UIKit
import Vision

enum OcrError: Error, LocalizedError {
    case unsupportedImage
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedImage:
            return "This image cannot be decoded."
        case let .recognitionFailed(message):
            return "Text recognition failed: \(message)"
        }
    }
}

/// Vision text recognition behind the Kit's ``OcrEngine`` protocol.
///
/// An actor so the synchronous `VNImageRequestHandler.perform` runs off the main
/// actor while the returned regions (value types) cross back safely.
actor VisionOcrEngine: OcrEngine {
    /// Vision answers normalised boxes with the origin at the bottom-left; the
    /// server's convention is top-left, so every box is flipped.
    private let recognitionLevel: VNRequestTextRecognitionLevel
    private let languages: [String]
    private let usesLanguageCorrection: Bool

    init(
        recognitionLevel: VNRequestTextRecognitionLevel = .accurate,
        languages: [String] = ["ja-JP", "ko-KR", "zh-Hans", "zh-Hant", "en-US"],
        usesLanguageCorrection: Bool = true
    ) {
        self.recognitionLevel = recognitionLevel
        self.languages = languages
        self.usesLanguageCorrection = usesLanguageCorrection
    }

    func recognize(imageData: Data) async throws -> [DetectedRegion] {
        guard let image = UIImage(data: imageData), let cgImage = image.cgImage else {
            throw OcrError.unsupportedImage
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = recognitionLevel
        request.usesLanguageCorrection = usesLanguageCorrection
        request.recognitionLanguages = languages
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            orientation: Self.orientation(for: image.imageOrientation),
            options: [:]
        )
        do {
            try handler.perform([request])
        } catch {
            throw OcrError.recognitionFailed(error.localizedDescription)
        }

        let observations = request.results ?? []
        var regions: [DetectedRegion] = []
        regions.reserveCapacity(observations.count)

        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let rect = observation.boundingBox
            let box = NormalizedBox.fromVision(
                x: Double(rect.origin.x),
                y: Double(rect.origin.y),
                w: Double(rect.size.width),
                h: Double(rect.size.height)
            )
            // Vision already splits each text line into its own observation, so
            // nothing is merged here; ``RegionPipeline`` treats them 1:1.
            regions.append(
                DetectedRegion(
                    source: text,
                    box: box,
                    writingDirection: WritingDirectionHeuristic.detect(text: text, box: box),
                    alignment: .left
                )
            )
        }

        // Reading order: top to bottom, then left to right, so `ord` is stable.
        return regions.sorted { first, second in
            if abs(first.box.y - second.box.y) > 0.01 { return first.box.y < second.box.y }
            return first.box.x < second.box.x
        }
    }

    private static func orientation(for orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
