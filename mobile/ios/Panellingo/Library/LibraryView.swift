import PanellingoKit
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// The library: series, their pages, and the two ways in (Photos/Files or the
/// Share Extension).
struct LibraryView: View {
    @EnvironmentObject private var translationHost: TranslationHost
    @EnvironmentObject private var processor: SheetProcessor
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase

    @Query(sort: \SeriesEntity.createdAt, order: .reverse) private var series: [SeriesEntity]

    @AppStorage(SettingsKey.seriesID) private var activeSeriesID = SettingsKey.defaultSeriesID
    @AppStorage(SettingsKey.targetLanguage) private var targetLanguageID = SettingsKey.defaultTargetLanguage

    @State private var photoSelection: PhotosPickerItem?
    @State private var isPickingPhoto = false
    @State private var isPickingFile = false
    @State private var isShowingExport = false
    @State private var isShowingSettings = false
    @State private var isNamingSeries = false
    @State private var newSeriesName = ""
    @State private var sharedCount = 0
    @State private var isBusy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                if sharedCount > 0 { sharedSection }
                seriesSection
                if let message {
                    Section {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Panellingo")
            .toolbar { toolbarContent }
            .overlay(alignment: .bottom) { busyIndicator }
            .photosPicker(isPresented: $isPickingPhoto, selection: $photoSelection, matching: .images)
            .fileImporter(
                isPresented: $isPickingFile,
                allowedContentTypes: [.image],
                allowsMultipleSelection: true
            ) { result in
                Task { await importFiles(result) }
            }
            .onChange(of: photoSelection) { _, item in
                guard let item else { return }
                Task { await importPhoto(item) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await refreshSharedCount() }
                }
            }
            .task { await refreshSharedCount() }
            .sheet(isPresented: $isShowingExport) {
                ExportView()
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .alert("New series", isPresented: $isNamingSeries) {
                TextField("series id", text: $newSeriesName)
                    .textInputAutocapitalization(.never)
                Button("Cancel", role: .cancel) { newSeriesName = "" }
                Button("Create") { createSeries() }
            } message: {
                Text("The id scopes the translation memory and the glossary, exactly like series_id on the server.")
            }
        }
    }

    // MARK: - Sections

    private var sharedSection: some View {
        Section {
            Button {
                Task { await drainShared() }
            } label: {
                Label(
                    "Process \(sharedCount) shared page\(sharedCount == 1 ? "" : "s")",
                    systemImage: "square.and.arrow.down"
                )
            }
        } header: {
            Text("From the Share Extension")
        }
    }

    private var seriesSection: some View {
        Section("Series") {
            if series.isEmpty {
                Text("Create a series, then import a page from Photos or Files.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(series) { item in
                NavigationLink {
                    SeriesView(series: item)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayTitle).font(.headline)
                            Text("\(item.images.count) page\(item.images.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if item.identifier == activeSeriesID {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.tint)
                                .accessibilityLabel("Active series")
                        }
                    }
                }
                .contextMenu {
                    Button {
                        activeSeriesID = item.identifier
                    } label: {
                        Label("Use for new imports", systemImage: "checkmark.circle")
                    }
                }
            }
            .onDelete(perform: deleteSeries)
        }
    }

    private var busyIndicator: some View {
        Group {
            if isBusy || translationHost.isWorking {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(busyLabel)
                        .font(.footnote)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.thinMaterial, in: Capsule())
                .padding(.bottom, 16)
            }
        }
    }

    private var busyLabel: String {
        if !processor.stage.rawValue.isEmpty { return processor.stage.rawValue }
        return translationHost.isWorking ? "Translating…" : "Working…"
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                isShowingSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                isShowingExport = true
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("Export")

            Menu {
                Button {
                    isPickingPhoto = true
                } label: {
                    Label("Import from Photos", systemImage: "photo")
                }
                Button {
                    isPickingFile = true
                } label: {
                    Label("Import from Files", systemImage: "folder")
                }
                Divider()
                Button {
                    isNamingSeries = true
                } label: {
                    Label("New series", systemImage: "plus")
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Import or add a series")
        }
    }

    // MARK: - Actions

    private func createSeries() {
        let identifier = newSeriesName.trimmingCharacters(in: .whitespacesAndNewlines)
        newSeriesName = ""
        guard !identifier.isEmpty else { return }
        context.insert(SeriesEntity(identifier: identifier, title: identifier))
        try? context.save()
        activeSeriesID = identifier
    }

    private func deleteSeries(_ offsets: IndexSet) {
        for index in offsets {
            let entity = series[index]
            for image in entity.images {
                ImageStore.remove(fileName: image.fileName)
            }
            context.delete(entity)
        }
        try? context.save()
    }

    private func refreshSharedCount() async {
        guard let inbox = AppGroup.inbox else {
            sharedCount = 0
            return
        }
        sharedCount = (try? inbox.pending().count) ?? 0
    }

    private func drainShared() async {
        guard let inbox = AppGroup.inbox else {
            message = "The App Group container is unavailable; reinstall the app."
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            for item in try inbox.pending() {
                guard let data = try? inbox.imageData(for: item), let image = UIImage(data: data) else {
                    // Unreadable page: drop it instead of blocking the queue.
                    try? inbox.remove(item)
                    continue
                }
                // The extension leaves the series empty so the page lands in
                // whichever series the app currently has active.
                let seriesID = item.seriesID.isEmpty ? activeSeriesID : item.seriesID
                _ = try await processor.process(
                    image: image,
                    seriesID: seriesID,
                    chapter: item.chapter,
                    page: item.page,
                    translator: translator
                )
                try? inbox.remove(item)
            }
            await refreshSharedCount()
            message = "Imported the shared pages."
        } catch {
            message = error.localizedDescription
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        defer { photoSelection = nil }
        do {
            guard
                let data = try await item.loadTransferable(type: Data.self),
                let image = UIImage(data: data)
            else {
                message = "That photo could not be read."
                return
            }
            await run(image: image, seriesID: activeSeriesID)
        } catch {
            message = error.localizedDescription
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) async {
        switch result {
        case let .success(urls):
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { continue }
                await run(image: image, seriesID: activeSeriesID)
            }
        case let .failure(error):
            message = error.localizedDescription
        }
    }

    private func run(image: UIImage, seriesID: String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let stored = try await processor.process(
                image: image,
                seriesID: seriesID,
                chapter: nil,
                page: nil,
                translator: translator
            )
            let lines = stored.orderedSegments.count
            message = "\(stored.caption): \(lines) line\(lines == 1 ? "" : "s")."
        } catch {
            message = error.localizedDescription
        }
    }

    private var translator: AppleTranslator {
        AppleTranslator(host: translationHost, target: Locale.Language(identifier: targetLanguageID))
    }
}
