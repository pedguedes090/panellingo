package com.pedguedes.panellingo.core.sync

import com.pedguedes.panellingo.core.model.Alignment
import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.Term
import com.pedguedes.panellingo.core.model.WritingDirection
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WireJsonTest {
    private val parser = Json { ignoreUnknownKeys = true; isLenient = true }

    @Test
    fun `translate response parses regions, geometry and timings`() {
        val body = """
            {
              "source": "こんにちは\n元気?",
              "translation": "Xin chào\nKhoẻ chứ?",
              "engine": "lens",
              "cached": false,
              "image_width": 800,
              "image_height": 1200,
              "detected_language": "ja",
              "regions": [
                {
                  "id": 12,
                  "source": "こんにちは",
                  "translation": "Xin chào",
                  "box": {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.1, "angle": -2.5},
                  "writing_direction": "vertical",
                  "alignment": "center",
                  "text_color": "#ffffff",
                  "background_color": "#101010",
                  "status": "refined",
                  "version": 3,
                  "cached": false,
                  "refined": true
                }
              ],
              "timings_ms": {"ocr": 390.5, "post_edit": 516}
            }
        """.trimIndent()

        val result = WireJson.parseTranslateResponse(body)

        assertEquals("こんにちは\n元気?", result.source)
        assertEquals("lens", result.engine)
        assertFalse(result.cached)
        assertEquals(800, result.imageWidth)
        assertEquals(1200, result.imageHeight)
        assertEquals("ja", result.detectedLanguage)
        assertEquals(390.5, result.timingsMs["ocr"]!!, 1e-9)
        assertEquals(516.0, result.timingsMs["post_edit"]!!, 1e-9)

        val region = result.regions.single()
        assertEquals(12L, region.id)
        assertEquals("Xin chào", region.translation)
        assertEquals(Box(0.1, 0.2, 0.3, 0.1, -2.5), region.box)
        assertEquals(WritingDirection.VERTICAL, region.writingDirection)
        assertEquals(Alignment.CENTER, region.alignment)
        assertEquals("#ffffff", region.textColor)
        assertEquals(SegmentStatus.REFINED, region.status)
        assertEquals(3, region.version)
        assertTrue(region.refined)
    }

    @Test
    fun `empty or broken bodies degrade to defaults`() {
        assertEquals(PingInfo(), WireJson.parsePing("not json"))
        assertEquals(TranslateResult(), WireJson.parseTranslateResponse(""))
        assertTrue(WireJson.parseSegments("{}").isEmpty())
        assertTrue(WireJson.parseTerms("<html>").isEmpty())
        assertNull(WireJson.parseSegment("{}"))
    }

    @Test
    fun `segments list parses rows in the server shape`() {
        val body = """
            {"segments": [
              {"id": 3, "image_hash": "abc", "series_id": "s1", "chapter": 2, "page": 7, "ord": 1,
               "box": {"x": 0.0, "y": 0.25, "w": 1.0, "h": 0.5, "angle": 0.0},
               "source": "テスト", "translation": "kiểm thử", "engine": "lens",
               "writing_direction": "vertical", "alignment": "left", "status": "confirmed",
               "version": 5, "updated_at": "2024-05-02 11:22:33"}
            ]}
        """.trimIndent()

        val segment = WireJson.parseSegments(body).single()

        assertEquals(3L, segment.id)
        assertEquals(3L, segment.remoteId)
        assertEquals("abc", segment.imageHash)
        assertEquals("s1", segment.seriesId)
        assertEquals(2, segment.chapter)
        assertEquals(7, segment.page)
        assertEquals(1, segment.ord)
        assertEquals("テスト", segment.source)
        assertEquals("テスト", segment.sourceNorm)
        assertEquals("kiểm thử", segment.translation)
        assertEquals(WritingDirection.VERTICAL, segment.writingDirection)
        assertEquals(SegmentStatus.CONFIRMED, segment.status)
        assertEquals(5, segment.version)
        assertEquals("2024-05-02 11:22:33", segment.updatedAt)
    }

    @Test
    fun `single segment response is unwrapped`() {
        val body = """{"segment": {"id": 9, "box": {"x": 0.1, "y": 0.1, "w": 0.1, "h": 0.1},
            "source": "a", "translation": "b", "version": 2, "status": "confirmed"}}"""

        val segment = WireJson.parseSegment(body)!!
        assertEquals(9L, segment.remoteId)
        assertEquals(2, segment.version)
        assertEquals(SegmentStatus.CONFIRMED, segment.status)
    }

    @Test
    fun `terms parse with aliases`() {
        val body = """
            {"terms": [
              {"id": 4, "series_id": "s1", "source_term": "勇者", "target_term": "dũng giả",
               "pos": "noun", "notes": "", "aliases": ["ヒーロー"]}
            ]}
        """.trimIndent()

        val term = WireJson.parseTerms(body).single()

        assertEquals(4L, term.id)
        assertEquals("勇者", term.sourceTerm)
        assertEquals("dũng giả", term.targetTerm)
        assertEquals(listOf("ヒーロー"), term.aliases)
    }

    @Test
    fun `ping parses engine and subscriber count`() {
        val info = WireJson.parsePing(
            """{"ok": true, "version": "1.1.0", "engine": "lens", "post_edit": true, "subscribers": 2}""",
        )

        assertTrue(info.ok)
        assertEquals("1.1.0", info.version)
        assertEquals("lens", info.engine)
        assertTrue(info.postEdit)
        assertEquals(2, info.subscribers)
    }

    @Test
    fun `translate request body carries the image and page scoping`() {
        val body = WireJson.translateRequest(
            imageBase64 = "aGVsbG8=",
            seriesId = "series-a",
            chapter = 4,
            page = 12,
            pad = 1.5,
        )
        val obj = parser.parseToJsonElement(body).jsonObject

        assertEquals("aGVsbG8=", obj["image"]!!.jsonPrimitive.content)
        assertEquals("series-a", obj["series_id"]!!.jsonPrimitive.content)
        assertEquals(4, obj["chapter"]!!.jsonPrimitive.content.toInt())
        assertEquals(12, obj["page"]!!.jsonPrimitive.content.toInt())
        assertEquals(1.5, obj["pad"]!!.jsonPrimitive.content.toDouble(), 1e-9)

        val minimal = parser.parseToJsonElement(WireJson.translateRequest("aGVsbG8=", "  ")).jsonObject
        assertEquals("default", minimal["series_id"]!!.jsonPrimitive.content)
        assertEquals("null", minimal["chapter"].toString())
    }

    @Test
    fun `patch and term bodies match the server schemas`() {
        val patch = parser.parseToJsonElement(WireJson.segmentPatch("bản dịch", 7, "phone")).jsonObject
        assertEquals("bản dịch", patch["translation"]!!.jsonPrimitive.content)
        assertEquals(7, patch["version"]!!.jsonPrimitive.content.toInt())
        assertEquals("phone", patch["edited_by"]!!.jsonPrimitive.content)

        val term = parser.parseToJsonElement(
            WireJson.termRequest(
                Term(
                    seriesId = "s1",
                    sourceTerm = "勇者",
                    targetTerm = "dũng giả",
                    pos = "noun",
                    aliases = listOf("ヒーロー", "ゆうしゃ"),
                ),
            ),
        ).jsonObject
        assertEquals("勇者", term["source_term"]!!.jsonPrimitive.content)
        assertEquals(2, term["aliases"]!!.jsonArray.size)
        assertEquals("ヒーロー", term["aliases"]!!.jsonArray[0].jsonPrimitive.content)
    }

    @Test
    fun `refine body scopes the series and can force a rerun`() {
        val body = parser.parseToJsonElement(
            WireJson.refineRequest("series-a", chapter = 5, force = true),
        ).jsonObject

        assertEquals("series-a", body["series_id"]!!.jsonPrimitive.content)
        assertEquals(5, body["chapter"]!!.jsonPrimitive.content.toInt())
        assertEquals(true, body["force"]!!.jsonPrimitive.content.toBoolean())

        val bare = parser.parseToJsonElement(WireJson.refineRequest("  ")).jsonObject
        assertEquals("default", bare["series_id"]!!.jsonPrimitive.content)
        assertEquals("null", bare["chapter"].toString())
        assertEquals("false", bare["force"]!!.jsonPrimitive.content)
    }

    @Test
    fun `sse event payloads parse`() {
        val segment = WireJson.parseSegmentEvent(
            """{"segment_id": 12, "translation": "bản mới", "version": 4}""",
        )!!
        assertEquals(12L, segment.segmentId)
        assertEquals("bản mới", segment.translation)
        assertEquals(4, segment.version)

        val translated = WireJson.parseTranslatedEvent(
            """{"series_id": "s1", "image_hash": "abc", "segments": 7}""",
        )!!
        assertEquals("s1", translated.seriesId)
        assertEquals(7, translated.segments)

        assertNull(WireJson.parseSegmentEvent("{}"))
        assertNull(WireJson.parseSegmentEvent("nope"))
        assertNull(WireJson.parseTranslatedEvent(""))
    }

    @Test
    fun `box json round-trips`() {
        val box = Box(x = 0.1, y = 0.2, w = 0.3, h = 0.4, angle = -7.25)
        val encoded = WireJson.boxToJson(box)

        assertEquals(box, WireJson.boxFromJson(encoded))
        assertEquals(box, WireJson.boxFromJson(parser.parseToJsonElement(encoded.toString()) as JsonObject))
        assertEquals(Box.EMPTY, WireJson.boxFromJson(null))
    }
}
