package com.pedguedes.panellingo.ui.share

import android.graphics.Bitmap
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.pedguedes.panellingo.core.geometry.Script
import com.pedguedes.panellingo.core.model.Region
import com.pedguedes.panellingo.di.AppContainer
import com.pedguedes.panellingo.domain.PageRequest
import com.pedguedes.panellingo.domain.PageResult
import com.pedguedes.panellingo.domain.UpdateOutcome
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Runs the share pipeline for the images the user shared: decode → OCR → translation memory →
 * ML Kit translation → save. One page at a time, so a 20-page chapter does not hold 20 bitmaps.
 */
class ShareViewModel(
    private val uris: List<Uri>,
    private val container: AppContainer,
) : ViewModel() {

    data class Page(
        val uri: Uri,
        val bitmap: Bitmap?,
        val result: PageResult?,
        val error: String? = null,
    )

    data class UiState(
        val loading: Boolean = true,
        val pages: List<Page> = emptyList(),
        val showTranslations: Boolean = true,
        val message: String? = null,
        val ocrEngine: String = "",
        val translator: String = "",
        val reused: Int = 0,
        val translated: Int = 0,
    )

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state.asStateFlow()

    init {
        process()
    }

    fun toggleTranslations() {
        _state.update { it.copy(showTranslations = !it.showTranslations) }
    }

    fun dismissMessage() {
        _state.update { it.copy(message = null) }
    }

    /** Manual correction from the overlay: stored as `confirmed` with a new version. */
    fun editRegion(pageIndex: Int, region: Region, translation: String) {
        val id = region.id ?: return
        viewModelScope.launch {
            when (val outcome = container.memory.updateTranslation(id, translation, region.version)) {
                is UpdateOutcome.Updated -> {
                    val updated = outcome.segment.asRegion()
                    _state.update { state ->
                        state.copy(
                            pages = state.pages.mapIndexed { index, page ->
                                if (index != pageIndex) return@mapIndexed page
                                page.copy(result = page.result?.replaceRegion(updated))
                            },
                            message = "Saved",
                        )
                    }
                }

                is UpdateOutcome.Conflict -> _state.update {
                    it.copy(message = "Another device edited this line first; kept your text")
                }

                UpdateOutcome.Missing -> _state.update { it.copy(message = "That line is gone from the local memory") }
            }
        }
    }

    private fun PageResult.replaceRegion(updated: Region): PageResult = copy(
        regions = regions.map { region -> if (region.id == updated.id) updated else region },
    )

    private fun process() {
        viewModelScope.launch {
            val settings = container.settings
            val pages = ArrayList<Page>(uris.size)
            var reused = 0
            var translated = 0
            var ocrEngine = ""
            var translator = ""
            for ((index, uri) in uris.withIndex()) {
                _state.update { it.copy(message = "Page ${index + 1} of ${uris.size}") }
                try {
                    val loaded = container.pageLoader.load(uri)
                    val configured = settings.sourceScript
                    val request = PageRequest(
                        imageHash = loaded.hash,
                        seriesId = settings.seriesId,
                        chapter = settings.chapter,
                        page = settings.page?.takeIf { it > 0 } ?: (index + 1),
                        script = configured ?: Script.JAPANESE,
                    )
                    var result = container.translatePage.run(loaded.image, request)
                    if (result.regions.isEmpty() && configured == null) {
                        // Auto mode: the Japanese model found nothing, try the Chinese one.
                        result = container.translatePage.run(
                            loaded.image,
                            request.copy(script = Script.CHINESE),
                        )
                    }
                    reused += result.reused
                    translated += result.translated
                    ocrEngine = result.ocrEngine
                    translator = result.translator
                    pages.add(Page(uri, loaded.image.bitmap, result))
                } catch (error: Exception) {
                    pages.add(Page(uri, null, null, error.message ?: error::class.simpleName))
                }
            }
            _state.update {
                it.copy(
                    loading = false,
                    pages = pages,
                    message = null,
                    ocrEngine = ocrEngine,
                    translator = translator,
                    reused = reused,
                    translated = translated,
                )
            }
        }
    }

    companion object {
        fun factory(uris: List<Uri>, container: AppContainer): ViewModelProvider.Factory = viewModelFactory {
            initializer { ShareViewModel(uris, container) }
        }
    }
}
