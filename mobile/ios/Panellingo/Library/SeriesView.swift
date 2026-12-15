import PanellingoKit
import SwiftData
import SwiftUI
import UIKit

/// One series: its pages, newest import last, each opening the reader.
struct SeriesView: View {
    let series: SeriesEntity

    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKey.seriesID) private var activeSeriesID = SettingsKey.defaultSeriesID

    var body: some View {
        List {
            Section {
                ForEach(series.sortedImages) { image in
                    NavigationLink {
                        SheetView(image: image)
                    } label: {
                        row(for: image)
                    }
                }
                .onDelete(perform: delete)
            } footer: {
                Text("\(series.sortedImages.count) page\(series.sortedImages.count == 1 ? "" : "s") · \(lineCount) line\(lineCount == 1 ? "" : "s")")
            }
        }
        .navigationTitle(series.displayTitle)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    activeSeriesID = series.identifier
                } label: {
                    Label("Use for new imports", systemImage: series.identifier == activeSeriesID ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .disabled(series.identifier == activeSeriesID)
            }
        }
    }

    private var lineCount: Int {
        series.sortedImages.reduce(0) { $0 + $1.segments.count }
    }

    private func row(for image: ComicImageEntity) -> some View {
        HStack(spacing: 12) {
            thumbnail(for: image)
            VStack(alignment: .leading, spacing: 2) {
                Text(image.caption).font(.headline)
                Text("\(image.segments.count) line\(image.segments.count == 1 ? "" : "s") · \(image.width)×\(image.height)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if image.segments.contains(where: { $0.needsReview }) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Needs review")
            }
        }
    }

    private func thumbnail(for image: ComicImageEntity) -> some View {
        Group {
            if let uiImage = ImageStore.image(for: image.fileName) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 44, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func delete(_ offsets: IndexSet) {
        let images = series.sortedImages
        for index in offsets {
            let image = images[index]
            ImageStore.remove(fileName: image.fileName)
            context.delete(image)
        }
        try? context.save()
    }
}
