package com.pedguedes.panellingo.core.model

/** Column or row layout of a text region, as the server's `writing_direction` field spells it. */
enum class WritingDirection(val wire: String) {
    HORIZONTAL("horizontal"),
    VERTICAL("vertical"),
    ;

    val isVertical: Boolean get() = this == VERTICAL

    companion object {
        fun fromWire(value: String?): WritingDirection =
            if (value?.trim()?.lowercase()?.startsWith("v") == true) VERTICAL else HORIZONTAL
    }
}

/** Horizontal alignment of the text inside its box, as the server's `alignment` field. */
enum class Alignment(val wire: String) {
    LEFT("left"),
    CENTER("center"),
    RIGHT("right"),
    ;

    companion object {
        fun fromWire(value: String?): Alignment = when (value?.trim()?.lowercase()) {
            "center", "centre", "middle" -> CENTER
            "right", "end" -> RIGHT
            else -> LEFT
        }
    }
}

/** Translation pipeline state: an OCR draft, an AI post-edited line, or a human-confirmed line. */
enum class SegmentStatus(val wire: String) {
    DRAFT("draft"),
    REFINED("refined"),
    CONFIRMED("confirmed"),
    ;

    val isConfirmed: Boolean get() = this == CONFIRMED

    companion object {
        fun fromWire(value: String?): SegmentStatus = when (value?.trim()?.lowercase()) {
            "confirmed" -> CONFIRMED
            "refined" -> REFINED
            else -> DRAFT
        }
    }
}

/** Series id the server uses when a caller does not name one. */
const val DEFAULT_SERIES = "default"
