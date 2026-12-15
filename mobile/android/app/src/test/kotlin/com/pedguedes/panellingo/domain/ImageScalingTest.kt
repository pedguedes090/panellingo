package com.pedguedes.panellingo.domain

import org.junit.Assert.assertEquals
import org.junit.Test

class ImageScalingTest {
    @Test
    fun `sample size halves until the long side fits`() {
        assertEquals(1, ImageScaling.sampleSize(1000, 800, 2048))
        assertEquals(2, ImageScaling.sampleSize(4000, 3000, 2048))
        assertEquals(4, ImageScaling.sampleSize(8000, 6000, 2048))
        assertEquals(1, ImageScaling.sampleSize(0, 0, 2048))
        assertEquals(1, ImageScaling.sampleSize(100, 100, 0))
    }

    @Test
    fun `exif orientations map onto clockwise degrees`() {
        assertEquals(0, ImageScaling.rotationOfOrientation(1))
        assertEquals(180, ImageScaling.rotationOfOrientation(3))
        assertEquals(90, ImageScaling.rotationOfOrientation(6))
        assertEquals(270, ImageScaling.rotationOfOrientation(8))
        assertEquals(0, ImageScaling.rotationOfOrientation(0))
    }
}
