import XCTest
@testable import PanellingoKit

final class RegionPipelineTests: XCTestCase {
    /// Stands in for the SwiftData memory.
    private final class FakeMemory: TranslationMemoryProviding, @unchecked Sendable {
        private let hits: [String: MemoryHit]
        private(set) var lookups: [String] = []

        init(hits: [String: MemoryHit] = [:]) {
            self.hits = hits
        }

        func hit(for key: TranslationMemoryKey, seriesID: String) async throws -> MemoryHit? {
            lookups.append(key.value)
            return hits[key.value]
        }
    }

    /// Stands in for the Apple Translation framework.
    private final class FakeTranslator: Translator, @unchecked Sendable {
        private(set) var batches: [[String]] = []
        private let answer: ([String]) -> [String]

        init(answer: @escaping ([String]) -> [String] = { $0.map { "vi:\($0)" } }) {
            self.answer = answer
        }

        func translate(_ sources: [String], seriesID: String) async throws -> [String] {
            batches.append(sources)
            return answer(sources)
        }
    }

    private func region(_ source: String, x: Double = 0.1, direction: WritingDirection = .horizontal) -> DetectedRegion {
        DetectedRegion(
            source: source,
            box: NormalizedBox(x: x, y: 0.1, w: 0.2, h: 0.1),
            writingDirection: direction
        )
    }

    func testEveryLineIsTranslatedWhenTheMemoryIsCold() async throws {
        let translator = FakeTranslator()
        let pipeline = RegionPipeline(memory: FakeMemory(), translator: translator)
        let planned = try await pipeline.plan([region("こんにちは"), region("世界", x: 0.5)], seriesID: "s")

        XCTAssertEqual(planned.count, 2)
        XCTAssertEqual(planned.map(\.translation), ["vi:こんにちは", "vi:世界"])
        XCTAssertEqual(planned.map(\.origin), [.engine, .engine])
        XCTAssertEqual(planned.map(\.status), [.draft, .draft])
        XCTAssertEqual(translator.batches.count, 1, "one batch for the whole page")
    }

    func testAMemoryHitSkipsTheTranslator() async throws {
        let memory = FakeMemory(hits: [
            SourceNormalizer.normalize("こんにちは"): MemoryHit(translation: "Xin chào", status: .confirmed, version: 4)
        ])
        let translator = FakeTranslator()
        let pipeline = RegionPipeline(memory: memory, translator: translator)
        let planned = try await pipeline.plan([region("こんにちは")], seriesID: "s")

        XCTAssertEqual(planned.first?.translation, "Xin chào")
        XCTAssertEqual(planned.first?.origin, .memory)
        XCTAssertEqual(planned.first?.status, .confirmed)
        XCTAssertEqual(planned.first?.version, 4)
        XCTAssertEqual(translator.batches.count, 0)
    }

    func testOnlyTheMissesAreTranslatedAndTheOrderIsPreserved() async throws {
        let memory = FakeMemory(hits: [
            SourceNormalizer.normalize("b"): MemoryHit(translation: "B", status: .refined)
        ])
        let translator = FakeTranslator()
        let pipeline = RegionPipeline(memory: memory, translator: translator)
        let planned = try await pipeline.plan([region("a"), region("b"), region("c")], seriesID: "s")

        XCTAssertEqual(planned.map(\.translation), ["vi:a", "B", "vi:c"])
        XCTAssertEqual(planned.map(\.origin), [.engine, .memory, .engine])
        XCTAssertEqual(translator.batches.first, ["a", "c"])
    }

    func testDuplicateLinesInOnePageAreTranslatedOnce() async throws {
        let translator = FakeTranslator()
        let pipeline = RegionPipeline(memory: FakeMemory(), translator: translator)
        let planned = try await pipeline.plan(
            [region("ＨＥＬＬＯ"), region("hello", x: 0.5), region("hello", x: 0.7)],
            seriesID: "s"
        )

        XCTAssertEqual(translator.batches.count, 1)
        XCTAssertEqual(translator.batches[0].count, 1)
        XCTAssertEqual(planned.map(\.translation), ["vi:ＨＥＬＬＯ", "vi:ＨＥＬＬＯ", "vi:ＨＥＬＬＯ"])
        XCTAssertTrue(planned.allSatisfy { $0.translation == planned[0].translation })
    }

    func testDuplicateLookupsHappenOncePerKey() async throws {
        let memory = FakeMemory()
        let pipeline = RegionPipeline(memory: memory, translator: FakeTranslator())
        _ = try await pipeline.plan([region("a"), region("a")], seriesID: "s")
        XCTAssertEqual(memory.lookups, ["a"])
    }

    func testBlankRegionsAreKeptButNotTranslated() async throws {
        let translator = FakeTranslator()
        let pipeline = RegionPipeline(memory: FakeMemory(), translator: translator)
        let planned = try await pipeline.plan([region("  "), region("世界")], seriesID: "s")

        XCTAssertEqual(planned.count, 2)
        XCTAssertEqual(planned[0].translation, "")
        XCTAssertEqual(planned[0].origin, .empty)
        XCTAssertEqual(planned[1].translation, "vi:世界")
        XCTAssertEqual(translator.batches.first, ["世界"])
    }

    func testAnEmptyPageNeverCallsAnything() async throws {
        let memory = FakeMemory()
        let translator = FakeTranslator()
        let pipeline = RegionPipeline(memory: memory, translator: translator)
        let planned = try await pipeline.plan([], seriesID: "s")
        XCTAssertEqual(planned, [])
        XCTAssertEqual(memory.lookups, [])
        XCTAssertEqual(translator.batches.count, 0)
    }

    func testThePageKeepsItsGeometryAndDirection() async throws {
        let pipeline = RegionPipeline(memory: FakeMemory(), translator: FakeTranslator())
        let detected = DetectedRegion(
            source: "こんにちは",
            box: NormalizedBox(x: 0.4, y: 0.2, w: 0.1, h: 0.5, angle: 3),
            writingDirection: .vertical,
            alignment: .center,
            textColor: "#111111",
            backgroundColor: "#eeeeee"
        )
        let planned = try await pipeline.plan([detected], seriesID: "s")
        let result = try XCTUnwrap(planned.first)
        XCTAssertEqual(result.box, detected.box)
        XCTAssertEqual(result.writingDirection, .vertical)
        XCTAssertEqual(result.alignment, .center)
        XCTAssertEqual(result.textColor, "#111111")
        XCTAssertEqual(result.backgroundColor, "#eeeeee")
        XCTAssertEqual(result.source, detected.source)
    }

    func testAMisbehavingTranslatorIsAnErrorNotSilentCorruption() async throws {
        let translator = FakeTranslator(answer: { sources in Array(sources.dropLast()) })
        let pipeline = RegionPipeline(memory: FakeMemory(), translator: translator)
        do {
            _ = try await pipeline.plan([region("a"), region("b")], seriesID: "s")
            XCTFail("expected a count mismatch")
        } catch let error as PipelineError {
            guard case let .translationCountMismatch(expected, actual) = error else {
                return XCTFail("unexpected pipeline error: \(error)")
            }
            XCTAssertEqual(expected, 2)
            XCTAssertEqual(actual, 1)
        }
    }

    func testEngineNameIsRecordedFromThePipeline() {
        let pipeline = RegionPipeline(memory: FakeMemory(), translator: FakeTranslator(), translatorName: "apple-translation")
        XCTAssertEqual(pipeline.engineName, "apple-translation")
        XCTAssertEqual(RegionPipeline(memory: FakeMemory(), translator: FakeTranslator()).engineName, "apple-translation")
    }
}
