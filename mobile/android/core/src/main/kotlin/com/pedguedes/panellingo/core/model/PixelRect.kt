package com.pedguedes.panellingo.core.model

/** Size of the view an overlay is painted into, in pixels. */
data class ViewRect(val width: Double, val height: Double) {
    init {
        require(width >= 0.0 && height >= 0.0) { "view size must not be negative: $width x $height" }
    }
}

/** A rectangle in view pixels, ready for a canvas: draw `width` x `height` at `left`/`top`, then rotate. */
data class PixelRect(
    val left: Double,
    val top: Double,
    val width: Double,
    val height: Double,
    val angle: Double = 0.0,
) {
    val centreX: Double get() = left + width / 2.0
    val centreY: Double get() = top + height / 2.0
    val right: Double get() = left + width
    val bottom: Double get() = top + height
}

/** A point in pixels; used for OCR corner points before they become a [Box]. */
data class PixelPoint(val x: Double, val y: Double) {
    fun distanceTo(other: PixelPoint): Double =
        kotlin.math.hypot(other.x - x, other.y - y)
}
