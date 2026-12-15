package com.pedguedes.panellingo.di

import android.content.Context
import com.pedguedes.panellingo.data.RoomTranslationMemory
import com.pedguedes.panellingo.data.db.PanellingoDatabase
import com.pedguedes.panellingo.data.export.SafExporter
import com.pedguedes.panellingo.data.image.PageLoader
import com.pedguedes.panellingo.data.mt.MlKitTranslator
import com.pedguedes.panellingo.data.ocr.MlKitOcrEngines
import com.pedguedes.panellingo.data.settings.SettingsStore
import com.pedguedes.panellingo.data.sync.PanellingoSyncClient
import com.pedguedes.panellingo.domain.TranslatePageUseCase
import com.pedguedes.panellingo.domain.TranslationMemoryRepository

/**
 * Hand-rolled dependency graph. Everything is lazy so opening the app does not decode models,
 * build a database or touch the network before it is needed.
 */
class AppContainer(context: Context) {
    private val appContext: Context = context.applicationContext

    val settings: SettingsStore by lazy { SettingsStore(appContext) }

    val database: PanellingoDatabase by lazy { PanellingoDatabase.create(appContext) }

    val memory: TranslationMemoryRepository by lazy { RoomTranslationMemory(database) }

    val ocrEngines: MlKitOcrEngines by lazy { MlKitOcrEngines() }

    val translator: MlKitTranslator by lazy { MlKitTranslator(settings) }

    val pageLoader: PageLoader by lazy { PageLoader(appContext.contentResolver) }

    val syncClient: PanellingoSyncClient by lazy { PanellingoSyncClient(settings) }

    val exporter: SafExporter by lazy { SafExporter(appContext.contentResolver, memory) }

    val translatePage: TranslatePageUseCase by lazy {
        TranslatePageUseCase(ocrEngines, translator, memory)
    }

    fun close() {
        ocrEngines.close()
        translator.close()
    }
}
