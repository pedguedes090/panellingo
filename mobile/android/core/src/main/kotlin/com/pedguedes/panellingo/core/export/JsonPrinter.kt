package com.pedguedes.panellingo.core.export

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * JSON text writer with the same separators Python's `json.dumps` uses, so the files this app
 * writes are byte-comparable with what `GET /v1/export` returns for the same rows:
 * `{"a": 1, "b": 2}` compact, and `json.dumps(..., indent=2)` for the COCO document.
 */
object JsonPrinter {
    fun compact(element: JsonElement): String = StringBuilder().also { write(it, element, false, 0) }.toString()

    fun pretty(element: JsonElement, indent: String = "  "): String =
        StringBuilder().also { write(it, element, true, 0, indent) }.toString()

    private fun write(
        out: StringBuilder,
        element: JsonElement,
        pretty: Boolean,
        level: Int,
        indent: String = "  ",
    ) {
        when (element) {
            is JsonPrimitive -> out.append(escape(element))
            is JsonArray -> writeArray(out, element, pretty, level, indent)
            is JsonObject -> writeObject(out, element, pretty, level, indent)
        }
    }

    private fun writeArray(
        out: StringBuilder,
        array: JsonArray,
        pretty: Boolean,
        level: Int,
        indent: String,
    ) {
        if (array.isEmpty()) {
            out.append("[]")
            return
        }
        out.append('[')
        array.forEachIndexed { index, item ->
            if (index > 0) out.append(if (pretty) "," else ", ")
            if (pretty) {
                out.append('\n').append(indent.repeat(level + 1))
            }
            write(out, item, pretty, level + 1, indent)
        }
        if (pretty) out.append('\n').append(indent.repeat(level))
        out.append(']')
    }

    private fun writeObject(
        out: StringBuilder,
        obj: JsonObject,
        pretty: Boolean,
        level: Int,
        indent: String,
    ) {
        if (obj.isEmpty()) {
            out.append("{}")
            return
        }
        out.append('{')
        var index = 0
        for ((key, value) in obj) {
            if (index > 0) out.append(if (pretty) "," else ", ")
            if (pretty) {
                out.append('\n').append(indent.repeat(level + 1))
            }
            out.append(JsonPrimitive(key).toString()).append(": ")
            write(out, value, pretty, level + 1, indent)
            index += 1
        }
        if (pretty) out.append('\n').append(indent.repeat(level))
        out.append('}')
    }

    /** `JsonPrimitive.toString()` already quoted and escaped strings; anything else is a literal. */
    private fun escape(primitive: JsonPrimitive): String = primitive.toString()
}
