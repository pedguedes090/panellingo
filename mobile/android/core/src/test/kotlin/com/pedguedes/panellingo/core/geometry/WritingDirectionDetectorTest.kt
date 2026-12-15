package com.pedguedes.panellingo.core.geometry

import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.WritingDirection
import org.junit.Assert.assertEquals
import org.junit.Test

class WritingDirectionDetectorTest {
    @Test
    fun `tall narrow boxes are vertical columns`() {
        val column = Box(x = 0.6, y = 0.2, w = 0.05, h = 0.3)
        assertEquals(
            WritingDirection.VERTICAL,
            WritingDirectionDetector.detect(column, Script.JAPANESE, characters = 8),
        )
    }

    @Test
    fun `wide boxes stay horizontal`() {
        val row = Box(x = 0.1, y = 0.1, w = 0.4, h = 0.08)
        assertEquals(
            WritingDirection.HORIZONTAL,
            WritingDirectionDetector.detect(row, Script.JAPANESE, characters = 12),
        )
    }

    @Test
    fun `a single chinese glyph in a tall box stays horizontal`() {
        val glyph = Box(x = 0.5, y = 0.5, w = 0.06, h = 0.12)
        assertEquals(
            WritingDirection.HORIZONTAL,
            WritingDirectionDetector.detect(glyph, Script.CHINESE, characters = 1),
        )
        assertEquals(
            WritingDirection.VERTICAL,
            WritingDirectionDetector.detect(glyph, Script.CHINESE, characters = 3),
        )
    }

    @Test
    fun `empty boxes fall back to horizontal`() {
        assertEquals(
            WritingDirection.HORIZONTAL,
            WritingDirectionDetector.detect(Box.EMPTY, Script.JAPANESE, characters = 5),
        )
    }

    @Test
    fun `kana means japanese and pure han means chinese`() {
        assertEquals(Script.JAPANESE, WritingDirectionDetector.scriptOf("こんにちは"))
        assertEquals(Script.JAPANESE, WritingDirectionDetector.scriptOf("カタカナ"))
        assertEquals(Script.CHINESE, WritingDirectionDetector.scriptOf("你好世界"))
        assertEquals(Script.CHINESE, WritingDirectionDetector.scriptOf("abc"))
    }
}
