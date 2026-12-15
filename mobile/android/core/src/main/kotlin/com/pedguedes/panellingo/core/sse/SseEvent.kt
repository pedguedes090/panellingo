package com.pedguedes.panellingo.core.sse

/** One dispatched `text/event-stream` frame. */
data class SseEvent(
    val event: String,
    val data: String,
    val id: String? = null,
    val retry: Long? = null,
) {
    val isKeepalive: Boolean get() = event == "ping"
}
