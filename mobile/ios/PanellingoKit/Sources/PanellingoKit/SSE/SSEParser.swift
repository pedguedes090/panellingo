import Foundation

/// One `text/event-stream` frame: the event name, its data (possibly several
/// `data:` lines joined by newlines) and the optional `id:`.
public struct SSEFrame: Hashable, Sendable {
    public var event: String
    public var data: String
    public var id: String?

    public init(event: String = "message", data: String = "", id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Incremental parser for the server's `/v1/events` stream. Frames are separated
/// by a blank line; `:` lines are keepalives; a block with no `data:` line is not
/// an event. Same rules as `extension/lib/sse.js`, so both clients agree on what
/// a frame is.
public struct SSEParser: Sendable {
    private var buffer = ""

    public init() {}

    /// Characters held back because they are an incomplete frame.
    public var pendingCharacterCount: Int { buffer.count }

    public mutating func feed(_ chunk: String) -> [SSEFrame] {
        guard !chunk.isEmpty else { return [] }
        buffer += chunk
        return drain(final: false)
    }

    /// Flush the tail. A stream that ends without a trailing blank line still
    /// gets its last frame.
    public mutating func end() -> [SSEFrame] {
        drain(final: true)
    }

    private mutating func drain(final: Bool) -> [SSEFrame] {
        var frames: [SSEFrame] = []
        // Proxies may rewrite bare newlines as CRLF.
        buffer = buffer.replacingOccurrences(of: "\r\n", with: "\n")
        while let separator = buffer.range(of: "\n\n") {
            let block = String(buffer[buffer.startIndex..<separator.lowerBound])
            buffer = String(buffer[separator.upperBound...])
            if let frame = SSEParser.parseBlock(block) {
                frames.append(frame)
            }
        }
        if final {
            let block = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = ""
            if !block.isEmpty, let frame = SSEParser.parseBlock(block) {
                frames.append(frame)
            }
        }
        return frames
    }

    /// Parse one frame body. Returns nil when it carries no data, which is how a
    /// keepalive comment block or an id-only block is dropped.
    public static func parseBlock(_ block: String) -> SSEFrame? {
        var event = "message"
        var data = ""
        var identifier: String?
        var hasData = false

        for line in block.components(separatedBy: "\n") {
            if line.isEmpty || line.hasPrefix(":") { continue }
            if let value = fieldValue(line, name: "event") {
                event = value.isEmpty ? "message" : value
                continue
            }
            if let value = fieldValue(line, name: "data") {
                data = hasData ? data + "\n" + value : value
                hasData = true
                continue
            }
            if let value = fieldValue(line, name: "id") {
                identifier = value
            }
        }
        guard hasData else { return nil }
        return SSEFrame(event: event, data: data, id: identifier)
    }

    /// `data:` strips at most one leading space (per the SSE spec); the other
    /// fields strip all leading whitespace.
    private static func fieldValue(_ line: String, name: String) -> String? {
        guard line.hasPrefix(name) else { return nil }
        let remainder = line.dropFirst(name.count)
        guard remainder.hasPrefix(":") else { return nil }
        let raw = String(remainder.dropFirst())
        guard name == "data" else {
            return String(raw.drop(while: { $0 == " " || $0 == "\t" }))
        }
        return raw.hasPrefix(" ") ? String(raw.dropFirst()) : raw
    }
}

/// Payload of a `segment` event: a line edited by another client.
public struct SegmentEvent: Hashable, Sendable, Codable {
    public var segmentID: Int
    public var translation: String
    public var version: Int

    public init(segmentID: Int = 0, translation: String = "", version: Int = 1) {
        self.segmentID = segmentID
        self.translation = translation
        self.version = version
    }

    private enum CodingKeys: String, CodingKey {
        case segmentID = "segment_id"
        case translation
        case version
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        segmentID = try container.decodeIfPresent(Int.self, forKey: .segmentID) ?? 0
        translation = try container.decodeIfPresent(String.self, forKey: .translation) ?? ""
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
    }
}

/// Payload of a `translated` event: a page finished somewhere else.
public struct TranslatedEvent: Hashable, Sendable, Codable {
    public var seriesID: String
    public var imageHash: String
    public var segments: Int

    public init(seriesID: String = "", imageHash: String = "", segments: Int = 0) {
        self.seriesID = seriesID
        self.imageHash = imageHash
        self.segments = segments
    }

    private enum CodingKeys: String, CodingKey {
        case seriesID = "series_id"
        case imageHash = "image_hash"
        case segments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID) ?? ""
        imageHash = try container.decodeIfPresent(String.self, forKey: .imageHash) ?? ""
        segments = try container.decodeIfPresent(Int.self, forKey: .segments) ?? 0
    }
}

/// A frame decoded into something the UI can act on.
public enum ChannelEvent: Hashable, Sendable {
    case segment(SegmentEvent)
    case translated(TranslatedEvent)
    /// `ping`, the 20-second keepalive the event bus emits.
    case keepAlive
    /// An event this build does not know, kept so it can be logged rather than lost.
    case unknown(name: String, data: String)

    public static func decode(_ frame: SSEFrame) -> ChannelEvent {
        switch frame.event {
        case "segment":
            guard let event = decode(SegmentEvent.self, from: frame.data) else {
                return .unknown(name: frame.event, data: frame.data)
            }
            return .segment(event)
        case "translated":
            guard let event = decode(TranslatedEvent.self, from: frame.data) else {
                return .unknown(name: frame.event, data: frame.data)
            }
            return .translated(event)
        case "ping":
            return .keepAlive
        default:
            return .unknown(name: frame.event, data: frame.data)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: String) -> T? {
        guard let payload = data.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: payload)
    }
}
