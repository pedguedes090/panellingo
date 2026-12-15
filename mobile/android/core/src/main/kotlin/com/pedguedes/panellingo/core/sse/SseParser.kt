package com.pedguedes.panellingo.core.sse

/**
 * Incremental `text/event-stream` parser (WHATWG event-stream rules, enough of them for the
 * server's `event: X` + `data: {...}` frames). Chunks arrive split anywhere — mid-line, between
 * CR and LF, several frames at a time — so the parser buffers unfinished lines and joins
 * multi-line `data:` fields with `\n`.
 */
class SseParser {
    private val lineBuffer = StringBuilder()
    private val dataLines = ArrayList<String>()
    private var event: String? = null
    private var lastEventId: String? = null
    private var retry: Long? = null
    private var swallowLeadingLf = false

    /** Last `id:` field seen; the server does not send one but proxies may. */
    val lastId: String? get() = lastEventId

    /** Feeds one decoded chunk and returns every frame it completed. */
    fun feed(chunk: String): List<SseEvent> {
        val completed = ArrayList<SseEvent>()
        lineBuffer.append(chunk)
        if (swallowLeadingLf) {
            // The previous chunk ended on the CR of a CRLF pair: this LF is part of it.
            if (lineBuffer.isNotEmpty() && lineBuffer[0] == '\n') lineBuffer.delete(0, 1)
            swallowLeadingLf = false
        }
        var start = 0
        while (start < lineBuffer.length) {
            val character = lineBuffer[start]
            if (character != '\n' && character != '\r') {
                start += 1
                continue
            }
            var consumed = start + 1
            if (character == '\r') {
                if (consumed < lineBuffer.length) {
                    if (lineBuffer[consumed] == '\n') consumed += 1
                } else {
                    swallowLeadingLf = true
                }
            }
            val line = lineBuffer.substring(0, start)
            lineBuffer.delete(0, consumed)
            handleLine(line, completed)
            start = 0
        }
        return completed
    }

    /** Dispatches a frame the stream left unterminated, then clears all state. */
    fun finish(): List<SseEvent> {
        val completed = ArrayList<SseEvent>()
        if (lineBuffer.isNotEmpty()) {
            val line = lineBuffer.toString()
            lineBuffer.setLength(0)
            handleLine(line, completed)
        }
        dispatch(completed)
        reset()
        return completed
    }

    fun reset() {
        lineBuffer.setLength(0)
        dataLines.clear()
        event = null
        lastEventId = null
        retry = null
        swallowLeadingLf = false
    }

    private fun handleLine(line: String, completed: MutableList<SseEvent>) {
        if (line.isEmpty()) {
            dispatch(completed)
            return
        }
        if (line.startsWith(":")) return // comment / keepalive padding
        val colon = line.indexOf(':')
        val field: String
        val rawValue: String
        if (colon < 0) {
            field = line
            rawValue = ""
        } else {
            field = line.substring(0, colon)
            rawValue = line.substring(colon + 1)
        }
        val value = if (rawValue.startsWith(" ")) rawValue.substring(1) else rawValue
        when (field) {
            "event" -> event = value
            "data" -> dataLines.add(value)
            "id" -> if (!value.contains('\u0000')) lastEventId = value
            "retry" -> value.toLongOrNull()?.let { if (it >= 0) retry = it }
        }
    }

    private fun dispatch(completed: MutableList<SseEvent>) {
        if (dataLines.isEmpty()) {
            // A blank "event: x" block carries nothing; drop the pending type like the spec does.
            event = null
            retry = null
            return
        }
        completed.add(
            SseEvent(
                event = event ?: "message",
                data = dataLines.joinToString("\n"),
                id = lastEventId,
                retry = retry,
            ),
        )
        dataLines.clear()
        event = null
        retry = null
    }
}
