package com.pedguedes.panellingo.core.geometry

import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.PixelPoint
import kotlin.math.abs
import kotlin.math.atan2

/**
 * Turns OCR corner points into the server's normalised box convention: `x`/`y`/`w`/`h` describe
 * the *unrotated* rectangle and `angle` (degrees, clockwise) says how the rectangle is rotated
 * about its centre — exactly what the extension renderer applies with CSS `rotate()`.
 */
object QuadMapper {
    /** Angle of the top edge, in degrees, wrapped into (-180, 180]. */
    fun angle(topLeft: PixelPoint, topRight: PixelPoint): Double {
        val dx = topRight.x - topLeft.x
        val dy = topRight.y - topLeft.y
        if (abs(dx) < 1e-9 && abs(dy) < 1e-9) return 0.0
        return Box.normalizeAngle(Math.toDegrees(atan2(dy, dx)))
    }

    /**
     * Maps four corners (clockwise from the top-left) of an image [imageWidth] x [imageHeight]
     * into a normalised [Box]. Returns [Box.EMPTY] when the quad is degenerate or the image size
     * is unknown.
     */
    fun fromCorners(
        topLeft: PixelPoint,
        topRight: PixelPoint,
        bottomRight: PixelPoint,
        bottomLeft: PixelPoint,
        imageWidth: Int,
        imageHeight: Int,
    ): Box {
        if (imageWidth <= 0 || imageHeight <= 0) return Box.EMPTY
        val width = topLeft.distanceTo(topRight)
        val height = topLeft.distanceTo(bottomLeft)
        if (width <= 0.0 || height <= 0.0) return Box.EMPTY
        val centreX = (topLeft.x + topRight.x + bottomRight.x + bottomLeft.x) / 4.0
        val centreY = (topLeft.y + topRight.y + bottomRight.y + bottomLeft.y) / 4.0
        val box = Box(
            x = (centreX - width / 2.0) / imageWidth,
            y = (centreY - height / 2.0) / imageHeight,
            w = width / imageWidth,
            h = height / imageHeight,
            angle = angle(topLeft, topRight),
        )
        return if (box.isEmpty) Box.EMPTY else box.clamped()
    }

    /** Convenience for engines that only report an axis-aligned bounding rectangle. */
    fun fromRect(left: Int, top: Int, right: Int, bottom: Int, imageWidth: Int, imageHeight: Int): Box {
        if (imageWidth <= 0 || imageHeight <= 0) return Box.EMPTY
        val box = Box(
            x = left.toDouble() / imageWidth,
            y = top.toDouble() / imageHeight,
            w = (right - left).toDouble() / imageWidth,
            h = (bottom - top).toDouble() / imageHeight,
        )
        return if (box.isEmpty) Box.EMPTY else box.clamped()
    }
}
