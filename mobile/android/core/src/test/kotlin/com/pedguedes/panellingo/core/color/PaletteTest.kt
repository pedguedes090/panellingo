package com.pedguedes.panellingo.core.color

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PaletteTest {
    @Test
    fun `hex parsing accepts both spellings and rejects junk`() {
        assertArrayEquals(intArrayOf(0x10, 0x20, 0x30), Palette.parseHex("#102030"))
        assertArrayEquals(intArrayOf(0x10, 0x20, 0x30), Palette.parseHex("102030"))
        assertArrayEquals(intArrayOf(0xff, 0xff, 0xff), Palette.parseHex(" #FFFFFF "))
        assertNull(Palette.parseHex(null))
        assertNull(Palette.parseHex("#12345"))
        assertNull(Palette.parseHex("rgb(1,2,3)"))
        assertNull(Palette.parseHex("#12345g"))
    }

    @Test
    fun `contrast of black on white is the WCAG maximum`() {
        assertTrue(Palette.contrastRatio("#ffffff", "#000000") > 20.9)
        assertTrue(Palette.contrastRatio("#000000", "#ffffff") > 20.9)
        assertTrue(Palette.isLegible("#ffffff", "#000000"))
    }

    @Test
    fun `low contrast pairs are not legible`() {
        assertFalse(Palette.isLegible("#101010", "#202020"))
        assertFalse(Palette.isLegible("#ffffff", "#f0f0f0"))
        assertTrue(Palette.contrastRatio("#777777", "#888888") < Palette.MINIMUM_CONTRAST)
    }

    @Test
    fun `unparsable colours count as no contrast`() {
        assertTrue(Palette.contrastRatio(null, "#ffffff") == 0.0)
        assertTrue(Palette.contrastRatio("#ffffff", "black") == 0.0)
        assertFalse(Palette.isLegible("#ffffff", null))
    }
}
