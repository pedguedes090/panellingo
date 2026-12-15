package com.pedguedes.panellingo.core.tm

import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus

/**
 * Picks the translation to reuse for a line. The server orders candidates by
 * `(series_id = ?) DESC, (status = 'confirmed') DESC, updated_at DESC`, and the client has to
 * agree with it or the two surfaces disagree about which translation a bubble shows.
 */
object TmLookup {
    fun ranking(seriesId: String): Comparator<Segment> =
        compareByDescending<Segment> { it.seriesId == seriesId }
            .thenByDescending { it.status == SegmentStatus.CONFIRMED }
            .thenByDescending { it.updatedAt }
            .thenByDescending { it.version }

    /**
     * Best reusable translation for [sourceNorm] within [seriesId], or null when nothing usable
     * is stored. Rows without a translation are skipped: reusing an empty string is not a hit.
     */
    fun pickBest(seriesId: String, sourceNorm: String, candidates: Iterable<Segment>): Segment? {
        if (sourceNorm.isEmpty()) return null
        return candidates
            .filter { it.sourceNorm == sourceNorm && it.translation.isNotBlank() }
            .sortedWith(ranking(seriesId))
            .firstOrNull()
    }

    /** Groups rows by cache key so a page of OCR regions can be resolved in one pass. */
    fun indexByKey(segments: Iterable<Segment>): Map<TmKey, List<Segment>> =
        segments.groupBy { it.key }
}
