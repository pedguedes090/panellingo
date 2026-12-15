package com.pedguedes.panellingo.core.tm

import java.text.Normalizer
import java.util.Locale
import com.pedguedes.panellingo.core.model.DEFAULT_SERIES

/**
 * Translation-memory cache key. The server looks a line up by `source_norm` within a series
 * (falling back to any other series), so the client has to derive the exact same string:
 * NFKC-normalised, trimmed, lower-cased — `store.normalize_source` on the server side.
 */
data class TmKey(val seriesId: String, val sourceNorm: String) {
    init {
        require(!seriesId.contains(SEPARATOR)) { "series id must not contain U+0000" }
        require(!sourceNorm.contains(SEPARATOR)) { "normalised source must not contain U+0000" }
    }

    /** Stable single-string form, used as a map key and in tests. */
    override fun toString(): String = "$seriesId$SEPARATOR$sourceNorm"

    companion object {
        private const val SEPARATOR = "\u0000"

        /** Mirrors `panellingo.modules.translation.repository.store.normalize_source`. */
        fun normalize(text: String): String =
            Normalizer.normalize(text, Normalizer.Form.NFKC).trim().lowercase(Locale.ROOT)

        fun of(seriesId: String?, source: String): TmKey =
            TmKey(seriesId?.trim()?.ifEmpty { DEFAULT_SERIES } ?: DEFAULT_SERIES, normalize(source))

        fun parse(raw: String): TmKey {
            val index = raw.indexOf(SEPARATOR)
            require(index >= 0) { "not a translation-memory key: $raw" }
            return TmKey(raw.substring(0, index), raw.substring(index + 1))
        }
    }
}
