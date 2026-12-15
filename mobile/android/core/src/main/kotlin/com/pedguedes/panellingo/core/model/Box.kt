package com.pedguedes.panellingo.core.model

import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

/**
 * A text region rectangle in normalised image space (0..1 of width/height), optionally rotated
 * about its own centre. This is the `box` object the server stores and returns:
 * `{"x", "y", "w", "h", "angle"}`.
 */
data class Box(
    val x: Double,
    val y: Double,
    val w: Double,
    val h: Double,
    val angle: Double = 0.0,
) {
    val centreX: Double get() = x + w / 2.0
    val centreY: Double get() = y + h / 2.0

    val area: Double get() = max(w, 0.0) * max(h, 0.0)

    val isEmpty: Boolean get() = w <= 0.0 || h <= 0.0

    /** Below [ROTATION_THRESHOLD] degrees the rotation is invisible, so it is skipped when drawing. */
    val isRotated: Boolean get() = abs(angle) >= ROTATION_THRESHOLD

    /** Clips the rectangle into the unit square while keeping the angle. */
    fun clamped(): Box {
        val left = x.coerceIn(0.0, 1.0)
        val top = y.coerceIn(0.0, 1.0)
        val right = (x + w).coerceIn(0.0, 1.0)
        val bottom = (y + h).coerceIn(0.0, 1.0)
        return Box(left, top, max(0.0, right - left), max(0.0, bottom - top), angle)
    }

    /** Scales width and height about the centre: the server's 1.0..3.0 OCR padding knob. */
    fun padded(factor: Double): Box {
        require(factor > 0.0) { "padding factor must be positive, was $factor" }
        val paddedWidth = w * factor
        val paddedHeight = h * factor
        return Box(
            x = centreX - paddedWidth / 2.0,
            y = centreY - paddedHeight / 2.0,
            w = paddedWidth,
            h = paddedHeight,
            angle = angle,
        ).clamped()
    }

    fun translated(dx: Double, dy: Double): Box =
        copy(x = x + dx, y = y + dy).clamped()

    fun rotatedBy(degrees: Double): Box = copy(angle = normalizeAngle(angle + degrees))

    /** Maps the normalised rectangle into a view of [view] pixels. */
    fun toPixels(view: ViewRect): PixelRect = PixelRect(
        left = x * view.width,
        top = y * view.height,
        width = w * view.width,
        height = h * view.height,
        angle = angle,
    )

    fun toPixels(width: Double, height: Double): PixelRect =
        toPixels(ViewRect(width, height))

    /** Corner points clockwise from the top-left corner, still in normalised space. */
    fun corners(): List<PixelPoint> {
        val halfW = w / 2.0
        val halfH = h / 2.0
        val radians = Math.toRadians(angle)
        val cosA = cos(radians)
        val sinA = sin(radians)
        fun corner(dx: Double, dy: Double) = PixelPoint(
            centreX + dx * cosA - dy * sinA,
            centreY + dx * sinA + dy * cosA,
        )
        return listOf(
            corner(-halfW, -halfH),
            corner(halfW, -halfH),
            corner(halfW, halfH),
            corner(-halfW, halfH),
        )
    }

    /** Axis-aligned rectangle that contains this (possibly rotated) rectangle. */
    fun boundingBoxOfRotated(): Box {
        if (!isRotated) return this
        val points = corners()
        val left = points.minOf { it.x }
        val top = points.minOf { it.y }
        val right = points.maxOf { it.x }
        val bottom = points.maxOf { it.y }
        return Box(left, top, right - left, bottom - top, 0.0)
    }

    fun intersects(other: Box): Boolean {
        val a = boundingBoxOfRotated()
        val b = other.boundingBoxOfRotated()
        return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
    }

    /** Point-in-box test in normalised space, accounting for the rotation. */
    fun contains(nx: Double, ny: Double): Boolean {
        if (isEmpty) return false
        val radians = Math.toRadians(-angle)
        val dx = nx - centreX
        val dy = ny - centreY
        val localX = dx * cos(radians) - dy * sin(radians)
        val localY = dx * sin(radians) + dy * cos(radians)
        return abs(localX) <= w / 2.0 && abs(localY) <= h / 2.0
    }

    companion object {
        /** Matches the extension renderer: rotations thinner than this are dropped. */
        const val ROTATION_THRESHOLD = 0.5

        val EMPTY = Box(0.0, 0.0, 0.0, 0.0)

        /** Wraps degrees into (-180, 180]. */
        fun normalizeAngle(degrees: Double): Double {
            if (degrees.isNaN() || degrees.isInfinite()) return 0.0
            var value = degrees % 360.0
            if (value > 180.0) value -= 360.0
            if (value <= -180.0) value += 360.0
            return if (value == -0.0) 0.0 else value
        }
    }
}
