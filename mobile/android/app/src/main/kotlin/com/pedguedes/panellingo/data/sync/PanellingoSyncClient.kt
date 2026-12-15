package com.pedguedes.panellingo.data.sync

import android.util.Base64
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.Term
import com.pedguedes.panellingo.core.sse.SseEvent
import com.pedguedes.panellingo.core.sse.SseParser
import com.pedguedes.panellingo.core.sync.PingInfo
import com.pedguedes.panellingo.core.sync.TranslateResult
import com.pedguedes.panellingo.core.sync.WireJson
import com.pedguedes.panellingo.data.settings.SettingsStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.io.InputStreamReader
import java.util.concurrent.TimeUnit

/** Outcome of a `PATCH /v1/segments/{id}`, including the optimistic-lock rejection. */
sealed interface PatchResult {
    data class Updated(val segment: Segment?) : PatchResult

    /** HTTP 409: somebody else wrote first; the caller keeps its own text and flags it. */
    data object Conflict : PatchResult

    data class Failed(val message: String) : PatchResult
}

/**
 * HTTP client for the Panellingo server. Every shape comes from `core.sync.WireJson`, so the JSON
 * contract is unit-tested on the JVM and this class only adds transport, status codes and SSE.
 * The server is optional: the app is fully usable with no server configured.
 */
class PanellingoSyncClient(
    private val settings: SettingsStore,
    private val client: OkHttpClient = defaultClient(),
) {
    private val jsonMedia = "application/json; charset=utf-8".toMediaType()

    suspend fun ping(): PingInfo = withContext(Dispatchers.IO) {
        WireJson.parsePing(execute(Request.Builder().url(url("/v1/ping")).get().build()))
    }

    suspend fun translate(
        imageBytes: ByteArray,
        seriesId: String,
        chapter: Int? = null,
        page: Int? = null,
        pad: Double? = null,
    ): TranslateResult = withContext(Dispatchers.IO) {
        val body = WireJson.translateRequest(
            imageBase64 = Base64.encodeToString(imageBytes, Base64.NO_WRAP),
            seriesId = seriesId,
            chapter = chapter,
            page = page,
            pad = pad,
        )
        WireJson.parseTranslateResponse(
            execute(
                Request.Builder().url(url("/v1/translate")).post(body.toRequestBody(jsonMedia)).build(),
            ),
        )
    }

    suspend fun segments(
        seriesId: String?,
        chapter: Int? = null,
        since: String? = null,
        limit: Int = 1000,
    ): List<Segment> = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(
                url(
                    "/v1/segments",
                    listOf(
                        "series_id" to seriesId,
                        "chapter" to chapter?.toString(),
                        "since" to since,
                        "limit" to limit.toString(),
                    ),
                ),
            )
            .get()
            .build()
        WireJson.parseSegments(execute(request))
    }

    suspend fun patchSegment(
        remoteId: Long,
        translation: String,
        version: Int,
        editedBy: String = "android",
    ): PatchResult = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(url("/v1/segments/$remoteId"))
            .patch(WireJson.segmentPatch(translation, version, editedBy).toRequestBody(jsonMedia))
            .build()
        client.newCall(request).execute().use { response ->
            when {
                response.code == 409 -> PatchResult.Conflict
                response.isSuccessful -> PatchResult.Updated(
                    WireJson.parseSegment(response.body?.string().orEmpty()),
                )
                else -> PatchResult.Failed("HTTP ${response.code}")
            }
        }
    }

    suspend fun terms(seriesId: String?): List<Term> = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(url("/v1/terms", listOf("series_id" to seriesId)))
            .get()
            .build()
        WireJson.parseTerms(execute(request))
    }

    suspend fun addTerm(term: Term): Long? = withContext(Dispatchers.IO) {
        val response = execute(
            Request.Builder()
                .url(url("/v1/terms"))
                .post(WireJson.termRequest(term).toRequestBody(jsonMedia))
                .build(),
        )
        Regex("\"id\"\\s*:\\s*(\\d+)").find(response)?.groupValues?.get(1)?.toLongOrNull()
    }

    suspend fun refine(seriesId: String, chapter: Int? = null, force: Boolean = false): String =
        withContext(Dispatchers.IO) {
            val body = WireJson.refineRequest(seriesId, chapter, force)
            execute(Request.Builder().url(url("/v1/refine")).post(body.toRequestBody(jsonMedia)).build())
        }

    /** `GET /v1/export?format=jsonl|coco`, ready to be written to a SAF document. */
    suspend fun exportText(format: String, seriesId: String?, status: String? = null): String =
        withContext(Dispatchers.IO) {
            val request = Request.Builder()
                .url(
                    url(
                        "/v1/export",
                        listOf("format" to format, "series_id" to seriesId, "status" to status),
                    ),
                )
                .get()
                .build()
            execute(request)
        }

    /**
     * `GET /v1/events` subscription. Long-lived: cancel the collecting coroutine to hang up.
     * Keepalives arrive as `ping` frames every ~20 s, which is also how a dead server is noticed.
     */
    fun events(): Flow<SseEvent> = flow {
        val request = Request.Builder()
            .url(url("/v1/events"))
            .header("Accept", "text/event-stream")
            .header("Cache-Control", "no-cache")
            .get()
            .build()
        // No read timeout here: the stream is idle between keepalives by design.
        val streaming = client.newBuilder().readTimeout(0, TimeUnit.SECONDS).build()
        val response = streaming.newCall(request).execute()
        response.use { open ->
            val stream = open.body?.byteStream() ?: throw IOException("server sent no event stream")
            if (!open.isSuccessful) throw IOException("event stream failed with HTTP ${open.code}")
            val parser = SseParser()
            val reader = InputStreamReader(stream, Charsets.UTF_8)
            val buffer = CharArray(4096)
            while (currentCoroutineContext().isActive) {
                val read = reader.read(buffer)
                if (read <= 0) break
                for (event in parser.feed(String(buffer, 0, read))) {
                    emit(event)
                }
            }
        }
    }.flowOn(Dispatchers.IO)

    private fun url(path: String, params: List<Pair<String, String?>> = emptyList()): HttpUrl {
        val base = settings.endpoint(path).toHttpUrl()
        val builder = base.newBuilder()
        params.forEach { (name, value) -> if (value != null) builder.addQueryParameter(name, value) }
        return builder.build()
    }

    private fun execute(request: Request): String = client.newCall(request).execute().use { response ->
        val body = response.body?.string().orEmpty()
        if (!response.isSuccessful) throw IOException("HTTP ${response.code} for ${request.url}: $body")
        body
    }

    companion object {
        fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            // The event stream has no read timeout of its own; keepalives keep it alive.
            .retryOnConnectionFailure(true)
            .build()
    }
}
