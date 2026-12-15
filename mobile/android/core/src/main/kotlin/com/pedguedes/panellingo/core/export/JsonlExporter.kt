package com.pedguedes.panellingo.core.export

import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.sync.WireJson
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * `pairs.jsonl` writer: one segment per line with the field set `GET /v1/export?format=jsonl`
 * emits (`_SEGMENT_FIELDS` plus the parsed `box`, which the server appends last).
 * `source_norm` is derived on the server and therefore never written.
 */
object JsonlExporter {
    private val parser = Json { ignoreUnknownKeys = true; isLenient = true }

    fun serialize(segments: List<Segment>, trailingNewline: Boolean = true): String {
        val body = segments.joinToString("\n") { JsonPrinter.compact(row(it)) }
        return if (trailingNewline && body.isNotEmpty()) "$body\n" else body
    }

    fun row(segment: Segment): JsonObject = buildJsonObject {
        put("id", segment.id)
        put("image_hash", segment.imageHash)
        put("series_id", segment.seriesId)
        put("chapter", segment.chapter)
        put("page", segment.page)
        put("ord", segment.ord)
        put("source_raw", segment.source)
        put("translation", segment.translation)
        put("engine", segment.engine)
        put("writing_direction", segment.writingDirection.wire)
        put("alignment", segment.alignment.wire)
        put("text_color", segment.textColor)
        put("background_color", segment.backgroundColor)
        put("status", segment.status.wire)
        put("version", segment.version)
        put("created_at", segment.createdAt)
        put("updated_at", segment.updatedAt)
        put("box", WireJson.boxToJson(segment.box))
    }

    /** Reads one exported line back; used by the import path and by tests. */
    fun parseLine(line: String): Segment? {
        val trimmed = line.trim()
        if (trimmed.isEmpty()) return null
        val obj = runCatching { parser.parseToJsonElement(trimmed) as JsonObject }.getOrNull() ?: return null
        return WireJson.segmentFromJson(obj)
    }

    /** Parses a whole document, skipping blank or malformed lines. */
    fun parse(document: String): List<Segment> =
        document.lineSequence().mapNotNull { parseLine(it) }.toList()
}
