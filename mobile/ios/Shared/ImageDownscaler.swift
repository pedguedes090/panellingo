import UIKit

/// Downscaling shared for both targets.
///
/// The Share Extension is memory-limited (~120 MB) and pages arrive at print
/// resolution, so every page is resized before it is written to the App Group
/// and OCR never sees more than ``maximumPixelSize`` on the long edge.
enum ImageDownscaler {
    static let maximumPixelSize: CGFloat = 2000

    /// Resize so the longest edge is at most `maxPixelSize`, preserving aspect
    /// ratio, then re-encode as PNG (one format on disk means one decoder).
    static func pngData(from image: UIImage, maxPixelSize: CGFloat = maximumPixelSize) -> Data? {
        downscaled(image, maxPixelSize: maxPixelSize).pngData()
    }

    static func downscaled(_ image: UIImage, maxPixelSize: CGFloat = maximumPixelSize) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxPixelSize, longest > 0, image.size.width > 0, image.size.height > 0 else {
            return image
        }
        let scale = maxPixelSize / longest
        let size = CGSize(
            width: max(1, (image.size.width * scale).rounded()),
            height: max(1, (image.size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
