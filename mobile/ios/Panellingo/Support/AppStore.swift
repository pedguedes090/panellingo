import SwiftData

/// The local translation memory's store. The schema mirrors the server's v2
/// tables (series -> images -> segments, plus terms); boxes and text only, since
/// page images live on disk.
enum AppStore {
    static let schema = Schema([
        SeriesEntity.self,
        ComicImageEntity.self,
        SegmentEntity.self,
        TermEntity.self
    ])

    static let container: ModelContainer = {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Panellingo cannot open its translation memory: \(error)")
        }
    }()
}
