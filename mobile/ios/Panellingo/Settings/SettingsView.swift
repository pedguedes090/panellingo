import PanellingoKit
import SwiftData
import SwiftUI

/// Local preferences plus the optional server link (health check, glossary and
/// segment pull). Everything here is best-effort: the app works with no server.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @AppStorage(SettingsKey.seriesID) private var activeSeriesID = SettingsKey.defaultSeriesID
    @AppStorage(SettingsKey.targetLanguage) private var targetLanguageID = SettingsKey.defaultTargetLanguage
    @AppStorage(SettingsKey.serverURL) private var serverURLString = SettingsKey.defaultServerURL
    @AppStorage(SettingsKey.editingUserName) private var editingUserName = ""

    @State private var isWorking = false
    @State private var status: String?

    private var targetLanguage: Binding<TargetLanguage> {
        Binding(
            get: { TargetLanguage(rawValue: targetLanguageID) ?? .vietnamese },
            set: { targetLanguageID = $0.rawValue }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Translation") {
                    Picker("Target language", selection: targetLanguage) {
                        ForEach(TargetLanguage.allCases) { language in
                            Text(language.label).tag(language)
                        }
                    }
                    Text("Translation runs on device. The first use of a new language downloads its model.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Library") {
                    TextField("Active series id", text: $activeSeriesID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Your name, for edited_by", text: $editingUserName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Server (optional)") {
                    TextField("Base URL", text: $serverURLString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Button {
                        Task { await ping() }
                    } label: {
                        Label("Test connection", systemImage: "antenna.radiowaves.left.and.right")
                    }

                    Button {
                        Task { await pullTerms() }
                    } label: {
                        Label("Pull the glossary", systemImage: "character.book.closed")
                    }

                    Button {
                        Task { await pullSegments() }
                    } label: {
                        Label("Pull translated lines", systemImage: "arrow.down.circle")
                    }
                }

                if let status {
                    Section {
                        Text(status).font(.footnote)
                    }
                }

                Section("About") {
                    LabeledContent("Bundle", value: "com.pedguedes.panellingo")
                    LabeledContent("Translation memory", value: "on device")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .overlay {
                if isWorking {
                    ProgressView().controlSize(.large)
                }
            }
        }
    }

    private var client: PanellingoClient? {
        guard let url = URL(string: serverURLString), url.scheme != nil else { return nil }
        return PanellingoClient(baseURL: url)
    }

    private func ping() async {
        guard let client else {
            status = "That is not a valid server URL."
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await client.ping()
            status = "Server \(response.version) · engine \(response.engine) · post-edit \(response.postEdit ? "on" : "off")"
        } catch {
            status = error.localizedDescription
        }
    }

    private func pullTerms() async {
        guard let client else {
            status = "That is not a valid server URL."
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let report = try await ServerSync.pullTerms(
                client: client,
                seriesID: activeSeriesID,
                context: context
            )
            status = report.summary
        } catch {
            status = error.localizedDescription
        }
    }

    private func pullSegments() async {
        guard let client else {
            status = "That is not a valid server URL."
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let report = try await ServerSync.pullSegments(
                client: client,
                seriesID: activeSeriesID,
                context: context
            )
            status = "Synchronised. \(report.summary) \(report.skipped) already known."
        } catch {
            status = error.localizedDescription
        }
    }
}
