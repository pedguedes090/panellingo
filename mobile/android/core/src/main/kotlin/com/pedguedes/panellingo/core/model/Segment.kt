package com.pedguedes.panellingo.core.model

import com.pedguedes.panellingo.core.tm.TmKey

/**
 * A stored translation-memory row: the server's `segments` table (and a `GET /v1/segments`
 * entry) in Kotlin form. [id] is the local row id; [remoteId] is the server's segment id once
 * the row has been pushed.
 */
data class Segment(
    val id: Long = 0,
    val remoteId: Long? = null,
    val imageHash: String = "",
    val seriesId: String = DEFAULT_SERIES,
    val chapter: Int? = null,
    val page: Int? = null,
    val ord: Int = 0,
    val box: Box = Box.EMPTY,
    val source: String = "",
    val translation: String = "",
    val engine: String = "",
    val writingDirection: WritingDirection = WritingDirection.HORIZONTAL,
    val alignment: Alignment = Alignment.LEFT,
    val textColor: String? = null,
    val backgroundColor: String? = null,
    val status: SegmentStatus = SegmentStatus.DRAFT,
    val version: Int = 1,
    val createdAt: String = "",
    val updatedAt: String = "",
    val cached: Boolean = false,
) {
    val sourceNorm: String get() = TmKey.normalize(source)

    val key: TmKey get() = TmKey(seriesId.ifBlank { DEFAULT_SERIES }, sourceNorm)

    val isVertical: Boolean get() = writingDirection.isVertical

    fun asRegion(): Region = Region(
        id = remoteId ?: id,
        source = source,
        translation = translation,
        box = box,
        writingDirection = writingDirection,
        alignment = alignment,
        textColor = textColor,
        backgroundColor = backgroundColor,
        status = status,
        version = version,
        cached = cached,
    )
}

/** A glossary entry from `GET /v1/terms`. */
data class Term(
    val id: Long? = null,
    val seriesId: String = "",
    val sourceTerm: String = "",
    val targetTerm: String = "",
    val pos: String = "",
    val notes: String = "",
    val aliases: List<String> = emptyList(),
)
