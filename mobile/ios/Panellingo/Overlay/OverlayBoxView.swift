import PanellingoKit
import SwiftUI

/// One translated bubble, drawn where the OCR found it.
///
/// The angle comes from the box (`rotationEffect`) and vertical CJK text is laid
/// out on rotated axes, so a right-to-left column reads top to bottom like the
/// original page. Tap shows the recognised source line; long press edits it.
struct OverlayBoxView: View {
    let region: OverlayRegion
    let canvas: PixelRect
    var onEdit: () -> Void

    @State private var showsSource = false

    private static let accent = Color(red: 1.0, green: 0.36, blue: 0.54)

    var body: some View {
        let text = showsSource ? region.source : region.translation
        let frame = region.box.pixelRect(in: canvas)
        let vertical = region.direction.isVertical
        let layoutFrame = OverlayFontFitter.layoutRect(for: frame, vertical: vertical)
        let placement = OverlayLayout.placement(
            for: region.box,
            in: canvas,
            direction: region.direction,
            text: text
        ) { size in
            TextMeasurer.metrics(text: text, fontSize: size, maxWidth: layoutFrame.width)
        }

        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(background)
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(border, lineWidth: region.status == .confirmed ? 1.6 : 0.8)
                }
                .frame(width: placement.frame.width, height: placement.frame.height)

            Text(text)
                .font(.system(size: placement.fontSize, weight: .medium))
                .foregroundStyle(foreground)
                .multilineTextAlignment(alignment)
                .minimumScaleFactor(0.4)
                .lineLimit(nil)
                .padding(.horizontal, 3)
                .frame(width: placement.layoutFrame.width, height: placement.layoutFrame.height)
                // Vertical CJK is drawn as horizontal text on rotated axes: the
                // column reads top to bottom instead of left to right.
                .rotationEffect(.degrees(vertical ? 90 : 0))
        }
        .rotationEffect(.degrees(placement.rotationDegrees))
        .position(x: placement.frame.midX, y: placement.frame.midY)
        .contentShape(Rectangle())
        .onTapGesture { showsSource.toggle() }
        .onLongPressGesture(minimumDuration: 0.4) { onEdit() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(region.translation.isEmpty ? region.source : region.translation)
        .accessibilityAddTraits(.isButton)
    }

    /// Detected colours are only used when they keep the text readable,
    /// exactly like the browser overlay.
    private var palette: (background: Color, text: Color)? {
        guard
            let background = region.backgroundColor,
            let text = region.textColor,
            ColourContrast.isLegible(background: background, text: text),
            let backgroundColour = Color(hex: background),
            let textColour = Color(hex: text)
        else { return nil }
        return (backgroundColour, textColour)
    }

    private var background: Color {
        palette?.background ?? Color.black.opacity(region.status == .draft ? 0.78 : 0.86)
    }

    private var foreground: Color {
        palette?.text ?? Color.white
    }

    private var border: Color {
        switch region.status {
        case .confirmed: return Color.green.opacity(0.9)
        case .refined: return Self.accent.opacity(0.55)
        case .draft: return Self.accent.opacity(0.3)
        }
    }

    private var alignment: TextAlignment {
        switch region.alignment {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        case .justify: return .leading
        }
    }
}

extension Color {
    /// Build a colour from the `#rrggbb` strings the engines report.
    init?(hex: String) {
        guard let rgb = ColourContrast.rgb(fromHex: hex) else { return nil }
        self.init(
            .sRGB,
            red: Double(rgb.red) / 255,
            green: Double(rgb.green) / 255,
            blue: Double(rgb.blue) / 255,
            opacity: 1
        )
    }
}
