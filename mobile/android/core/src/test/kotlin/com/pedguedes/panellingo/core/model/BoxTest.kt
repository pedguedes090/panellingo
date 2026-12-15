package com.pedguedes.panellingo.core.model

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BoxTest {
    @Test
    fun `clamping clips a box that leaves the image`() {
        val box = Box(x = -0.2, y = 0.8, w = 0.5, h = 0.5, angle = 12.0).clamped()

        assertEquals(0.0, box.x, 1e-9)
        assertEquals(0.8, box.y, 1e-9)
        assertEquals(0.3, box.w, 1e-9)
        assertEquals(0.2, box.h, 1e-9)
        assertEquals(12.0, box.angle, 1e-9)
    }

    @Test
    fun `padding grows about the centre and stays inside the image`() {
        val box = Box(x = 0.4, y = 0.4, w = 0.2, h = 0.2)
        val padded = box.padded(2.0)

        assertEquals(0.4, padded.w, 1e-9)
        assertEquals(0.4, padded.h, 1e-9)
        assertEquals(0.3, padded.x, 1e-9)
        assertEquals(box.centreX, padded.centreX, 1e-9)
        assertEquals(box.centreY, padded.centreY, 1e-9)

        val clipped = Box(x = 0.0, y = 0.0, w = 0.6, h = 0.6).padded(3.0)
        assertEquals(0.0, clipped.x, 1e-9)
        assertEquals(1.0, clipped.w, 1e-9)
        assertEquals(1.0, clipped.area, 1e-9)
    }

    @Test
    fun `padding rejects a non-positive factor`() {
        try {
            Box(x = 0.1, y = 0.1, w = 0.1, h = 0.1).padded(0.0)
            throw AssertionError("expected IllegalArgumentException")
        } catch (expected: IllegalArgumentException) {
            assertTrue(expected.message!!.contains("padding factor"))
        }
    }

    @Test
    fun `pixel mapping scales both axes`() {
        val pixels = Box(x = 0.25, y = 0.5, w = 0.5, h = 0.25, angle = -3.0)
            .toPixels(ViewRect(800.0, 1200.0))

        assertEquals(200.0, pixels.left, 1e-9)
        assertEquals(600.0, pixels.top, 1e-9)
        assertEquals(400.0, pixels.width, 1e-9)
        assertEquals(300.0, pixels.height, 1e-9)
        assertEquals(400.0, pixels.centreX, 1e-9)
        assertEquals(750.0, pixels.centreY, 1e-9)
        assertEquals(-3.0, pixels.angle, 1e-9)
    }

    @Test
    fun `rotation threshold hides sub-half-degree angles`() {
        assertFalse(Box(0.0, 0.0, 1.0, 1.0, angle = 0.3).isRotated)
        assertFalse(Box(0.0, 0.0, 1.0, 1.0, angle = -0.49).isRotated)
        assertTrue(Box(0.0, 0.0, 1.0, 1.0, angle = 0.5).isRotated)
        assertTrue(Box(0.0, 0.0, 1.0, 1.0, angle = -90.0).isRotated)
    }

    @Test
    fun `angles wrap into minus 180 to 180`() {
        assertEquals(0.0, Box.normalizeAngle(360.0), 1e-9)
        assertEquals(-90.0, Box.normalizeAngle(270.0), 1e-9)
        assertEquals(180.0, Box.normalizeAngle(-180.0), 1e-9)
        assertEquals(-170.0, Box.normalizeAngle(190.0), 1e-9)
        assertEquals(0.0, Box.normalizeAngle(0.0), 1e-9)
    }

    @Test
    fun `corners follow the rotation`() {
        val square = Box(x = 0.25, y = 0.25, w = 0.5, h = 0.5)
        val straight = square.corners()
        assertEquals(0.25, straight[0].x, 1e-9)
        assertEquals(0.25, straight[0].y, 1e-9)
        assertEquals(0.75, straight[2].x, 1e-9)
        assertEquals(0.75, straight[2].y, 1e-9)

        val rightAngle = square.rotatedBy(90.0).corners()
        // A clockwise quarter turn moves the top-left corner to the top-right position.
        assertEquals(0.75, rightAngle[0].x, 1e-9)
        assertEquals(0.25, rightAngle[0].y, 1e-9)
        assertEquals(0.25, rightAngle[2].x, 1e-9)
        assertEquals(0.75, rightAngle[2].y, 1e-9)
        assertEquals(0.0, square.rotatedBy(90.0).angle - 90.0, 1e-9)
    }

    @Test
    fun `bounding box of a rotated box is wider than the box`() {
        val wide = Box(x = 0.4, y = 0.45, w = 0.2, h = 0.1, angle = 45.0)
        val bounds = wide.boundingBoxOfRotated()

        assertTrue(bounds.w > wide.w)
        assertTrue(bounds.h > wide.h)
        assertEquals(wide.centreX, bounds.centreX, 1e-9)
        assertEquals(wide.centreY, bounds.centreY, 1e-9)
        assertEquals(Box.EMPTY.w, Box.EMPTY.boundingBoxOfRotated().w, 1e-9)
    }

    @Test
    fun `containment accounts for rotation`() {
        val box = Box(x = 0.4, y = 0.4, w = 0.2, h = 0.2, angle = 0.0)
        assertTrue(box.contains(0.5, 0.5))
        assertFalse(box.contains(0.39, 0.5))
        assertFalse(Box.EMPTY.contains(0.5, 0.5))

        val thinRotated = Box(x = 0.1, y = 0.45, w = 0.8, h = 0.1, angle = 90.0)
        // Rotated a quarter turn, the thin horizontal bar becomes a vertical one.
        assertTrue(thinRotated.contains(0.5, 0.5))
        assertFalse(thinRotated.contains(0.2, 0.5))
    }

    @Test
    fun `overlap is detected through the rotated bounds`() {
        val left = Box(0.0, 0.0, 0.3, 0.3)
        val right = Box(0.5, 0.5, 0.3, 0.3)
        val overlap = Box(0.2, 0.2, 0.2, 0.2)

        assertTrue(left.intersects(overlap))
        assertFalse(left.intersects(right))
        assertTrue(Box.EMPTY.area == 0.0)
    }

    @Test
    fun `is empty only when a side is zero`() {
        assertTrue(Box(0.1, 0.1, 0.0, 0.2).isEmpty)
        assertFalse(Box(0.1, 0.1, 0.01, 0.2).isEmpty)
    }
}
