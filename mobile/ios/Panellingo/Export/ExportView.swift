import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Export the memory as JSONL or COCO, to Files or through the share sheet.
struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKey.seriesID) private var activeSeriesID = SettingsKey.defaultSeriesID

    @State private var format: ExportService.Format = .jsonl
    @State private var scopeToActiveSeries = true
    @State private var isExporting = false
    @State private var document: ExportDocument?
    @State private var shareURL: URL?
    @State private var message: String?

    private var scope: String? {
        scopeToActiveSeries ? activeSeriesID : nil
    }

    private var service: ExportService {
        ExportService(context: context)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Format") {
                    Picker("Format", selection: $format) {
                        ForEach(ExportService.Format.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Scope") {
                    Toggle("Only \(activeSeriesID)", isOn: $scopeToActiveSeries)
                    Text("\(service.lineCount(seriesID: scope)) line\(service.lineCount(seriesID: scope) == 1 ? "" : "s") ready")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Share") {
                    Button {
                        export()
                    } label: {
                        Label("Save to Files", systemImage: "folder")
                    }
                    if let shareURL {
                        ShareLink(item: shareURL) {
                            Label("Share the file", systemImage: "square.and.arrow.up")
                        }
                    }
                }

                if let message {
                    Section {
                        Text(message).font(.footnote)
                    }
                }
            }
            .navigationTitle("Export")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $isExporting,
                document: document,
                contentType: format.contentType,
                defaultFilename: service.fileName(format: format, seriesID: scope)
            ) { result in
                switch result {
                case let .success(url):
                    message = "Saved to \(url.lastPathComponent)."
                case let .failure(error):
                    message = error.localizedDescription
                }
            }
        }
    }

    private func export() {
        do {
            document = ExportDocument(data: try service.data(format: format, seriesID: scope))
            shareURL = try service.temporaryFile(format: format, seriesID: scope)
            isExporting = true
        } catch {
            message = error.localizedDescription
        }
    }
}
