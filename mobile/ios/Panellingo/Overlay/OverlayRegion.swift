import Foundation
import PanellingoKit

/// What the overlay needs from a stored segment, without handing SwiftData
/// observers to the drawing code.
struct OverlayRegion: Identifiable {
    let segment: SegmentEntity

    var id: String { segment.key }
    var box: NormalizedBox { segment.box }
    var direction: WritingDirection { segment.writingDirection }
    var alignment: RegionAlignment { segment.alignment }
    var translation: String { segment.translation }
    var source: String { segment.sourceRaw }
    var status: RegionStatus { segment.status }
    var backgroundColor: String? { segment.backgroundColor }
    var textColor: String? { segment.textColor }

    static func regions(for image: ComicImageEntity) -> [OverlayRegion] {
        image.orderedSegments
            .filter { !$0.translation.isEmpty || !$0.sourceRaw.isEmpty }
            .map(OverlayRegion.init(segment:))
    }
}
