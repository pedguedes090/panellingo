package com.pedguedes.panellingo.domain

import com.pedguedes.panellingo.core.export.CocoImage
import com.pedguedes.panellingo.core.model.Region
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.Term

/** One page to persist after OCR + translation. */
data class StoredPage(
    val imageHash: String,
    val seriesId: String,
    val chapter: Int?,
    val page: Int?,
    val width: Int,
    val height: Int,
    val engine: String,
    val regions: List<Region>,
)

/** Result of editing a translation, mirroring the server's optimistic lock. */
sealed interface UpdateOutcome {
    data class Updated(val segment: Segment) : UpdateOutcome

    /** Somebody else wrote first: [segment] is the current server/local row, kept as it is. */
    data class Conflict(val segment: Segment?) : UpdateOutcome

    data object Missing : UpdateOutcome
}

/**
 * Local translation memory (Room) plus the sync bookkeeping it needs. The pipeline only talks to
 * this interface, so the whole OCR → cache → translate → store flow is unit-testable on the JVM.
 */
interface TranslationMemoryRepository {
    suspend fun cached(seriesId: String, sourceNorm: String): Segment?

    suspend fun savePage(page: StoredPage): List<Segment>

    suspend fun segment(id: Long): Segment?

    suspend fun updateTranslation(
        id: Long,
        translation: String,
        version: Int,
        editedBy: String = "",
    ): UpdateOutcome

    suspend fun listSegments(
        seriesId: String? = null,
        status: SegmentStatus? = null,
        limit: Int = 1000,
    ): List<Segment>

    suspend fun imageSizes(seriesId: String?): Map<String, CocoImage>

    suspend fun terms(seriesId: String?): List<Term>

    /** Rows waiting to be pushed to the server (edited or created on this device). */
    suspend fun pendingPush(limit: Int = 100): List<Segment>

    suspend fun markPushed(id: Long, remoteId: Long, version: Int, status: SegmentStatus)

    suspend fun markConflict(id: Long)

    /** Rows pulled from the server: matched on `remoteId`, local edits are not overwritten. */
    suspend fun mergeRemote(segments: List<Segment>)

    suspend fun mergeTerms(terms: List<Term>)

    /** Applies a `segment` SSE event, ignoring rows the user has edited locally. */
    suspend fun applyRemoteTranslation(remoteId: Long, translation: String, version: Int): Boolean
}
