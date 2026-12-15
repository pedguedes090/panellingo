package com.pedguedes.panellingo.domain

import kotlin.math.max

/**
 * Decoding helper for large pages: a 4000 px scan is downscaled before OCR so ML Kit and the
 * overlay stay inside the memory a phone actually has.
 */
object ImageScaling {
    /** Power-of-two subsample factor that keeps the longest side at or below [maxDimension]. */
    fun sampleSize(width: Int, height: Int, maxDimension: Int): Int {
        if (width <= 0 || height <= 0 || maxDimension <= 0) return 1
        var sample = 1
        while (max(width, height) / sample > maxDimension) sample *= 2
        return sample
    }

    /** Degrees an EXIF orientation implies, matching `ExifInterface.TAG_ORIENTATION` values. */
    fun rotationOfOrientation(orientation: Int): Int = when (orientation) {
        3, 4 -> 180
        5, 6 -> 90
        7, 8 -> 270
        else -> 0
    }
}
