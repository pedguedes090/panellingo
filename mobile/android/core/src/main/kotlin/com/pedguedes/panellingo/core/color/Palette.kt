package com.pedguedes.panellingo.core.color

/**
 * Legibility check for the colours the OCR engine reports. The extension only paints a bubble with
 * the detected colours when the pair is readable (`contrastRatio >= 4.5`, WCAG AA); the phone does
 * the same so an overlay never prints black on dark grey.
 */
object Palette {
    const val MINIMUM_CONTRAST = 4.5

    /** Parses `#rrggbb` (a leading `#` is optional); anything else is unusable and yields null. */
    fun parseHex(value: String?): IntArray? {
        if (value == null) return null
        val trimmed = value.trim()
        val body = trimmed.removePrefix("#")
        if (body.length != 6 || body.any { it.digitToIntOrNull(16) == null }) return null
        val number = body.toInt(16)
        return intArrayOf((number shr 16) and 0xff, (number shr 8) and 0xff, number and 0xff)
    }

    private fun relativeLuminance(rgb: IntArray): Double {
        val channels = rgb.map { channel ->
            val value = channel / 255.0
            if (value <= 0.03928) value / 12.92 else Math.pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }

    /** WCAG contrast ratio, or `0.0` when either colour cannot be parsed. */
    fun contrastRatio(background: String?, text: String?): Double {
        val first = parseHex(background) ?: return 0.0
        val second = parseHex(text) ?: return 0.0
        val a = relativeLuminance(first)
        val b = relativeLuminance(second)
        val lighter = maxOf(a, b)
        val darker = minOf(a, b)
        return (lighter + 0.05) / (darker + 0.05)
    }

    fun isLegible(background: String?, text: String?, minimum: Double = MINIMUM_CONTRAST): Boolean =
        contrastRatio(background, text) >= minimum
}
