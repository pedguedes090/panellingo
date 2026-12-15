package com.pedguedes.panellingo.data.db

import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.Term
import com.pedguedes.panellingo.core.tm.TmKey
import com.pedguedes.panellingo.domain.StoredPage

/** Entity ↔ domain conversions, kept free of Android types so they are unit-tested on the JVM. */
fun SegmentEntity.toDomain(): Segment = Segment(
    id = id,
    remoteId = remoteId,
    imageHash = imageHash,
    seriesId = seriesId,
    chapter = chapter,
    page = page,
    ord = ord,
    box = box,
    source = sourceRaw,
    translation = translation,
    engine = engine,
    writingDirection = writingDirection,
    alignment = alignment,
    textColor = textColor,
    backgroundColor = backgroundColor,
    status = status,
    version = version,
    createdAt = createdAt,
    updatedAt = updatedAt,
)

/** New local row for a server row, or an update of an existing one when [id] is set. */
fun Segment.toEntity(
    id: Long = 0,
    dirty: Boolean = false,
    needsReview: Boolean = false,
): SegmentEntity = SegmentEntity(
    id = id,
    remoteId = remoteId,
    imageHash = imageHash,
    seriesId = seriesId,
    chapter = chapter,
    page = page,
    ord = ord,
    box = box,
    sourceNorm = TmKey.normalize(source),
    sourceRaw = source,
    translation = translation,
    engine = engine,
    writingDirection = writingDirection,
    alignment = alignment,
    textColor = textColor,
    backgroundColor = backgroundColor,
    status = status,
    version = version,
    createdAt = createdAt,
    updatedAt = updatedAt,
    dirty = dirty,
    needsReview = needsReview,
)

fun StoredPage.toImageEntity(createdAt: String): ImageEntity = ImageEntity(
    hash = imageHash,
    seriesId = seriesId,
    chapter = chapter,
    page = page,
    width = width,
    height = height,
    engine = engine,
    createdAt = createdAt,
)

fun TermEntity.toDomain(aliases: List<String> = emptyList()): Term = Term(
    id = remoteId ?: id,
    seriesId = seriesId,
    sourceTerm = sourceTerm,
    targetTerm = targetTerm,
    pos = pos,
    notes = notes,
    aliases = aliases,
)

fun Term.toEntity(localId: Long = 0, createdAt: String = ""): TermEntity = TermEntity(
    id = localId,
    remoteId = id,
    seriesId = seriesId,
    sourceTerm = sourceTerm,
    targetTerm = targetTerm,
    pos = pos,
    notes = notes,
    createdAt = createdAt,
)

/** Manual edits always move a row to `confirmed` and bump its version, like `PATCH` does. */
fun SegmentEntity.withTranslation(translation: String, updatedAt: String): SegmentEntity = copy(
    translation = translation,
    version = version + 1,
    status = SegmentStatus.CONFIRMED,
    updatedAt = updatedAt,
    dirty = true,
    needsReview = false,
)
