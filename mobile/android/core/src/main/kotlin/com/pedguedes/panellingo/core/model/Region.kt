package com.pedguedes.panellingo.core.model

import com.pedguedes.panellingo.core.tm.TmKey

/** One OCR region of a page, shaped like a `regions[]` entry of `POST /v1/translate`. */
data class Region(
    val id: Long? = null,
    val source: String = "",
    val translation: String = "",
    val box: Box,
    val writingDirection: WritingDirection = WritingDirection.HORIZONTAL,
    val alignment: Alignment = Alignment.LEFT,
    val textColor: String? = null,
    val backgroundColor: String? = null,
    val status: SegmentStatus = SegmentStatus.DRAFT,
    val version: Int = 1,
    val cached: Boolean = false,
    val refined: Boolean = false,
) {
    /** Normalised source text: the translation-memory key material. */
    val sourceNorm: String get() = TmKey.normalize(source)

    val hasTranslation: Boolean get() = translation.isNotBlank()

    val isVertical: Boolean get() = writingDirection.isVertical
}
