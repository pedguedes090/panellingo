package com.pedguedes.panellingo.core.geometry

import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.PixelPoint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class QuadMapperTest {
    @Test
    fun `axis-aligned quad maps to a normalised box without rotation`() {
        val box = QuadMapper.fromCorners(
            topLeft = PixelPoint(100.0, 200.0),
            topRight = PixelPoint(400.0, 200.0),
            bottomRight = PixelPoint(400.0, 320.0),
            bottomLeft = PixelPoint(100.0, 320.0),
            imageWidth = 1000,
            imageHeight = 1600,
        )

        assertEquals(0.1, box.x, 1e-9)
        assertEquals(0.125, box.y, 1e-9)
        assertEquals(0.3, box.w, 1e-9)
        assertEquals(0.075, box.h, 1e-9)
        assertEquals(0.0, box.angle, 1e-9)
    }

    @Test
    fun `a rotated quad keeps its own frame plus the angle`() {
        val angle = Math.toRadians(30.0)
        val width = 200.0
        val height = 60.0
        val centreX = 500.0
        val centreY = 300.0
        fun corner(dx: Double, dy: Double) = PixelPoint(
            centreX + dx * Math.cos(angle) - dy * Math.sin(angle),
            centreY + dx * Math.sin(angle) + dy * Math.cos(angle),
        )
        val box = QuadMapper.fromCorners(
            topLeft = corner(-width / 2, -height / 2),
            topRight = corner(width / 2, -height / 2),
            bottomRight = corner(width / 2, height / 2),
            bottomLeft = corner(-width / 2, height / 2),
            imageWidth = 1000,
            imageHeight = 1000,
        )

        assertEquals(0.2, box.w, 1e-9)
        assertEquals(0.06, box.h, 1e-9)
        assertEquals(0.5, box.centreX, 1e-9)
        assertEquals(0.3, box.centreY, 1e-9)
        assertEquals(30.0, box.angle, 1e-6)
    }

    @Test
    fun `angle wraps into minus 180 to 180`() {
        val flipped = QuadMapper.angle(PixelPoint(10.0, 10.0), PixelPoint(0.0, 10.0))
        assertEquals(180.0, flipped, 1e-9)

        val down = QuadMapper.angle(PixelPoint(0.0, 0.0), PixelPoint(0.0, 10.0))
        assertEquals(90.0, down, 1e-9)

        val degenerate = QuadMapper.angle(PixelPoint(5.0, 5.0), PixelPoint(5.0, 5.0))
        assertEquals(0.0, degenerate, 1e-9)
    }

    @Test
    fun `degenerate geometry yields an empty box`() {
        assertEquals(
            Box.EMPTY,
            QuadMapper.fromCorners(
                PixelPoint(0.0, 0.0),
                PixelPoint(0.0, 0.0),
                PixelPoint(0.0, 0.0),
                PixelPoint(0.0, 0.0),
                imageWidth = 100,
                imageHeight = 100,
            ),
        )
        assertEquals(
            Box.EMPTY,
            QuadMapper.fromRect(0, 0, 10, 10, imageWidth = 0, imageHeight = 0),
        )
        assertEquals(
            Box.EMPTY,
            QuadMapper.fromRect(50, 50, 50, 50, imageWidth = 100, imageHeight = 100),
        )
    }

    @Test
    fun `corners outside the image are clipped`() {
        val box = QuadMapper.fromRect(-20, -20, 120, 80, imageWidth = 100, imageHeight = 100)

        assertEquals(0.0, box.x, 1e-9)
        assertEquals(0.0, box.y, 1e-9)
        assertEquals(1.0, box.w, 1e-9)
        assertEquals(0.8, box.h, 1e-9)
        assertTrue(box.area in 0.0..1.0)
    }
}
