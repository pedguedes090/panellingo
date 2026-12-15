package com.pedguedes.panellingo.core.export

import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus

/** Applies the `series_id` / `status` filters that `/v1/export` and `:app` export share. */
data class ExportFilter(val seriesId: String? = null, val status: SegmentStatus? = null) {
    fun apply(segments: List<Segment>): List<Segment> = segments.filter { segment ->
        val seriesOk = seriesId.isNullOrBlank() || segment.seriesId == seriesId
        val statusOk = status == null || segment.status == status
        seriesOk && statusOk
    }
}
