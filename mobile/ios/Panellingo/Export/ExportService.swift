import Foundation
import PanellingoKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Turns the local memory into the same files the server's `panellingo dataset`
/// command writes, so both can be merged into one dataset.
@MainActor
struct ExportService {
    enum Format: String, CaseIterable, Identifiable {
        case jsonl
        case pairs
        case terms
        case coco

        var id: String { rawValue }

        var label: String {
            switch self {
            case .jsonl: return "JSONL — one row per segment"
            case .pairs: return "JSONL — deduplicated pairs"
            case .terms: return "JSONL — glossary"
            case .coco: return "COCO — boxes and translations"
            }
        }

        var fileExtension: String {
            self == .coco ? "json" : "jsonl"
        }

        var contentType: UTType {
            self == .coco ? .json : .plainText
        }
    }

    let context: ModelContext

    func data(format: Format, seriesID: String?) throws -> Data {
        let reader = SegmentReader(context: context)
        let segments = try reader.storedSegments(seriesID: seriesID)
        switch format {
        case .jsonl:
            return Data(try JSONLExport.segments(segments).utf8)
        case .pairs:
            return Data(try JSONLExport.pairs(segments).utf8)
        case .terms:
            return Data(try JSONLExport.terms(try reader.terms(seriesID: seriesID)).utf8)
        case .coco:
            return try COCOExport.data(from: segments, imageSizes: try reader.imageSizes())
        }
    }

    func fileName(format: Format, seriesID: String?) -> String {
        let scope = seriesID ?? "all-series"
        return "panellingo-\(scope)-\(format.rawValue).\(format.fileExtension)"
    }

    /// A temporary file for the share sheet; deleted by the system eventually.
    func temporaryFile(format: Format, seriesID: String?) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName(format: format, seriesID: seriesID))
        try data(format: format, seriesID: seriesID).write(to: url, options: .atomic)
        return url
    }

    func lineCount(seriesID: String?) -> Int {
        (try? SegmentReader(context: context).storedSegments(seriesID: seriesID).count) ?? 0
    }
}

/// `FileDocument` shell so `.fileExporter` can save to Files.
struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .plainText] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
