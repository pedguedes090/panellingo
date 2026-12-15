import XCTest
@testable import PanellingoKit

final class SSEParserTests: XCTestCase {
    func testParsesAFullFrame() {
        var parser = SSEParser()
        let frames = parser.feed("event: segment\ndata: {\"segment_id\": 1}\n\n")
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].event, "segment")
        XCTAssertEqual(frames[0].data, #"{"segment_id": 1}"#)
        XCTAssertNil(frames[0].id)
        XCTAssertEqual(parser.pendingCharacterCount, 0)
    }

    func testAFrameSplitAcrossChunksIsHeldUntilComplete() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed("event: seg"), [])
        XCTAssertEqual(parser.feed("ment\ndata: {\"tru"), [])
        XCTAssertEqual(parser.feed("e\"}\n\n").count, 1)
        XCTAssertEqual(parser.pendingCharacterCount, 0)
    }

    func testSeveralFramesInOneChunk() {
        var parser = SSEParser()
        let frames = parser.feed("event: ping\ndata: {}\n\nevent: ping\ndata: {}\n\n")
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.map(\.event), ["ping", "ping"])
    }

    func testKeepaliveCommentsAndIdOnlyBlocksAreDropped() {
        var parser = SSEParser()
        let frames = parser.feed(": keepalive\n\nid: 12\n\nevent: ping\ndata: {}\n\n")
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].event, "ping")
    }

    func testCRLFIsNormalised() {
        var parser = SSEParser()
        let frames = parser.feed("event: translated\r\ndata: {\"segments\": 3}\r\n\r\n")
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].event, "translated")
        XCTAssertEqual(frames[0].data, #"{"segments": 3}"#)
    }

    func testMultiLineDataIsJoinedWithNewlines() {
        var parser = SSEParser()
        let frames = parser.feed("data: line one\ndata: line two\n\n")
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].data, "line one\nline two")
        // Default event name per the spec.
        XCTAssertEqual(frames[0].event, "message")
    }

    func testOnlyOneLeadingSpaceIsStrippedFromData() {
        var parser = SSEParser()
        let frames = parser.feed("data:  padded\n\n")
        XCTAssertEqual(frames.first?.data, " padded")
    }

    func testIdFieldIsCaptured() {
        var parser = SSEParser()
        let frames = parser.feed("id: 42\nevent: segment\ndata: {}\n\n")
        XCTAssertEqual(frames.first?.id, "42")
    }

    func testEndFlushesATrailingFrameWithoutBlankLine() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed("event: ping\ndata: {}").count, 0)
        let tail = parser.end()
        XCTAssertEqual(tail.count, 1)
        XCTAssertEqual(tail[0].event, "ping")
        XCTAssertEqual(parser.pendingCharacterCount, 0)
    }

    func testEndOnAnEmptyBufferYieldsNothing() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed(""), [])
        XCTAssertEqual(parser.end(), [])
    }

    func testFeedingEmptyChunksIsANoOp() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed("event: ping\ndata: {}\n"), [])
        XCTAssertEqual(parser.feed("").count, 0)
        XCTAssertEqual(parser.end().count, 1)
    }

    func testSegmentEventDecodes() {
        let frame = SSEFrame(event: "segment", data: #"{"segment_id": 9, "translation": "Xin chào", "version": 4}"#)
        guard case let .segment(event) = ChannelEvent.decode(frame) else {
            return XCTFail("expected a segment event")
        }
        XCTAssertEqual(event.segmentID, 9)
        XCTAssertEqual(event.translation, "Xin chào")
        XCTAssertEqual(event.version, 4)
    }

    func testTranslatedEventDecodes() {
        let frame = SSEFrame(event: "translated", data: #"{"series_id": "s", "image_hash": "h", "segments": 12}"#)
        guard case let .translated(event) = ChannelEvent.decode(frame) else {
            return XCTFail("expected a translated event")
        }
        XCTAssertEqual(event.seriesID, "s")
        XCTAssertEqual(event.imageHash, "h")
        XCTAssertEqual(event.segments, 12)
    }

    func testPingAndUnknownEvents() {
        XCTAssertEqual(ChannelEvent.decode(SSEFrame(event: "ping", data: "{}")), .keepAlive)
        XCTAssertEqual(
            ChannelEvent.decode(SSEFrame(event: "future", data: "{}")),
            .unknown(name: "future", data: "{}")
        )
        // Malformed JSON in a known event must not crash the stream.
        XCTAssertEqual(
            ChannelEvent.decode(SSEFrame(event: "segment", data: "nope")),
            .unknown(name: "segment", data: "nope")
        )
    }
}
