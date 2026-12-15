package com.pedguedes.panellingo.core.export

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Test

class JsonPrinterTest {
    private val nested = buildJsonObject {
        put("name", "chào \"bạn\"")
        put("count", 3)
        put("missing", JsonNull)
        put("flag", true)
        put(
            "items",
            buildJsonArray {
                add(
                    buildJsonObject {
                        put("x", 1.5)
                        put("y", -2)
                    },
                )
                add("text")
            },
        )
        put("empty", JsonArray(emptyList()))
        put("nothing", buildJsonObject { })
    }

    @Test
    fun `compact output matches python json dumps separators`() {
        assertEquals(
            "{\"name\": \"chào \\\"bạn\\\"\", \"count\": 3, \"missing\": null, \"flag\": true, " +
                "\"items\": [{\"x\": 1.5, \"y\": -2}, \"text\"], \"empty\": [], \"nothing\": {}}",
            JsonPrinter.compact(nested),
        )
    }

    @Test
    fun `pretty output uses two-space indentation like json dumps`() {
        val expected = """
            {
              "name": "chào \"bạn\"",
              "count": 3,
              "missing": null,
              "flag": true,
              "items": [
                {
                  "x": 1.5,
                  "y": -2
                },
                "text"
              ],
              "empty": [],
              "nothing": {}
            }
        """.trimIndent()

        assertEquals(expected, JsonPrinter.pretty(nested))
    }

    @Test
    fun `strings keep unicode and escape control characters`() {
        val element = buildJsonObject {
            put("text", "line1\nline2\ttab\\slash")
            put("japanese", "こんにちは")
        }
        val compact = JsonPrinter.compact(element)

        assertEquals("{\"text\": \"line1\\nline2\\ttab\\\\slash\", \"japanese\": \"こんにちは\"}", compact)
    }

    @Test
    fun `primitives print without nesting`() {
        assertEquals("\"a\"", JsonPrinter.compact(JsonPrimitive("a")))
        assertEquals("12", JsonPrinter.compact(JsonPrimitive(12)))
        assertEquals("[]", JsonPrinter.pretty(JsonArray(emptyList())))
        assertEquals("{}", JsonPrinter.pretty(JsonObject(emptyMap())))
    }
}
