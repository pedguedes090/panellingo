import PanellingoKit
import SwiftData
import SwiftUI
import UIKit

/// The reader: one page with its translation layer on top, a toggle and a close
/// action, and a hand edit for any line that reads wrong.
struct SheetView: View {
    let image: ComicImageEntity

    @EnvironmentObject private var processor: SheetProcessor
    @Environment(\.dismiss) private var dismiss

    @State private var isOverlayVisible = true
    @State private var editing: OverlayRegion?
    @State private var draft = ""

    var body: some View {
        GeometryReader { proxy in
            let container = PixelRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height)
            // Boxes are relative to the page, so the page's own rect is the canvas:
            // a letterboxed image must not stretch its bubbles.
            let canvas = PixelRect.aspectFit(
                width: Double(image.width),
                height: Double(image.height),
                in: container
            )

            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.94).ignoresSafeArea()

                if let uiImage = ImageStore.image(for: image.fileName) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .frame(width: canvas.width, height: canvas.height)
                        .position(x: canvas.midX, y: canvas.midY)
                }

                TranslationOverlayView(
                    regions: OverlayRegion.regions(for: image),
                    canvas: canvas,
                    isVisible: $isOverlayVisible,
                    onEdit: { region in beginEditing(region) },
                    onClose: { dismiss() }
                )
            }
        }
        .navigationTitle(image.caption)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isOverlayVisible.toggle()
                } label: {
                    Image(systemName: isOverlayVisible ? "eye.slash" : "eye")
                }
                .accessibilityLabel(isOverlayVisible ? "Hide translations" : "Show translations")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Close") { dismiss() }
            }
        }
        .sheet(item: $editing) { region in
            editor(for: region)
        }
    }

    private func editor(for region: OverlayRegion) -> some View {
        NavigationStack {
            Form {
                Section("Recognised text") {
                    Text(region.source)
                }
                Section("Translation") {
                    TextField("Translation", text: $draft, axis: .vertical)
                        .lineLimit(3...10)
                }
                if region.segment.needsReview {
                    Section {
                        Label(
                            "This line was edited elsewhere; the local text was kept.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.footnote)
                    }
                }
            }
            .navigationTitle("Edit line")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { editing = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(region) }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func beginEditing(_ region: OverlayRegion) {
        draft = region.translation
        editing = region
    }

    private func save(_ region: OverlayRegion) {
        let translation = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await processor.confirm(segment: region.segment, translation: translation)
            editing = nil
        }
    }
}
