package com.pedguedes.panellingo.core.export

import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.WritingDirection
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class JsonlExporterTest {
    private val parser = Json { ignoreUnknownKeys = true; isLenient = true }

    private fun sample() = Segment(
        id = 7,
        remoteId = 7,
        imageHash = "abc123",
        seriesId = "series-a",
        chapter = 3,
        page = 12,
        ord = 4,
        box = Box(x = 0.125, y = 0.25, w = 0.5, h = 0.0625, angle = -1.5),
        source = "こんにちは \"you\"\nline2",
        translation = "Xin chào",
        engine = "mlkit",
        writingDirection = WritingDirection.VERTICAL,
        status = SegmentStatus.CONFIRMED,
        version = 4,
        createdAt = "2024-05-01 10:00:00",
        updatedAt = "2024-05-02 11:22:33",
    )

    @Test
    fun `one line per segment with a trailing newline`() {
        val document = JsonlExporter.serialize(listOf(sample(), sample().copy(id = 8)))

        assertTrue(document.endsWith("\n"))
        assertEquals(2, document.trim().lines().size)
        assertEquals(2, JsonlExporter.parse(document).size)
    }

    @Test
    fun `empty export writes nothing`() {
        assertEquals("", JsonlExporter.serialize(emptyList()))
        assertTrue(JsonlExporter.parse("").isEmpty())
    }

    @Test
    fun `row carries the server field names and order`() {
        val line = JsonlExporter.serialize(listOf(sample()), trailingNewline = false)
        val obj = parser.parseToJsonElement(line) as JsonObject

        assertEquals(
            listOf(
                "id", "image_hash", "series_id", "chapter", "page", "ord", "source_raw", "translation",
                "engine", "writing_direction", "alignment", "text_color", "background_color", "status",
                "version", "created_at", "updated_at", "box",
            ),
            obj.keys.toList(),
        )
        assertEquals(7, obj["id"]!!.toString().toInt())
        assertTrue(line.contains("\"source_raw\": \"こんにちは \\\"you\\\"\\nline2\""))
        assertTrue(line.contains("\"box\": {\"x\": 0.125, \"y\": 0.25, \"w\": 0.5, \"h\": 0.0625, \"angle\": -1.5}"))
        assertTrue(line.contains("\"text_color\": null"))
    }

    @Test
    fun `rows round-trip through the parser`() {
        val original = sample()
        val parsed = JsonlExporter.parseLine(JsonlExporter.serialize(listOf(original), trailingNewline = false))!!

        assertEquals(original.id, parsed.id)
        assertEquals(original.imageHash, parsed.imageHash)
        assertEquals(original.seriesId, parsed.seriesId)
        assertEquals(original.chapter, parsed.chapter)
        assertEquals(original.page, parsed.page)
        assertEquals(original.ord, parsed.ord)
        assertEquals(original.box, parsed.box)
        assertEquals(original.source, parsed.source)
        assertEquals(original.translation, parsed.translation)
        assertEquals(original.engine, parsed.engine)
        assertEquals(original.writingDirection, parsed.writingDirection)
        assertEquals(original.alignment, parsed.alignment)
        assertEquals(original.status, parsed.status)
        assertEquals(original.version, parsed.version)
        assertEquals(original.createdAt, parsed.createdAt)
        assertEquals(original.updatedAt, parsed.updatedAt)
    }

    @Test
    fun `malformed lines are skipped`() {
        assertNull(JsonlExporter.parseLine("   "))
        assertNull(JsonlExporter.parseLine("{not json"))
        assertNull(JsonlExporter.parseLine("{}"))
    }

    @Test
    fun `filters apply series and status`() {
        val confirmed = sample()
        val draft = sample().copy(id = 9, status = SegmentStatus.DRAFT, seriesId = "series-b")
        val rows = listOf(confirmed, draft)

        assertEquals(listOf(7L), ExportFilter(status = SegmentStatus.CONFIRMED).apply(rows).map { it.id })
        assertEquals(listOf(9L), ExportFilter(seriesId = "series-b").apply(rows).map { it.id })
        assertEquals(2, ExportFilter().apply(rows).size)
        assertTrue(ExportFilter(seriesId = "nope").apply(rows).isEmpty())
    }
}
