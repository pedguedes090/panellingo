package com.pedguedes.panellingo.data.settings

import android.content.Context
import com.pedguedes.panellingo.core.geometry.Script
import com.pedguedes.panellingo.core.model.DEFAULT_SERIES
import java.net.URI

/**
 * The only configuration the app has: where the optional server lives, which series the device
 * writes into, and which language to translate into. Plain SharedPreferences — no analytics.
 */
class SettingsStore(context: Context) {
    private val prefs = context.getSharedPreferences("panellingo", Context.MODE_PRIVATE)
    private val resolver: (String) -> String? = { prefs.getString(it, null) }

    var serverUrl: String
        get() = resolver(KEY_SERVER_URL) ?: DEFAULT_SERVER_URL
        set(value) = prefs.edit().putString(KEY_SERVER_URL, value.trim()).apply()

    var seriesId: String
        get() = resolver(KEY_SERIES)?.ifBlank { DEFAULT_SERIES } ?: DEFAULT_SERIES
        set(value) = prefs.edit().putString(KEY_SERIES, value.trim().ifBlank { DEFAULT_SERIES }).apply()

    var targetLanguage: String
        get() = resolver(KEY_TARGET) ?: DEFAULT_TARGET_LANGUAGE
        set(value) = prefs.edit().putString(KEY_TARGET, value.trim().ifBlank { DEFAULT_TARGET_LANGUAGE }).apply()

    /** Chapter/page scoping for the pages this device translates; 0 means "not set". */
    var chapter: Int?
        get() = resolver(KEY_CHAPTER)?.toIntOrNull()?.takeIf { it > 0 }
        set(value) = prefs.edit().putInt(KEY_CHAPTER, value ?: 0).apply()

    var page: Int?
        get() = resolver(KEY_PAGE)?.toIntOrNull()?.takeIf { it > 0 }
        set(value) = prefs.edit().putInt(KEY_PAGE, value ?: 0).apply()

    /** OCR script to try first; `null` means auto (Japanese model first, Chinese as fallback). */
    var sourceScript: Script?
        get() = when (val stored = resolver(KEY_SCRIPT)) {
            null, SCRIPT_AUTO -> null
            else -> Script.fromWire(stored)
        }
        set(value) = prefs.edit().putString(KEY_SCRIPT, value?.wire ?: SCRIPT_AUTO).apply()

    /** Base URL with a trailing slash removed; blank falls back to the emulator loopback. */
    fun baseUrl(): String = serverUrl.trim().trimEnd('/').ifBlank { DEFAULT_SERVER_URL }

    /** Absolute URL for a server path such as `/v1/segments`. */
    fun endpoint(path: String): String {
        val base = baseUrl()
        val normalised = if (path.startsWith("/")) path else "/$path"
        return if (base.contains("://")) "$base$normalised" else "http://$base$normalised"
    }

    /** Rejects values OkHttp would refuse, so the UI can explain instead of crashing. */
    fun validateServerUrl(value: String): String? {
        val candidate = value.trim().ifBlank { DEFAULT_SERVER_URL }
        val withScheme = if (candidate.contains("://")) candidate else "http://$candidate"
        return runCatching {
            val uri = URI(withScheme)
            require(uri.scheme == "http" || uri.scheme == "https") { "server URL must use http or https" }
            require(!uri.host.isNullOrBlank()) { "server URL needs a host" }
            null
        }.getOrElse { it.message ?: "invalid server URL" }
    }

    companion object {
        /** 10.0.2.2 is the host machine as seen from the Android emulator. */
        const val DEFAULT_SERVER_URL = "http://10.0.2.2:8000"
        const val DEFAULT_TARGET_LANGUAGE = "vi"

        private const val KEY_SERVER_URL = "server_url"
        private const val KEY_SERIES = "series_id"
        private const val KEY_TARGET = "target_language"
        private const val KEY_CHAPTER = "chapter"
        private const val KEY_PAGE = "page"
        private const val KEY_SCRIPT = "source_script"
        private const val SCRIPT_AUTO = "auto"
    }
}
