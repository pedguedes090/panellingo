import Foundation
import PanellingoKit
import SwiftData

/// Server connection settings, read straight from `UserDefaults` so they match
/// the values `@AppStorage` writes in the settings screen.
enum ServerSettings {
    static var baseURLString: String {
        UserDefaults.standard.string(forKey: SettingsKey.serverURL) ?? SettingsKey.defaultServerURL
    }

    static var baseURL: URL? {
        URL(string: baseURLString)
    }

    static var client: PanellingoClient? {
        guard let baseURL, baseURL.scheme != nil else { return nil }
        return PanellingoClient(baseURL: baseURL)
    }

    static var editingUserName: String {
        UserDefaults.standard.string(forKey: SettingsKey.editingUserName) ?? ""
    }
}

/// Best-effort sync with the server. Local data stays the source of truth: a
/// pull only fills a cold memory, a push only forwards hand edits.
enum ServerSync {
    struct Report {
        var summary: String
        var inserted: Int = 0
        var skipped: Int = 0
    }

    /// Pull the server's segments for a series into the local memory. Existing
    /// rows win: a line already confirmed on the phone is not overwritten.
    @MainActor
    static func pullSegments(
        client: PanellingoClient,
        seriesID: String,
        context: ModelContext
    ) async throws -> Report {
        let remote = try await client.segments(seriesID: seriesID, limit: 5000)
        var inserted = 0
        var skipped = 0
        for segment in remote {
            let key = "\(segment.imageHash)#\(segment.ord)"
            var descriptor = FetchDescriptor<SegmentEntity>(
                predicate: #Predicate<SegmentEntity> { existing in existing.key == key }
            )
            descriptor.fetchLimit = 1
            if let existing = try context.fetch(descriptor).first {
                if existing.status == .draft, existing.translation != segment.translation {
                    existing.translation = segment.translation
                    existing.remoteVersion = segment.version
                    existing.updatedAt = Date()
                    inserted += 1
                } else {
                    skipped += 1
                }
                continue
            }
            let row = SegmentEntity(
                key: key,
                imageHash: segment.imageHash,
                seriesID: segment.seriesID,
                chapter: segment.chapter,
                page: segment.page,
                ord: segment.ord,
                box: segment.box,
                source: segment.source,
                translation: segment.translation,
                engine: segment.engine,
                writingDirection: segment.writingDirection,
                alignment: segment.alignment,
                textColor: segment.textColor,
                backgroundColor: segment.backgroundColor,
                status: segment.status,
                version: segment.version,
                remoteID: segment.id,
                remoteVersion: segment.version
            )
            context.insert(row)
            inserted += 1
        }
        try context.save()
        return Report(
            summary: "Pulled \(inserted) line\(inserted == 1 ? "" : "s") from the server.",
            inserted: inserted,
            skipped: skipped
        )
    }

    /// Pull the glossary. Terms are scoped by series on the server; an empty
    /// series id means "global plus this series".
    @MainActor
    static func pullTerms(
        client: PanellingoClient,
        seriesID: String,
        context: ModelContext
    ) async throws -> Report {
        let remote = try await client.terms(seriesID: seriesID)
        var inserted = 0
        for term in remote {
            let key = TermEntity.makeKey(seriesID: term.seriesID, sourceTerm: term.sourceTerm)
            var descriptor = FetchDescriptor<TermEntity>(
                predicate: #Predicate<TermEntity> { existing in existing.key == key }
            )
            descriptor.fetchLimit = 1
            if let existing = try context.fetch(descriptor).first {
                existing.targetTerm = term.targetTerm
                existing.pos = term.pos
                existing.notes = term.notes
                existing.aliasesRaw = term.aliases.joined(separator: "\n")
                existing.remoteID = term.id
            } else {
                let entity = TermEntity(
                    seriesID: term.seriesID,
                    sourceTerm: term.sourceTerm,
                    targetTerm: term.targetTerm,
                    pos: term.pos,
                    notes: term.notes,
                    aliases: term.aliases,
                    remoteID: term.id
                )
                context.insert(entity)
            }
            inserted += 1
        }
        try context.save()
        return Report(summary: "Pulled \(inserted) glossary term\(inserted == 1 ? "" : "s").", inserted: inserted)
    }

    /// Forward a confirmed local edit. A stale version keeps the local text and
    /// flags the row, mirroring the browser extension's 409 handling.
    static func push(segmentID: Int, translation: String, version: Int) async -> Result<Int, Error> {
        guard let client = ServerSettings.client else {
            return .failure(APIError.invalidBaseURL)
        }
        do {
            let updated = try await client.updateSegment(
                id: segmentID,
                translation: translation,
                version: version,
                editedBy: ServerSettings.editingUserName
            )
            return .success(updated.version)
        } catch {
            return .failure(error)
        }
    }
}
