package com.pedguedes.panellingo.ui

import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.sse.SseEvent
import com.pedguedes.panellingo.core.sync.WireJson
import com.pedguedes.panellingo.data.export.ExportFormat
import com.pedguedes.panellingo.data.sync.PatchResult
import com.pedguedes.panellingo.di.AppContainer
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Home screen state: the optional server connection, pull/push of the translation memory, the SSE
 * subscription and the two export paths. Everything here is best-effort — the app works offline.
 */
class MainViewModel(private val container: AppContainer) : ViewModel() {

    data class UiState(
        val serverUrl: String = "",
        val seriesId: String = "",
        val targetLanguage: String = "",
        val busy: Boolean = false,
        val listening: Boolean = false,
        val status: String = "",
        val segmentCount: Int = 0,
    )

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state.asStateFlow()

    private var eventsJob: Job? = null

    init {
        _state.update {
            it.copy(
                serverUrl = container.settings.serverUrl,
                seriesId = container.settings.seriesId,
                targetLanguage = container.settings.targetLanguage,
            )
        }
        viewModelScope.launch {
            _state.update { it.copy(segmentCount = container.database.segments().count()) }
        }
    }

    fun setServerUrl(value: String) = _state.update { it.copy(serverUrl = value) }

    fun setSeriesId(value: String) = _state.update { it.copy(seriesId = value) }

    fun setTargetLanguage(value: String) = _state.update { it.copy(targetLanguage = value) }

    fun saveSettings() {
        val error = container.settings.validateServerUrl(_state.value.serverUrl)
        if (error != null) {
            _state.update { it.copy(status = error) }
            return
        }
        container.settings.serverUrl = _state.value.serverUrl
        container.settings.seriesId = _state.value.seriesId
        container.settings.targetLanguage = _state.value.targetLanguage
        _state.update { it.copy(status = "Saved") }
    }

    fun ping() = busy {
        val info = container.syncClient.ping()
        val postEdit = if (info.postEdit) "on" else "off"
        "server ${info.version} · engine ${info.engine} · post-edit $postEdit · ${info.subscribers} listener(s)"
    }

    fun pull() = busy {
        val seriesId = container.settings.seriesId
        val segments = container.syncClient.segments(seriesId)
        container.memory.mergeRemote(segments)
        val terms = container.syncClient.terms(seriesId)
        container.memory.mergeTerms(terms)
        refreshCount()
        "Pulled ${segments.size} segment(s), ${terms.size} term(s)"
    }

    fun push() = busy {
        val pending = container.memory.pendingPush(limit = 200)
        var pushed = 0
        var conflicts = 0
        var skipped = 0
        for (segment in pending) {
            val remoteId = segment.remoteId
            if (remoteId == null) {
                skipped += 1
                continue
            }
            when (val outcome = container.syncClient.patchSegment(remoteId, segment.translation, segment.version)) {
                is PatchResult.Updated -> {
                    container.memory.markPushed(
                        id = segment.id,
                        remoteId = remoteId,
                        version = outcome.segment?.version ?: segment.version + 1,
                        status = outcome.segment?.status ?: SegmentStatus.CONFIRMED,
                    )
                    pushed += 1
                }

                PatchResult.Conflict -> {
                    container.memory.markConflict(segment.id)
                    conflicts += 1
                }

                is PatchResult.Failed -> return@busy "Push failed: ${outcome.message}"
            }
        }
        refreshCount()
        "Pushed $pushed · conflicts $conflicts · not on the server $skipped"
    }

    /** Subscribes to `/v1/events`; a second tap unsubscribes. */
    fun toggleEvents() {
        if (eventsJob != null) {
            eventsJob?.cancel()
            eventsJob = null
            _state.update { it.copy(listening = false, status = "Stopped listening") }
            return
        }
        eventsJob = viewModelScope.launch {
            _state.update { it.copy(listening = true, status = "Listening to /v1/events") }
            try {
                container.syncClient.events().collect { event -> handleEvent(event) }
                _state.update { it.copy(listening = false, status = "Event stream closed") }
            } catch (error: Exception) {
                _state.update {
                    it.copy(listening = false, status = "Event stream failed: ${error.message}")
                }
            }
        }
    }

    fun exportLocal(uri: Uri, format: ExportFormat) = busy {
        container.exporter.exportLocal(
            uri = uri,
            format = format,
            seriesId = container.settings.seriesId,
            status = null,
        )
        "Exported local ${format.label} (${format.extension})"
    }

    fun exportServer(uri: Uri, format: ExportFormat) = busy {
        val wire = when (format) {
            ExportFormat.JSONL -> "jsonl"
            ExportFormat.COCO -> "coco"
        }
        val text = container.syncClient.exportText(wire, container.settings.seriesId)
        container.exporter.write(uri, text)
        "Saved the server's ${format.label} export"
    }

    private suspend fun handleEvent(event: SseEvent) {
        when (event.event) {
            "segment" -> {
                val update = WireJson.parseSegmentEvent(event.data) ?: return
                val applied = container.memory.applyRemoteTranslation(
                    remoteId = update.segmentId,
                    translation = update.translation,
                    version = update.version,
                )
                if (applied) {
                    _state.update {
                        it.copy(status = "segment ${update.segmentId} updated remotely (v${update.version})")
                    }
                }
            }

            "translated" -> {
                val update = WireJson.parseTranslatedEvent(event.data)
                _state.update {
                    it.copy(
                        status = "server translated ${update?.segments ?: 0} line(s) of " +
                            "${update?.imageHash?.take(8).orEmpty()}…",
                    )
                }
                refreshCount()
            }

            "ping" -> _state.update { it.copy(status = "keepalive") }
        }
    }

    private suspend fun refreshCount() {
        val count = container.database.segments().count()
        _state.update { it.copy(segmentCount = count) }
    }

    private fun busy(block: suspend () -> String) {
        if (_state.value.busy) return
        viewModelScope.launch {
            _state.update { it.copy(busy = true) }
            val message = try {
                block()
            } catch (error: Exception) {
                "Failed: ${error.message ?: error::class.simpleName}"
            }
            _state.update { it.copy(busy = false, status = message) }
        }
    }

    override fun onCleared() {
        eventsJob?.cancel()
        super.onCleared()
    }

    companion object {
        fun factory(container: AppContainer): ViewModelProvider.Factory = viewModelFactory {
            initializer { MainViewModel(container) }
        }
    }
}
