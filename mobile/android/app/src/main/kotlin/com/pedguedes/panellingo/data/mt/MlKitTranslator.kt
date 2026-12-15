package com.pedguedes.panellingo.data.mt

import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import com.pedguedes.panellingo.core.geometry.Script
import com.pedguedes.panellingo.data.ocr.awaitResult
import com.pedguedes.panellingo.data.settings.SettingsStore
import com.pedguedes.panellingo.domain.Translator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * ML Kit on-device translation. Models download on first use per language pair and then work
 * offline, which is the whole reason the phone does not need the server for translation.
 * A single line that fails to translate comes back empty instead of failing the page.
 */
class MlKitTranslator(private val settings: SettingsStore) : Translator {
    override val id: String = "mlkit-translate"

    private val clients = HashMap<Pair<String, String>, com.google.mlkit.nl.translate.Translator>()

    override suspend fun translate(texts: List<String>, source: Script): List<String> =
        withContext(Dispatchers.Default) {
            if (texts.isEmpty()) return@withContext emptyList()
            val client = clientFor(source.mlKitLanguage, settings.targetLanguage)
            client.downloadModelIfNeeded(DownloadConditions.Builder().build()).awaitResult()
            texts.map { text ->
                runCatching { client.translate(text).awaitResult() }.getOrDefault("")
            }
        }

    private fun clientFor(source: String, target: String): com.google.mlkit.nl.translate.Translator =
        clients.getOrPut(source to target) {
            Translation.getClient(
                TranslatorOptions.Builder()
                    .setSourceLanguage(source)
                    .setTargetLanguage(target)
                    .build(),
            )
        }

    override fun close() {
        clients.values.forEach { it.close() }
        clients.clear()
    }
}

/** ML Kit language codes for the scripts we ship OCR models for. */
val Script.mlKitLanguage: String
    get() = when (this) {
        Script.JAPANESE -> "ja"
        Script.CHINESE -> "zh"
    }
