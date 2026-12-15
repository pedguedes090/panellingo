package com.pedguedes.panellingo.core.sync

import com.pedguedes.panellingo.core.model.Alignment
import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.DEFAULT_SERIES
import com.pedguedes.panellingo.core.model.Region
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.Term
import com.pedguedes.panellingo.core.model.WritingDirection
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Payload of an SSE `segment` event: `{"segment_id", "translation", "version"}`. */
data class SegmentEvent(
    val segmentId: Long,
    val translation: String,
    val version: Int,
)

/** Payload of an SSE `translated` event: `{"series_id", "image_hash", "segments"}`. */
data class TranslatedEvent(
    val seriesId: String = "",
    val imageHash: String = "",
    val segments: Int = 0,
)

/** Reply of `GET /v1/ping`. */
data class PingInfo(
    val ok: Boolean = false,
    val version: String = "",
    val engine: String = "",
    val postEdit: Boolean = false,
    val subscribers: Int = 0,
)

/** Reply of `POST /v1/translate`: page-level text plus one region per bubble. */
data class TranslateResult(
    val source: String = "",
    val translation: String = "",
    val engine: String = "",
    val cached: Boolean = false,
    val imageWidth: Int = 0,
    val imageHeight: Int = 0,
    val detectedLanguage: String = "",
    val regions: List<Region> = emptyList(),
    val timingsMs: Map<String, Double> = emptyMap(),
)

/**
 * Wire helpers for the server contract (`modules/translation/api/schemas.py`). Everything here is
 * plain Kotlin on JSON text so the shapes can be unit-tested on the JVM without Android or HTTP.
 */
object WireJson {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    fun parsePing(body: String): PingInfo {
        val obj = obj(body) ?: return PingInfo()
        return PingInfo(
            ok = obj.bool("ok"),
            version = obj.string("version"),
            engine = obj.string("engine"),
            postEdit = obj.bool("post_edit"),
            subscribers = obj.int("subscribers"),
        )
    }

    fun parseTranslateResponse(body: String): TranslateResult {
        val obj = obj(body) ?: return TranslateResult()
        val regions = (obj["regions"] as? JsonArray)
            ?.mapNotNull { it as? JsonObject }
            ?.map(::regionFromJson)
            ?: emptyList()
        val timings = (obj["timings_ms"] as? JsonObject)?.entries?.associate { (key, value) ->
            key to (value as? JsonPrimitive)?.content?.toDoubleOrNull().orZero()
        } ?: emptyMap()
        return TranslateResult(
            source = obj.string("source"),
            translation = obj.string("translation"),
            engine = obj.string("engine"),
            cached = obj.bool("cached"),
            imageWidth = obj.int("image_width"),
            imageHeight = obj.int("image_height"),
            detectedLanguage = obj.string("detected_language"),
            regions = regions,
            timingsMs = timings,
        )
    }

    fun parseSegments(body: String): List<Segment> {
        val obj = obj(body) ?: return emptyList()
        return (obj["segments"] as? JsonArray)
            ?.mapNotNull { it as? JsonObject }
            ?.mapNotNull(::segmentFromJson)
            ?: emptyList()
    }

    fun parseSegment(body: String): Segment? {
        val obj = obj(body) ?: return null
        val segment = obj["segment"] as? JsonObject ?: obj
        return segmentFromJson(segment)
    }

    fun parseTerms(body: String): List<Term> {
        val obj = obj(body) ?: return emptyList()
        return (obj["terms"] as? JsonArray)
            ?.mapNotNull { it as? JsonObject }
            ?.map { term ->
                Term(
                    id = (term["id"] as? JsonPrimitive)?.content?.toLongOrNull(),
                    seriesId = term.string("series_id"),
                    sourceTerm = term.string("source_term"),
                    targetTerm = term.string("target_term"),
                    pos = term.string("pos"),
                    notes = term.string("notes"),
                    aliases = (term["aliases"] as? JsonArray)
                        ?.mapNotNull { (it as? JsonPrimitive)?.content }
                        ?: emptyList(),
                )
            }
            ?: emptyList()
    }

    /** `POST /v1/translate` body; `image` is base64 (data URLs are accepted by the server too). */
    fun translateRequest(
        imageBase64: String,
        seriesId: String,
        chapter: Int? = null,
        page: Int? = null,
        pad: Double? = null,
    ): String = buildJsonObject {
        put("image", imageBase64)
        put("series_id", seriesId.ifBlank { DEFAULT_SERIES })
        put("chapter", chapter)
        put("page", page)
        put("pad", pad)
    }.toString()

    /** `PATCH /v1/segments/{id}` body: a stale `version` is answered with 409. */
    fun segmentPatch(translation: String, version: Int, editedBy: String = ""): String =
        buildJsonObject {
            put("translation", translation)
            put("version", version)
            put("edited_by", editedBy)
        }.toString()

    /** `POST /v1/refine` body: re-runs the AI post-edit over a series. */
    fun refineRequest(seriesId: String, chapter: Int? = null, force: Boolean = false): String =
        buildJsonObject {
            put("series_id", seriesId.ifBlank { DEFAULT_SERIES })
            put("chapter", chapter)
            put("force", force)
        }.toString()

    fun termRequest(term: Term): String = buildJsonObject {
        put("source_term", term.sourceTerm)
        put("target_term", term.targetTerm)
        put("series_id", term.seriesId)
        put("pos", term.pos)
        put("notes", term.notes)
        put("aliases", buildJsonArray { term.aliases.forEach { add(it) } })
    }.toString()

    /** Parses the data of an SSE `segment` event; null when the frame is not one. */
    fun parseSegmentEvent(data: String): SegmentEvent? {
        val obj = obj(data) ?: return null
        val segmentId = (obj["segment_id"] as? JsonPrimitive)?.content?.toLongOrNull() ?: return null
        return SegmentEvent(
            segmentId = segmentId,
            translation = obj.string("translation"),
            version = obj.int("version", 1),
        )
    }

    /** Parses the data of an SSE `translated` event. */
    fun parseTranslatedEvent(data: String): TranslatedEvent? {
        val obj = obj(data) ?: return null
        return TranslatedEvent(
            seriesId = obj.string("series_id"),
            imageHash = obj.string("image_hash"),
            segments = obj.int("segments"),
        )
    }

    fun boxToJson(box: Box): JsonObject = buildJsonObject {
        put("x", box.x)
        put("y", box.y)
        put("w", box.w)
        put("h", box.h)
        put("angle", box.angle)
    }

    /** Parses a stored `box_json` string; anything unusable degrades to [Box.EMPTY]. */
    fun boxFromJsonString(text: String): Box =
        boxFromJson(runCatching { json.parseToJsonElement(text) as? JsonObject }.getOrNull())

    fun boxFromJson(obj: JsonObject?): Box {
        if (obj == null) return Box.EMPTY
        return Box(
            x = obj.double("x"),
            y = obj.double("y"),
            w = obj.double("w"),
            h = obj.double("h"),
            angle = obj.double("angle"),
        )
    }

    fun regionFromJson(obj: JsonObject): Region = Region(
        id = (obj["id"] as? JsonPrimitive)?.content?.toLongOrNull(),
        source = obj.string("source"),
        translation = obj.string("translation"),
        box = boxFromJson(obj["box"] as? JsonObject),
        writingDirection = WritingDirection.fromWire(obj.stringOrNull("writing_direction")),
        alignment = Alignment.fromWire(obj.stringOrNull("alignment")),
        textColor = obj.stringOrNull("text_color"),
        backgroundColor = obj.stringOrNull("background_color"),
        status = SegmentStatus.fromWire(obj.stringOrNull("status")),
        version = obj.int("version", 1),
        cached = obj.bool("cached"),
        refined = obj.bool("refined"),
    )

    /**
     * Parses a segment row from `GET /v1/segments`, `PATCH /v1/segments/{id}` or an exported
     * JSONL line: the RPC shape names the text `source`, the export shape names it `source_raw`.
     */
    fun segmentFromJson(obj: JsonObject): Segment? {
        val box = boxFromJson(obj["box"] as? JsonObject)
        val source = obj.stringOrNull("source_raw") ?: obj.stringOrNull("source") ?: ""
        val translation = obj.stringOrNull("translation") ?: ""
        if (box.isEmpty && source.isBlank() && translation.isBlank()) return null
        return Segment(
            id = (obj["id"] as? JsonPrimitive)?.content?.toLongOrNull() ?: 0L,
            remoteId = (obj["id"] as? JsonPrimitive)?.content?.toLongOrNull(),
            imageHash = obj.string("image_hash"),
            seriesId = obj.stringOrNull("series_id")?.ifBlank { DEFAULT_SERIES } ?: DEFAULT_SERIES,
            chapter = (obj["chapter"] as? JsonPrimitive)?.content?.toIntOrNull(),
            page = (obj["page"] as? JsonPrimitive)?.content?.toIntOrNull(),
            ord = obj.int("ord"),
            box = box,
            source = source,
            translation = translation,
            engine = obj.string("engine"),
            writingDirection = WritingDirection.fromWire(obj.stringOrNull("writing_direction")),
            alignment = Alignment.fromWire(obj.stringOrNull("alignment")),
            textColor = obj.stringOrNull("text_color"),
            backgroundColor = obj.stringOrNull("background_color"),
            status = SegmentStatus.fromWire(obj.stringOrNull("status")),
            version = obj.int("version", 1),
            createdAt = obj.string("created_at"),
            updatedAt = obj.string("updated_at"),
        )
    }

    private fun obj(body: String): JsonObject? =
        runCatching { json.parseToJsonElement(body) as? JsonObject }.getOrNull()

    private fun JsonObject.string(name: String): String = stringOrNull(name) ?: ""

    private fun JsonObject.stringOrNull(name: String): String? =
        (this[name] as? JsonPrimitive)?.takeIf { it.isString }?.content

    private fun JsonObject.double(name: String): Double =
        (this[name] as? JsonPrimitive)?.content?.toDoubleOrNull() ?: 0.0

    private fun JsonObject.int(name: String, fallback: Int = 0): Int =
        (this[name] as? JsonPrimitive)?.content?.toIntOrNull() ?: fallback

    private fun JsonObject.bool(name: String): Boolean =
        (this[name] as? JsonPrimitive)?.content?.toBooleanStrictOrNull() ?: false

    private fun Double?.orZero(): Double = this ?: 0.0
}
