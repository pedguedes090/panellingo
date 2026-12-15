import Foundation

/// Thin, typed wrapper over the Panellingo HTTP API. Every path, query parameter
/// and payload here has a counterpart in
/// `server/src/panellingo/modules/translation/api/routes.py`.
public struct PanellingoClient: Sendable {
    public let baseURL: URL
    private let transport: any PanellingoTransport
    private let timeout: TimeInterval

    public init(
        baseURL: URL,
        transport: any PanellingoTransport = URLSessionTransport(),
        timeout: TimeInterval = 60
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.timeout = timeout
    }

    /// `GET /v1/ping`.
    public func ping() async throws -> PingResponse {
        try await get("v1/ping")
    }

    /// `POST /v1/translate`.
    public func translate(_ request: TranslateRequest) async throws -> TranslateResponse {
        try await send(method: .post, path: "v1/translate", body: JSONEncoder.panellingo.encode(request))
    }

    /// `GET /v1/segments`.
    public func segments(
        seriesID: String? = nil,
        chapter: Int? = nil,
        since: String? = nil,
        limit: Int = 1000
    ) async throws -> [StoredSegment] {
        var query: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let seriesID { query.append(URLQueryItem(name: "series_id", value: seriesID)) }
        if let chapter { query.append(URLQueryItem(name: "chapter", value: String(chapter))) }
        if let since { query.append(URLQueryItem(name: "since", value: since)) }
        return try await get("v1/segments", query: query, as: SegmentsEnvelope.self).segments
    }

    /// `GET /v1/segments/{id}`.
    public func segment(id: Int) async throws -> StoredSegment {
        try await get("v1/segments/\(id)", as: SegmentEnvelope.self).segment
    }

    /// `GET /v1/segments/{id}/history`.
    public func history(segmentID: Int) async throws -> [SegmentHistoryEntry] {
        try await get("v1/segments/\(segmentID)/history", as: HistoryEnvelope.self).history
    }

    /// `PATCH /v1/segments/{id}`. Throws ``APIError/conflict(detail:)`` when the
    /// copy the caller edited is stale.
    public func updateSegment(
        id: Int,
        translation: String,
        version: Int,
        editedBy: String = ""
    ) async throws -> StoredSegment {
        let body = SegmentUpdateRequest(translation: translation, version: version, editedBy: editedBy)
        return try await send(
            method: .patch,
            path: "v1/segments/\(id)",
            body: JSONEncoder.panellingo.encode(body),
            as: SegmentEnvelope.self
        ).segment
    }

    /// `POST /v1/refine`: re-run the post-edit over one series.
    public func refine(seriesID: String, chapter: Int? = nil, force: Bool = false) async throws -> RefineOutcome {
        let body = RefineRequest(seriesID: seriesID, chapter: chapter, force: force)
        return try await send(
            method: .post,
            path: "v1/refine",
            body: JSONEncoder.panellingo.encode(body),
            as: RefineOutcome.self
        )
    }

    /// `GET /v1/terms`. A nil `seriesID` returns every series plus the globals.
    public func terms(seriesID: String? = nil) async throws -> [TermRecord] {
        var query: [URLQueryItem] = []
        if let seriesID { query.append(URLQueryItem(name: "series_id", value: seriesID)) }
        return try await get("v1/terms", query: query, as: TermsEnvelope.self).terms
    }

    /// `POST /v1/terms`, returns the term id.
    @discardableResult
    public func addTerm(_ term: TermRequest) async throws -> Int {
        try await send(
            method: .post,
            path: "v1/terms",
            body: JSONEncoder.panellingo.encode(term),
            as: TermCreatedResponse.self
        ).id
    }

    /// `DELETE /v1/terms/{id}`.
    public func deleteTerm(id: Int) async throws -> Bool {
        struct DeleteAnswer: Decodable { var ok: Bool }
        return try await send(method: .delete, path: "v1/terms/\(id)", as: DeleteAnswer.self).ok
    }

    /// `GET /v1/settings`.
    public func settings(userID: String = "", seriesID: String = "") async throws -> SettingsEnvelope {
        let query = [
            URLQueryItem(name: "user_id", value: userID),
            URLQueryItem(name: "series_id", value: seriesID)
        ]
        return try await get("v1/settings", query: query, as: SettingsEnvelope.self)
    }

    /// `POST /v1/settings`.
    public func setSettings(_ request: SettingsRequest) async throws -> AckResponse {
        try await send(
            method: .post,
            path: "v1/settings",
            body: JSONEncoder.panellingo.encode(request),
            as: AckResponse.self
        )
    }

    /// `GET /v1/series`.
    public func series() async throws -> [SeriesRecord] {
        try await get("v1/series", as: SeriesEnvelope.self).series
    }

    /// `POST /v1/series`.
    public func upsertSeries(_ request: SeriesRequest) async throws -> SeriesRecord {
        struct UpsertAnswer: Decodable { var series: SeriesRecord? }
        let answer = try await send(
            method: .post,
            path: "v1/series",
            body: JSONEncoder.panellingo.encode(request),
            as: UpsertAnswer.self
        )
        return answer.series ?? SeriesRecord(id: request.id, title: request.title, site: request.site)
    }

    /// `GET /v1/stats`.
    public func stats() async throws -> JSONValue {
        try await get("v1/stats", as: JSONValue.self)
    }

    /// `GET /v1/export`. The body comes back exactly as the server renders it:
    /// newline-terminated JSONL, or indented COCO JSON.
    public func export(format: ExportFormat, seriesID: String? = nil, status: RegionStatus? = nil) async throws -> String {
        var query: [URLQueryItem] = [URLQueryItem(name: "format", value: format.rawValue)]
        if let seriesID { query.append(URLQueryItem(name: "series_id", value: seriesID)) }
        if let status { query.append(URLQueryItem(name: "status", value: status.rawValue)) }
        let request = try makeRequest(method: .get, path: "v1/export", query: query)
        let response = try await transport.send(request)
        try Self.check(response, path: "v1/export")
        return response.text
    }

    /// `GET /v1/events`: the server-sent event stream, already split into frames.
    public func events() -> AsyncThrowingStream<SSEFrame, Error> {
        let transport = self.transport
        let request: HTTPRequest
        do {
            request = try makeRequest(method: .get, path: "v1/events")
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                var parser = SSEParser()
                do {
                    for try await chunk in transport.stream(request) {
                        for frame in parser.feed(String(decoding: chunk, as: UTF8.self)) {
                            continuation.yield(frame)
                        }
                    }
                    for frame in parser.end() {
                        continuation.yield(frame)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Plumbing

    private func get<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        as type: T.Type = T.self
    ) async throws -> T {
        try await send(method: .get, path: path, query: query, as: type)
    }

    private func send<T: Decodable>(
        method: HTTPMethod,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        as type: T.Type = T.self
    ) async throws -> T {
        let request = try makeRequest(method: method, path: path, query: query, body: body)
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        try Self.check(response, path: path)
        do {
            return try JSONDecoder.panellingo.decode(T.self, from: response.body)
        } catch {
            throw APIError.decoding(path: path, message: error.localizedDescription)
        }
    }

    private func makeRequest(
        method: HTTPMethod,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) throws -> HTTPRequest {
        let base = baseURL.absoluteString.hasSuffix("/")
            ? String(baseURL.absoluteString.dropLast())
            : baseURL.absoluteString
        let suffix = path.hasPrefix("/") ? path : "/" + path
        guard var components = URLComponents(string: base + suffix) else {
            throw APIError.invalidBaseURL
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.invalidBaseURL }

        var headers: [String: String] = ["Accept": "application/json"]
        if body != nil {
            headers["Content-Type"] = "application/json"
        }
        return HTTPRequest(method: method, url: url, headers: headers, body: body)
    }

    private static func check(_ response: HTTPResponse, path: String) throws {
        guard response.isSuccess else {
            throw error(for: response)
        }
    }

    static func error(for response: HTTPResponse) -> APIError {
        let body = try? JSONDecoder.panellingo.decode(ErrorBody.self, from: response.body)
        let detail = body?.message ?? ""
        let code = body?.error ?? ""
        switch response.status {
        case 409:
            return .conflict(detail: detail)
        case 404:
            return .notFound(detail: detail)
        case 502 where code == "engine":
            return .engine(detail: detail)
        default:
            return .http(status: response.status, code: code, detail: detail)
        }
    }

    /// FastAPI answers `{"detail": "..."}` for domain errors and
    /// `{"detail": [{"msg": ...}]}` for validation failures.
    private struct ErrorBody: Decodable {
        var error: String?
        var detail: JSONValue?

        var message: String {
            guard let detail else { return "" }
            if let text = detail.stringValue { return text }
            if let items = detail.arrayValue {
                let messages = items.compactMap { $0["msg"]?.stringValue }
                if !messages.isEmpty { return messages.joined(separator: "; ") }
            }
            if case let .object(fields) = detail, let text = fields["detail"]?.stringValue { return text }
            return ""
        }
    }
}

extension JSONEncoder {
    /// Deterministic, snake_case-free encoder: every model declares its own
    /// coding keys, so keys must not be remapped here.
    static var panellingo: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }
}

extension JSONDecoder {
    static var panellingo: JSONDecoder {
        JSONDecoder()
    }
}
