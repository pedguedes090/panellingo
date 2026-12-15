package com.pedguedes.panellingo.core.tm

import com.pedguedes.panellingo.core.model.DEFAULT_SERIES
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TmKeyTest {
    @Test
    fun `normalisation mirrors the server`() {
        assertEquals("hello", TmKey.normalize("  HeLLo  "))
        // NFKC folds full-width forms, which is how the server compares Japanese input.
        assertEquals("abc123", TmKey.normalize("\uFF41\uFF42\uFF43\uFF11\uFF12\uFF13"))
        assertEquals("はじめまして", TmKey.normalize("  はじめまして "))
        assertEquals("", TmKey.normalize("   "))
    }

    @Test
    fun `key derivation falls back to the default series`() {
        val key = TmKey.of(null, " Hello ")
        assertEquals(DEFAULT_SERIES, key.seriesId)
        assertEquals("hello", key.sourceNorm)

        assertEquals("series-a", TmKey.of("series-a", "Hello").seriesId)
        assertEquals(DEFAULT_SERIES, TmKey.of("   ", "Hello").seriesId)
    }

    @Test
    fun `keys round-trip through their string form`() {
        val key = TmKey.of("series-a", "Hello there")
        val parsed = TmKey.parse(key.toString())
        assertEquals(key, parsed)
        assertEquals("series-a", parsed.seriesId)
        assertEquals("hello there", parsed.sourceNorm)
    }

    @Test
    fun `two spellings of the same line share a key`() {
        assertEquals(TmKey.of("s", "ＨＥＬＬＯ"), TmKey.of("s", "hello"))
    }

    @Test(expected = IllegalArgumentException::class)
    fun `parsing a non-key fails`() {
        TmKey.parse("no-separator")
    }

    @Test
    fun `lookup prefers the same series then confirmed then newest`() {
        val series = "series-a"
        val candidates = listOf(
            Segment(id = 1, seriesId = "other", source = "hello", translation = "xin chào", updatedAt = "2024-01-01"),
            Segment(
                id = 2,
                seriesId = series,
                source = "hello",
                translation = "chào",
                updatedAt = "2024-01-02",
            ),
            Segment(
                id = 3,
                seriesId = series,
                source = "hello",
                translation = "chào bạn",
                status = SegmentStatus.CONFIRMED,
                updatedAt = "2023-12-31",
            ),
        )

        assertEquals(3L, TmLookup.pickBest(series, TmKey.normalize("hello"), candidates)?.id)
    }

    @Test
    fun `lookup skips empty translations and blank sources`() {
        val candidates = listOf(
            Segment(id = 1, seriesId = "s", source = "hello", translation = "  "),
            Segment(id = 2, seriesId = "s", source = "hello", translation = "chào"),
        )
        assertEquals(2L, TmLookup.pickBest("s", "hello", candidates)?.id)
        assertNull(TmLookup.pickBest("s", "", candidates))
        assertNull(TmLookup.pickBest("s", "missing", candidates))
    }

    @Test
    fun `newest wins when series and status tie`() {
        val candidates = listOf(
            Segment(id = 1, seriesId = "s", source = "x", translation = "a", updatedAt = "2024-01-01"),
            Segment(id = 2, seriesId = "s", source = "x", translation = "b", updatedAt = "2024-05-01"),
        )
        assertEquals(2L, TmLookup.pickBest("s", "x", candidates)?.id)
    }

    @Test
    fun `index groups rows by series and normalised source`() {
        val index = TmLookup.indexByKey(
            listOf(
                Segment(id = 1, seriesId = "s", source = "Hello", translation = "a"),
                Segment(id = 2, seriesId = "s", source = "hello", translation = "b"),
                Segment(id = 3, seriesId = "t", source = "hello", translation = "c"),
            ),
        )
        assertEquals(2, index[TmKey.of("s", "hello")]?.size)
        assertEquals(1, index[TmKey.of("t", "hello")]?.size)
        assertTrue(index.keys.contains(TmKey.of("s", "HELLO")))
    }
}
