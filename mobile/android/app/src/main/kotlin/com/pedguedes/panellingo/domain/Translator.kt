package com.pedguedes.panellingo.domain

import com.pedguedes.panellingo.core.geometry.Script

/**
 * Machine-translation backend. Batch call by design: downloading/loading a model is the expensive
 * part, so the pipeline hands over every line it still has to translate in one go.
 */
interface Translator {
    val id: String

    /** Translations in the same order as [texts]; a failed line is returned as an empty string. */
    suspend fun translate(texts: List<String>, source: Script): List<String>

    fun close()
}
