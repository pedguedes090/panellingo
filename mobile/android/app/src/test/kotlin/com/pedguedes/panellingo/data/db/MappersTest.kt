package com.pedguedes.panellingo.data.db

import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.Term
import com.pedguedes.panellingo.core.model.WritingDirection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MappersTest {
    private val segment = Segment(
        id = 5,
        remoteId = 17,
        imageHash = "hash",
        seriesId = "s1",
        chapter = 2,
        page = 9,
        ord = 3,
        box = Box(0.1, 0.2, 0.3, 0.4, -4.5),
        source = "  テスト ",
        translation = "kiểm thử",
        engine = "mlkit-japanese",
        writingDirection = WritingDirection.VERTICAL,
        status = SegmentStatus.CONFIRMED,
        version = 6,
        createdAt = "2024-05-01 10:00:00",
        updatedAt = "2024-05-02 11:00:00",
    )

    @Test
    fun `entity keeps the normalised key and the raw text`() {
        val entity = segment.toEntity(dirty = true)

        assertEquals("テスト", entity.sourceNorm)
        assertEquals("  テスト ", entity.sourceRaw)
        assertEquals(Box(0.1, 0.2, 0.3, 0.4, -4.5), entity.box)
        assertEquals(WritingDirection.VERTICAL, entity.writingDirection)
        assertEquals(SegmentStatus.CONFIRMED, entity.status)
        assertTrue(entity.dirty)
        assertFalse(entity.needsReview)
    }

    @Test
    fun `entity and domain round-trip`() {
        val roundTripped = segment.toEntity().toDomain()

        assertEquals(segment.remoteId, roundTripped.remoteId)
        assertEquals(segment.imageHash, roundTripped.imageHash)
        assertEquals(segment.source, roundTripped.source)
        assertEquals(segment.translation, roundTripped.translation)
        assertEquals(segment.box, roundTripped.box)
        assertEquals(segment.writingDirection, roundTripped.writingDirection)
        assertEquals(segment.status, roundTripped.status)
        assertEquals(segment.version, roundTripped.version)
    }

    @Test
    fun `manual edit confirms and bumps the version`() {
        val entity = segment.toEntity().withTranslation("bản mới", "2024-06-01 00:00:00")

        assertEquals("bản mới", entity.translation)
        assertEquals(7, entity.version)
        assertEquals(SegmentStatus.CONFIRMED, entity.status)
        assertEquals("2024-06-01 00:00:00", entity.updatedAt)
        assertTrue(entity.dirty)
        assertFalse(entity.needsReview)
    }

    @Test
    fun `term mapping keeps the aliases and the server id`() {
        val term = Term(id = 4, seriesId = "s1", sourceTerm = "勇者", targetTerm = "dũng giả", aliases = listOf("ヒーロー"))
        val entity = term.toEntity(localId = 0, createdAt = "2024-05-01 10:00:00")

        assertEquals(0L, entity.id)
        assertEquals(4L, entity.remoteId)
        assertEquals("勇者", entity.sourceTerm)
        val restored = entity.toDomain(listOf("ヒーロー"))
        assertEquals(listOf("ヒーロー"), restored.aliases)
        assertEquals(4L, restored.id)
    }
}
