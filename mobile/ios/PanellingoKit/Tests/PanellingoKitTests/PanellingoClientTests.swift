import XCTest
@testable import PanellingoKit

/// Records what the client asked for and answers with queued responses.
final class MockTransport: PanellingoTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [HTTPRequest] = []
    private var queued: [HTTPResponse]
    private let streamChunks: [Data]
    private let streamError: Error?

    init(responses: [HTTPResponse] = [], streamChunks: [Data] = [], streamError: Error? = nil) {
        self.queued = responses
        self.streamChunks = streamChunks
        self.streamError = streamError
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var lastRequest: HTTPRequest? { requests.last }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        recorded.append(request)
        let next = queued.isEmpty ? nil : queued.removeFirst()
        lock.unlock()
        guard let next else { throw APIError.transport("no response queued") }
        return next
    }

    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        lock.lock()
        recorded.append(request)
        lock.unlock()
        let chunks = streamChunks
        let error = streamError
        return AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            if let error {
                continuation.finish(throwing: error)
            } else {
                continuation.finish()
            }
        }
    }
}

final class PanellingoClientTests: XCTestCase {
    private let baseURL = URL(string: "http://127.0.0.1:8000")!

    private func client(_ transport: MockTransport) -> PanellingoClient {
        PanellingoClient(baseURL: baseURL, transport: transport)
    }

    // Body first and the status as a label: a defaulted leading parameter cannot
    // be skipped positionally, so `json(<body>)` would bind into `status: Int`.
    private func json(_ body: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["content-type": "application/json"], body: Data(body.utf8))
    }

    func testPingHitsTheHealthPath() async throws {
        let transport = MockTransport(responses: [
            json(#"{"ok": true, "version": "1.1.0", "engine": "lens", "post_edit": true, "subscribers": 0}"#)
        ])
        let ping = try await client(transport).ping()
        XCTAssertTrue(ping.ok)
        XCTAssertEqual(ping.engine, "lens")
        let request = try XCTUnwrap(transport.lastRequest)
        XCTAssertEqual(request.method, .get)
        XCTAssertEqual(request.url.absoluteString, "http://127.0.0.1:8000/v1/ping")
    }

    func testABaseURLWithATrailingSlashDoesNotDoubleTheSeparator() async throws {
        let transport = MockTransport(responses: [json(#"{"ok": true}"#)])
        let client = PanellingoClient(baseURL: URL(string: "http://127.0.0.1:8000/")!, transport: transport)
        _ = try await client.ping()
        XCTAssertEqual(transport.lastRequest?.url.absoluteString, "http://127.0.0.1:8000/v1/ping")
    }

    func testTranslatePostsTheBase64ImageAndScope() async throws {
        let transport = MockTransport(responses: [
            json(#"{"source": "a", "translation": "b", "engine": "lens", "cached": false, "image_width": 10, "image_height": 20, "regions": [], "timings_ms": {}}"#)
        ])
        let request = TranslateRequest(imageData: Data([1, 2, 3]), seriesID: "s", chapter: 2, page: 3, pad: 1.2)
        let response = try await client(transport).translate(request)
        XCTAssertEqual(response.imageWidth, 10)

        let sent = try XCTUnwrap(transport.lastRequest)
        XCTAssertEqual(sent.method, .post)
        XCTAssertEqual(sent.headers["Content-Type"], "application/json")
        let body = try XCTUnwrap(sent.body)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["image"] as? String, Data([1, 2, 3]).base64EncodedString())
        XCTAssertEqual(object["series_id"] as? String, "s")
        XCTAssertEqual(object["chapter"] as? Int, 2)
        XCTAssertEqual(object["pad"] as? Double, 1.2)
    }

    func testSegmentsSendsItsQuery() async throws {
        let transport = MockTransport(responses: [json(#"{"segments": []}"#)])
        _ = try await client(transport).segments(seriesID: "one-piece", chapter: 12, since: "2024-01-01", limit: 50)
        let url = try XCTUnwrap(transport.lastRequest?.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["series_id"], "one-piece")
        XCTAssertEqual(query["chapter"], "12")
        XCTAssertEqual(query["since"], "2024-01-01")
        XCTAssertEqual(query["limit"], "50")
        XCTAssertEqual(components.path, "/v1/segments")
    }

    func testUpdateSegmentSendsAPatchAndReturnsTheNewVersion() async throws {
        let transport = MockTransport(responses: [
            json(#"{"segment": {"id": 4, "translation": "mới", "version": 3, "status": "confirmed"}}"#)
        ])
        let segment = try await client(transport).updateSegment(id: 4, translation: "mới", version: 2, editedBy: "phone")
        XCTAssertEqual(segment.version, 3)
        XCTAssertEqual(segment.status, .confirmed)
        let sent = try XCTUnwrap(transport.lastRequest)
        XCTAssertEqual(sent.method, .patch)
        XCTAssertEqual(sent.url.path, "/v1/segments/4")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(sent.body)) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 2)
        XCTAssertEqual(object["edited_by"] as? String, "phone")
    }

    func testConflictIsSurfacedNotSwallowed() async throws {
        let transport = MockTransport(responses: [
            json(#"{"detail": "segment 4 is at version 3, not 2", "error": "conflict"}"#, status: 409)
        ])
        do {
            _ = try await client(transport).updateSegment(id: 4, translation: "x", version: 2)
            XCTFail("expected a conflict")
        } catch let error as APIError {
            XCTAssertTrue(error.isConflict)
            XCTAssertEqual(error.errorDescription, "segment 4 is at version 3, not 2")
        }
    }

    func testNotFoundAndEngineFailuresAreDistinguished() async throws {
        let missing = MockTransport(responses: [json(#"{"detail": "segment 9 not found", "error": "not_found"}"#, status: 404)])
        do {
            _ = try await client(missing).segment(id: 9)
            XCTFail("expected not found")
        } catch let error as APIError {
            guard case .notFound = error else { return XCTFail("wrong error: \(error)") }
        }

        let engine = MockTransport(responses: [json(#"{"detail": "lens timed out", "error": "engine"}"#, status: 502)])
        do {
            _ = try await client(engine).translate(TranslateRequest(imageBase64: "AA=="))
            XCTFail("expected an engine failure")
        } catch let error as APIError {
            guard case let .engine(detail) = error else { return XCTFail("wrong error: \(error)") }
            XCTAssertEqual(detail, "lens timed out")
        }
    }

    func testValidationErrorsWithAnArrayDetailStillProduceAMessage() async throws {
        let transport = MockTransport(responses: [
            json(#"{"detail": [{"msg": "pad must be <= 3"}, {"msg": "image must be valid base64"}]}"#, status: 422)
        ])
        do {
            _ = try await client(transport).translate(TranslateRequest(imageBase64: "!!"))
            XCTFail("expected a failure")
        } catch let error as APIError {
            guard case let .http(status, _, detail) = error else { return XCTFail("wrong error: \(error)") }
            XCTAssertEqual(status, 422)
            XCTAssertEqual(detail, "pad must be <= 3; image must be valid base64")
        }
    }

    func testANonJSONErrorBodyDoesNotCrashTheMapping() async throws {
        let transport = MockTransport(responses: [
            HTTPResponse(status: 500, body: Data("<html>oops</html>".utf8))
        ])
        do {
            _ = try await client(transport).ping()
            XCTFail("expected a failure")
        } catch let error as APIError {
            guard case let .http(status, _, detail) = error else { return XCTFail("wrong error: \(error)") }
            XCTAssertEqual(status, 500)
            XCTAssertEqual(detail, "")
        }
    }

    func testUndecodableBodyBecomesADecodingError() async throws {
        let transport = MockTransport(responses: [json("not json at all", status: 200)])
        do {
            _ = try await client(transport).ping()
            XCTFail("expected a decoding error")
        } catch let error as APIError {
            guard case let .decoding(path, _) = error else { return XCTFail("wrong error: \(error)") }
            XCTAssertEqual(path, "v1/ping")
        }
    }

    func testExportReturnsTheServerRenderedBody() async throws {
        let body = "{\"id\": 1, \"source_raw\": \"a\"}\n"
        let transport = MockTransport(responses: [
            HTTPResponse(status: 200, headers: ["content-type": "application/x-ndjson"], body: Data(body.utf8))
        ])
        let text = try await client(transport).export(format: .jsonl, seriesID: "s", status: .confirmed)
        XCTAssertEqual(text, body)
        let url = try XCTUnwrap(transport.lastRequest?.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["format"], "jsonl")
        XCTAssertEqual(query["series_id"], "s")
        XCTAssertEqual(query["status"], "confirmed")
    }

    func testTermsAndSettingsAndSeriesRoundTrip() async throws {
        let transport = MockTransport(responses: [
            json(#"{"terms": [{"id": 1, "source_term": "海賊", "target_term": "hải tặc"}]}"#),
            json(#"{"ok": true, "id": 7}"#),
            json(#"{"ok": true}"#),
            json(#"{"series": [{"id": "s", "title": "S"}]}"#),
            json(#"{"segments": 4}"#)
        ])
        let api = client(transport)
        let terms = try await api.terms(seriesID: "s")
        XCTAssertEqual(terms.first?.targetTerm, "hải tặc")

        let createdID = try await api.addTerm(TermRequest(sourceTerm: "海賊", targetTerm: "hải tặc"))
        XCTAssertEqual(createdID, 7)

        let deleted = try await api.deleteTerm(id: 7)
        XCTAssertTrue(deleted)

        let series = try await api.series()
        XCTAssertEqual(series.first?.title, "S")

        let stats = try await api.stats()
        XCTAssertEqual(stats["segments"]?.intValue, 4)

        XCTAssertEqual(transport.requests[2].method, .delete)
        XCTAssertEqual(transport.requests[2].url.path, "/v1/terms/7")
    }

    func testEventsYieldsFramesFromTheStream() async throws {
        let transport = MockTransport(streamChunks: [
            Data("event: ping\ndata: {}\n\n".utf8),
            Data("event: segment\ndata: {\"segment_id\": 3, \"translation\": \"x\", \"version\": 2}\n\n".utf8)
        ])
        var events: [ChannelEvent] = []
        for try await frame in client(transport).events() {
            events.append(ChannelEvent.decode(frame))
        }
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0], .keepAlive)
        guard case let .segment(segment) = events[1] else { return XCTFail("expected a segment event") }
        XCTAssertEqual(segment.segmentID, 3)
        XCTAssertEqual(transport.lastRequest?.url.path, "/v1/events")
    }

    func testEventsPropagatesTransportErrors() async throws {
        let transport = MockTransport(streamError: APIError.transport("connection reset"))
        do {
            for try await _ in client(transport).events() {}
            XCTFail("expected a transport error")
        } catch let error as APIError {
            guard case let .transport(message) = error else { return XCTFail("wrong error: \(error)") }
            XCTAssertEqual(message, "connection reset")
        }
    }

    func testABaseURLWithAPathPrefixIsPreserved() async throws {
        let transport = MockTransport(responses: [json(#"{"ok": true}"#)])
        let client = PanellingoClient(
            baseURL: URL(string: "https://example.com/panellingo")!,
            transport: transport
        )
        _ = try await client.ping()
        XCTAssertEqual(transport.lastRequest?.url.absoluteString, "https://example.com/panellingo/v1/ping")
    }
}
