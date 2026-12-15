import Foundation
import PanellingoKit
import SwiftUI
import Translation

/// Bridges the app's batch translation to Apple's on-device models.
///
/// `TranslationSession` is handed to a SwiftUI view by `.translationTask`, so it
/// cannot be created on demand: this object queues batches and runs them when the
/// session arrives. Every batch is one `translations(from:)` call, which is what
/// `docs/MOBILE.md` asks for (translate only the misses, in one go).
@MainActor
final class TranslationHost: ObservableObject {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct Batch {
        let sources: [String]
        let continuation: CheckedContinuation<[String], Error>
    }

    @Published private(set) var configuration: TranslationSession.Configuration?
    @Published private(set) var isWorking = false

    private var queue: [Batch] = []

    func translate(_ sources: [String], target: Locale.Language) async throws -> [String] {
        guard !sources.isEmpty else { return [] }
        return try await withCheckedThrowingContinuation { continuation in
            queue.append(Batch(sources: sources, continuation: continuation))
            isWorking = true

            var next = configuration ?? TranslationSession.Configuration(source: nil, target: target)
            next.source = nil
            next.target = target
            // A new batch on the same languages has to invalidate the session,
            // otherwise `.translationTask` keeps the finished one.
            next.invalidate()
            configuration = next
        }
    }

    /// Called from `.translationTask`; drains every queued batch with one session.
    func run(session: TranslationSession) async {
        guard !queue.isEmpty else { return }
        let batches = queue
        queue.removeAll()

        do {
            // Downloads the language pair on first use; a user cancels here.
            try await session.prepareTranslation()
        } catch is CancellationError {
            queue.insert(contentsOf: batches, at: 0)
            isWorking = false
            return
        } catch {
            // A failed download still lets the translation attempt produce a
            // clearer error than a silent no-op.
        }

        for batch in batches {
            do {
                let requests = batch.sources.enumerated().map { index, source in
                    TranslationSession.Request(sourceText: source, clientIdentifier: String(index))
                }
                let responses = try await session.translations(from: requests)
                var byIdentifier: [String: String] = [:]
                for response in responses {
                    guard let identifier = response.clientIdentifier else { continue }
                    byIdentifier[identifier] = response.targetText
                }
                let translated = batch.sources.enumerated().map { index, source -> String in
                    if let text = byIdentifier[String(index)], !text.isEmpty { return text }
                    if index < responses.count, !responses[index].targetText.isEmpty {
                        return responses[index].targetText
                    }
                    return source
                }
                batch.continuation.resume(returning: translated)
            } catch {
                batch.continuation.resume(throwing: Failure(message: error.localizedDescription))
            }
        }
        isWorking = false
    }
}

/// `Translator` on top of the on-device models.
struct AppleTranslator: Translator {
    let host: TranslationHost
    let target: Locale.Language

    func translate(_ sources: [String], seriesID: String) async throws -> [String] {
        try await host.translate(sources, target: target)
    }
}
