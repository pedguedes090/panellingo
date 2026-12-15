import Foundation

public enum HTTPMethod: String, Hashable, Sendable {
    case get = "GET"
    case post = "POST"
    case patch = "PATCH"
    case delete = "DELETE"
}

public struct HTTPRequest: Hashable, Sendable {
    public var method: HTTPMethod
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: HTTPMethod, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Hashable, Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public var isSuccess: Bool { (200..<300).contains(status) }

    public var text: String { String(decoding: body, as: UTF8.self) }
}

/// Everything the API client needs from the network. Implemented by
/// ``URLSessionTransport`` in the app and by a stub in the tests.
public protocol PanellingoTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error>
}

/// Failure modes of the API layer, mapped from the server's own error body
/// (`{"detail": ..., "error": ...}` plus the HTTP status).
public enum APIError: Error, Hashable, Sendable {
    case invalidBaseURL
    case transport(String)
    case invalidResponse
    /// 409: the segment moved on since this copy was read.
    case conflict(detail: String)
    case notFound(detail: String)
    /// 502 with `error: engine`: the OCR/translate engine failed server-side.
    case engine(detail: String)
    case http(status: Int, code: String, detail: String)
    case decoding(path: String, message: String)

    public var isConflict: Bool {
        if case .conflict = self { return true }
        return false
    }
}

extension APIError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "The server address is not a valid URL."
        case let .transport(message):
            return "Network error: \(message)"
        case .invalidResponse:
            return "The server answered with something other than HTTP."
        case let .conflict(detail):
            return detail.isEmpty ? "This line was edited elsewhere." : detail
        case let .notFound(detail):
            return detail.isEmpty ? "Not found on the server." : detail
        case let .engine(detail):
            return detail.isEmpty ? "The translation engine failed." : detail
        case let .http(status, code, detail):
            let reason = detail.isEmpty ? code : detail
            return reason.isEmpty ? "Server returned \(status)." : "Server returned \(status): \(reason)"
        case let .decoding(path, message):
            return "Cannot read the answer to \(path): \(message)"
        }
    }
}

/// `URLSession`-backed transport. Streaming uses `bytes(for:)`; each line is
/// re-emitted with its newline so an SSE parser sees blank-line frame
/// separators, which is all the parser needs to reconstruct frames.
public struct URLSessionTransport: PanellingoTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let urlRequest = Self.urlRequest(from: request)
        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
            return HTTPResponse(status: http.statusCode, headers: Self.headers(of: http), body: data)
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    public func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        let urlRequest = Self.urlRequest(from: request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: urlRequest)
                    guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
                    guard (200..<300).contains(http.statusCode) else {
                        throw APIError.http(status: http.statusCode, code: "stream", detail: "")
                    }
                    for try await line in bytes.lines {
                        continuation.yield(Data((line + "\n").utf8))
                    }
                    continuation.finish()
                } catch let error as APIError {
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: APIError.transport(error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func urlRequest(from request: HTTPRequest) -> URLRequest {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        for (field, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }
        return urlRequest
    }

    private static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String, let text = value as? String else { continue }
            headers[name.lowercased()] = text
        }
        return headers
    }
}
