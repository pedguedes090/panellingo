package com.pedguedes.panellingo.core.sse

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SseParserTest {
    private val translateFrame = "event: translated\ndata: {\"segment_id\": 4}\n\n"

    @Test
    fun `one frame in one chunk`() {
        val events = SseParser().feed(translateFrame)

        assertEquals(1, events.size)
        assertEquals("translated", events[0].event)
        assertEquals("{\"segment_id\": 4}", events[0].data)
        assertTrue(!events[0].isKeepalive)
    }

    @Test
    fun `frames split mid-line across chunks`() {
        val parser = SseParser()
        val collected = ArrayList<SseEvent>()
        collected += parser.feed("eve")
        collected += parser.feed("nt: segment\nda")
        collected += parser.feed("ta: {\"version\": 2}")
        collected += parser.feed("\n")
        collected += parser.feed("\n")

        assertEquals(1, collected.size)
        assertEquals("segment", collected[0].event)
        assertEquals("{\"version\": 2}", collected[0].data)
    }

    @Test
    fun `crlf split between carriage return and line feed`() {
        val parser = SseParser()
        val collected = ArrayList<SseEvent>()
        collected += parser.feed("event: ping\r")
        collected += parser.feed("\ndata: {}\r")
        collected += parser.feed("\n\r\n")

        assertEquals(1, collected.size)
        assertEquals("ping", collected[0].event)
        assertTrue(collected[0].isKeepalive)
    }

    @Test
    fun `cr-only line endings work`() {
        val events = SseParser().feed("event: ping\rdata: {}\r\r")
        assertEquals(1, events.size)
        assertEquals("ping", events[0].event)
    }

    @Test
    fun `several frames in one chunk keep their order`() {
        val events = SseParser().feed(translateFrame + "event: ping\ndata: {}\n\n" + translateFrame)

        assertEquals(3, events.size)
        assertEquals(listOf("translated", "ping", "translated"), events.map { it.event })
    }

    @Test
    fun `multi-line data is joined with newlines`() {
        val events = SseParser().feed("event: segment\ndata: first\ndata: second\n\n")

        assertEquals(1, events.size)
        assertEquals("first\nsecond", events[0].data)
    }

    @Test
    fun `comments and unknown fields are ignored`() {
        val events = SseParser().feed(": keepalive\nevent: ping\nfoo: bar\ndata: {}\n\n")

        assertEquals(1, events.size)
        assertEquals("ping", events[0].event)
        assertEquals("{}", events[0].data)
    }

    @Test
    fun `default event name is message and id plus retry are captured`() {
        val events = SseParser().feed("id: 42\nretry: 1500\ndata: hello\n\n")

        assertEquals(1, events.size)
        assertEquals("message", events[0].event)
        assertEquals("42", events[0].id)
        assertEquals(1500L, events[0].retry)
    }

    @Test
    fun `id survives a dispatch and a block without data dispatches nothing`() {
        val parser = SseParser()
        parser.feed("id: 7\ndata: a\n\n")
        parser.feed("event: lonely\n\n")
        val events = parser.feed("data: b\n\n")

        assertEquals(1, events.size)
        assertEquals("b", events[0].data)
        assertEquals("7", events[0].id)
        assertEquals("7", parser.lastId)
    }

    @Test
    fun `leading space after the colon is stripped, additional spaces are not`() {
        val events = SseParser().feed("data:  two spaces\n\n")
        assertEquals(" two spaces", events[0].data)
    }

    @Test
    fun `unterminated trailing frame is flushed by finish`() {
        val parser = SseParser()
        parser.feed("event: ping\ndata: {}")
        assertTrue(parser.feed("").isEmpty())

        val events = parser.finish()
        assertEquals(1, events.size)
        assertEquals("ping", events[0].event)
        assertNull(parser.lastId)
    }

    @Test
    fun `reset drops buffered state`() {
        val parser = SseParser()
        parser.feed("event: ping\ndata: {}\n")
        parser.reset()

        val events = parser.feed("data: fresh\n\n")
        assertEquals(1, events.size)
        assertEquals("fresh", events[0].data)
        assertEquals("message", events[0].event)
    }

    @Test
    fun `server keepalive shape parses as a ping`() {
        // Exactly what EventBus.format produces for a keepalive.
        val events = SseParser().feed("event: ping\ndata: {}\n\n")
        assertTrue(events.single().isKeepalive)
    }
}
