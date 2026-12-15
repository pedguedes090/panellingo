package com.pedguedes.panellingo.core.export

import com.pedguedes.panellingo.core.model.Segment
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.add
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlin.math.round

/** Pixel size of an exported image, needed to turn normalised boxes into COCO pixel boxes. */
data class CocoImage(val hash: String, val width: Int, val height: Int)

/**
 * `coco.json` writer, mirroring `store.export_coco`: one image per `image_hash`, one annotation
 * per segment, `bbox` in pixels from the image size, and the translation stored as COCO
 * `attributes` so a dataset loader can recover it.
 */
object CocoExporter {
    fun build(segments: List<Segment>, images: Map<String, CocoImage> = emptyMap()): JsonObject {
        val usedImages = LinkedHashMap<String, JsonObject>()
        val annotations = ArrayList<JsonObject>()
        for (segment in segments) {
            val hash = segment.imageHash.ifEmpty { "segment-${segment.id}" }
            val known = images[hash]
            val width = known?.width ?: 0
            val height = known?.height ?: 0
            val image = usedImages.getOrPut(hash) {
                buildJsonObject {
                    put("id", usedImages.size + 1)
                    put("file_name", "$hash.png")
                    put("width", width)
                    put("height", height)
                    put("series_id", segment.seriesId)
                }
            }
            val imageId = (image["id"] as kotlinx.serialization.json.JsonPrimitive).content.toInt()
            val box = segment.box
            val pixelWidth = round2(box.w * width)
            val pixelHeight = round2(box.h * height)
            annotations.add(
                buildJsonObject {
                    put("id", annotations.size + 1)
                    put("image_id", imageId)
                    put("category_id", 1)
                    put("bbox", pixelBox(box.x * width, box.y * height, pixelWidth, pixelHeight))
                    put("area", round2(box.w * box.h * width * height))
                    put("iscrowd", 0)
                    put(
                        "attributes",
                        buildJsonObject {
                            put("source", segment.source)
                            put("translation", segment.translation)
                            put("status", segment.status.wire)
                            put("writing_direction", segment.writingDirection.wire)
                        },
                    )
                },
            )
        }
        return buildJsonObject {
            put(
                "info",
                buildJsonObject {
                    put("description", "Panellingo translation memory")
                    put("version", "1.0")
                },
            )
            put("licenses", JsonArray(emptyList()))
            put("images", buildJsonArray { usedImages.values.forEach { add(it) } })
            put("annotations", buildJsonArray { annotations.forEach { add(it) } })
            put(
                "categories",
                buildJsonArray {
                    addJsonObject {
                        put("id", 1)
                        put("name", "text")
                        put("supercategory", "translation")
                    }
                },
            )
        }
    }

    fun serialize(segments: List<Segment>, images: Map<String, CocoImage> = emptyMap()): String =
        JsonPrinter.pretty(build(segments, images))

    private fun pixelBox(x: Double, y: Double, w: Double, h: Double): JsonArray = buildJsonArray {
        add(round2(x))
        add(round2(y))
        add(w)
        add(h)
    }

    private fun round2(value: Double): Double = round(value * 100.0) / 100.0
}
