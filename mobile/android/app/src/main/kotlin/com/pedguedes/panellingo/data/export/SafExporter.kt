package com.pedguedes.panellingo.data.export

import android.content.ContentResolver
import android.net.Uri
import com.pedguedes.panellingo.core.export.CocoExporter
import com.pedguedes.panellingo.core.export.ExportFilter
import com.pedguedes.panellingo.core.export.JsonlExporter
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.domain.TranslationMemoryRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException

/** Export formats the Storage Access Framework dialog offers. */
enum class ExportFormat(val mimeType: String, val extension: String, val label: String) {
    JSONL("application/x-ndjson", "jsonl", "JSONL"),
    COCO("application/json", "json", "COCO"),
}

/**
 * Writes an export to the document the user picked with `ACTION_CREATE_DOCUMENT`: same JSONL rows
 * and the same COCO skeleton as `panellingo dataset` / `GET /v1/export`, because both sides use the
 * serialisers in `:core`.
 */
class SafExporter(
    private val resolver: ContentResolver,
    private val memory: TranslationMemoryRepository,
) {
    suspend fun exportLocal(uri: Uri, format: ExportFormat, seriesId: String?, status: SegmentStatus?) {
        val segments = ExportFilter(seriesId = seriesId, status = status)
            .apply(memory.listSegments(seriesId, status, limit = 100_000))
        val text = when (format) {
            ExportFormat.JSONL -> JsonlExporter.serialize(segments)
            ExportFormat.COCO -> CocoExporter.serialize(segments, memory.imageSizes(seriesId))
        }
        write(uri, text)
    }

    suspend fun write(uri: Uri, text: String) = withContext(Dispatchers.IO) {
        val stream = resolver.openOutputStream(uri, "wt") ?: throw IOException("cannot write to $uri")
        stream.use { it.write(text.toByteArray(Charsets.UTF_8)) }
    }
}
