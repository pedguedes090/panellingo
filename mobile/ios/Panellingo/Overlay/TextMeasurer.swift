import Foundation
import PanellingoKit
import UIKit

/// Measures a wrapped text block with the same font the overlay draws, so the
/// pure fitter in ``PanellingoKit`` can pick a size that actually fits.
enum TextMeasurer {
    static func metrics(text: String, fontSize: Double, maxWidth: Double) -> TextMetrics {
        guard !text.isEmpty, maxWidth > 0, fontSize > 0 else { return .zero }
        let font = UIFont.systemFont(ofSize: CGFloat(fontSize), weight: .medium)
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: CGFloat(maxWidth), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return TextMetrics(
            width: min(Double(bounds.width), maxWidth),
            height: min(Double(bounds.height.rounded(.up)), 10_000)
        )
    }
}
