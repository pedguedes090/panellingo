import Foundation
import UIKit

/// Page images live on disk, keyed by their SHA-256 hash; the database only
/// keeps the file name. Same reasoning as the server: boxes and text are small,
/// images are not.
enum ImageStore {
    static let directoryName = "Pages"

    static func directory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent(directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func write(pngData: Data, hash: String) throws -> String {
        let fileName = "\(hash).png"
        try pngData.write(to: try directory().appendingPathComponent(fileName), options: .atomic)
        return fileName
    }

    static func url(for fileName: String) throws -> URL {
        try directory().appendingPathComponent(fileName)
    }

    static func image(for fileName: String) -> UIImage? {
        guard let url = try? url(for: fileName) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    static func remove(fileName: String) {
        guard let url = try? url(for: fileName) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
