import PanellingoKit
import SwiftUI

/// The translation layer: one box per region over the displayed page, plus the
/// controls that mirror the browser extension (line count, hide/show, close).
struct TranslationOverlayView: View {
    let regions: [OverlayRegion]
    let canvas: PixelRect
    @Binding var isVisible: Bool
    var onEdit: (OverlayRegion) -> Void
    var onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isVisible {
                ForEach(regions) { region in
                    OverlayBoxView(region: region, canvas: canvas) {
                        onEdit(region)
                    }
                }
            }
            toolbar
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text(lineCountLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Button {
                isVisible.toggle()
            } label: {
                Image(systemName: isVisible ? "eye.slash" : "eye")
                    .imageScale(.medium)
                    .frame(width: 24, height: 24)
            }
            .accessibilityLabel(isVisible ? "Hide translations" : "Show translations")

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .imageScale(.medium)
                    .frame(width: 24, height: 24)
            }
            .accessibilityLabel("Close the overlay")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.thinMaterial, in: Capsule())
        .padding(10)
    }

    private var lineCountLabel: String {
        switch regions.count {
        case 0: return "no text"
        case 1: return "1 line"
        default: return "\(regions.count) lines"
        }
    }
}
