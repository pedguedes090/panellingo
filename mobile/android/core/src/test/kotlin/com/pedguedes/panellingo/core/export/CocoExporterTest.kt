package com.pedguedes.panellingo.core.export

import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CocoExporterTest {
    private val parser = Json { ignoreUnknownKeys = true; isLenient = true }

    private fun segment(id: Long, hash: String, x: Double, y: Double, ord: Int) = Segment(
        id = id,
        imageHash = hash,
        seriesId = "series-a",
        chapter = 1,
        page = 2,
        ord = ord,
        box = Box(x = x, y = y, w = 0.5, h = 0.25),
        source = "こんにちは",
        translation = "Xin chào",
        status = SegmentStatus.CONFIRMED,
        writingDirection = com.pedguedes.panellingo.core.model.WritingDirection.VERTICAL,
    )

    @Test
    fun `bbox is scaled by the image size`() {
        val images = mapOf("hash-a" to CocoImage("hash-a", 800, 1200))
        val coco = CocoExporter.build(listOf(segment(1, "hash-a", 0.25, 0.5, 0)), images)

        val annotation = coco["annotations"]!!.jsonArray[0].jsonObject
        val bbox = annotation["bbox"]!!.jsonArray.map { it.jsonPrimitive.content.toDouble() }

        assertEquals(listOf(200.0, 600.0, 400.0, 300.0), bbox)
        assertEquals(120000.0, annotation["area"]!!.jsonPrimitive.content.toDouble(), 1e-6)
        assertEquals(1, annotation["image_id"]!!.jsonPrimitive.content.toInt())
        assertEquals(1, annotation["category_id"]!!.jsonPrimitive.content.toInt())
        assertEquals(0, annotation["iscrowd"]!!.jsonPrimitive.content.toInt())
        assertEquals("Xin chào", annotation["attributes"]!!.jsonObject["translation"]!!.jsonPrimitive.content)
        assertEquals("confirmed", annotation["attributes"]!!.jsonObject["status"]!!.jsonPrimitive.content)
        assertEquals(
            "vertical",
            annotation["attributes"]!!.jsonObject["writing_direction"]!!.jsonPrimitive.content,
        )
    }

    @Test
    fun `one image record per hash and annotations keep their order`() {
        val images = mapOf(
            "hash-a" to CocoImage("hash-a", 800, 1200),
            "hash-b" to CocoImage("hash-b", 400, 600),
        )
        val coco = CocoExporter.build(
            listOf(
                segment(1, "hash-a", 0.1, 0.1, 0),
                segment(2, "hash-b", 0.2, 0.2, 1),
                segment(3, "hash-a", 0.3, 0.3, 2),
            ),
            images,
        )

        val exported = coco["images"]!!.jsonArray.map { it.jsonObject }
        assertEquals(2, exported.size)
        assertEquals("hash-a.png", exported[0]["file_name"]!!.jsonPrimitive.content)
        assertEquals(800, exported[0]["width"]!!.jsonPrimitive.content.toInt())
        assertEquals(1, exported[0]["id"]!!.jsonPrimitive.content.toInt())
        assertEquals(2, exported[1]["id"]!!.jsonPrimitive.content.toInt())

        val annotations = coco["annotations"]!!.jsonArray.map { it.jsonObject }
        assertEquals(3, annotations.size)
        assertEquals(listOf(1, 2, 1), annotations.map { it["image_id"]!!.jsonPrimitive.content.toInt() })
        assertEquals(listOf(1, 2, 3), annotations.map { it["id"]!!.jsonPrimitive.content.toInt() })
    }

    @Test
    fun `unknown image sizes fall back to zero and a synthetic hash`() {
        val coco = CocoExporter.build(listOf(segment(42, "", 0.5, 0.5, 0)))

        val image = coco["images"]!!.jsonArray[0].jsonObject
        assertEquals("segment-42.png", image["file_name"]!!.jsonPrimitive.content)
        assertEquals(0, image["width"]!!.jsonPrimitive.content.toInt())
        val bbox = coco["annotations"]!!.jsonArray[0].jsonObject["bbox"]!!.jsonArray
        assertEquals(0.0, bbox[0].jsonPrimitive.content.toDouble(), 1e-9)
    }

    @Test
    fun `document has the coco skeleton`() {
        val coco = CocoExporter.build(emptyList(), emptyMap())

        assertTrue(coco.containsKey("info"))
        assertEquals("Panellingo translation memory", coco["info"]!!.jsonObject["description"]!!.jsonPrimitive.content)
        assertEquals(0, (coco["licenses"] as JsonArray).size)
        assertEquals(0, (coco["images"] as JsonArray).size)
        assertEquals(0, (coco["annotations"] as JsonArray).size)
        val category = coco["categories"]!!.jsonArray[0].jsonObject
        assertEquals("text", category["name"]!!.jsonPrimitive.content)
        assertEquals("translation", category["supercategory"]!!.jsonPrimitive.content)
    }

    @Test
    fun `serialised document is pretty-printed and reparsable`() {
        val text = CocoExporter.serialize(
            listOf(segment(1, "hash-a", 0.25, 0.5, 0)),
            mapOf("hash-a" to CocoImage("hash-a", 800, 1200)),
        )

        assertTrue(text.startsWith("{\n  \"info\": {\n    \"description\""))
        assertTrue(text.endsWith("}"))
        val parsed = parser.parseToJsonElement(text) as JsonObject
        assertEquals(1, (parsed["annotations"] as JsonArray).size)
    }
}
