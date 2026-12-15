package com.pedguedes.panellingo.domain

import com.pedguedes.panellingo.core.geometry.Script
import com.pedguedes.panellingo.core.geometry.WritingDirectionDetector
import com.pedguedes.panellingo.core.model.Alignment
import com.pedguedes.panellingo.core.model.DEFAULT_SERIES
import com.pedguedes.panellingo.core.model.Region
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.WritingDirection
import com.pedguedes.panellingo.core.tm.TmKey

/** What the caller knows about the page being processed. */
data class PageRequest(
    val imageHash: String,
    val seriesId: String = DEFAULT_SERIES,
    val chapter: Int? = null,
    val page: Int? = null,
    val script: Script = Script.JAPANESE,
)

/** One processed page: regions with geometry plus what the pipeline actually did. */
data class PageResult(
    val imageHash: String,
    val width: Int,
    val height: Int,
    val regions: List<Region>,
    val ocrEngine: String,
    val translator: String,
    val reused: Int,
    val translated: Int,
)

/**
 * The mobile pipeline of `docs/MOBILE.md`, with no Android in it:
 * OCR → translation-memory lookup by normalised source → translate the misses → store.
 * A cache hit keeps the stored translation, status and version, so the overlay shows exactly
 * what the server would show for the same bubble.
 */
class TranslatePageUseCase(
    private val engines: OcrEngineSelector,
    private val translator: Translator,
    private val memory: TranslationMemoryRepository,
) {
    suspend fun run(image: PageImage, request: PageRequest): PageResult {
        val seriesId = request.seriesId.ifBlank { DEFAULT_SERIES }
        val engine = engines.engineFor(request.script)
        val page = engine.recognize(image)

        val regions = ArrayList<Region>(page.lines.size)
        val misses = ArrayList<Int>()
        var reused = 0

        page.lines.forEach { line ->
            val source = line.text.trim()
            if (source.isEmpty()) return@forEach
            val norm = TmKey.normalize(source)
            val hit = memory.cached(seriesId, norm)
            val detected = WritingDirectionDetector.detect(line.box, request.script, source.length)
            // The server keeps a stored direction when it has one, so a hit wins over the guess.
            val direction = hit?.writingDirection?.takeIf { it != WritingDirection.HORIZONTAL } ?: detected
            val region = Region(
                id = hit?.remoteId ?: hit?.id,
                source = source,
                translation = hit?.translation.orEmpty(),
                box = line.box,
                writingDirection = direction,
                alignment = hit?.alignment ?: Alignment.LEFT,
                textColor = hit?.textColor,
                backgroundColor = hit?.backgroundColor,
                status = hit?.status ?: SegmentStatus.DRAFT,
                version = hit?.version ?: 1,
                cached = hit != null,
            )
            regions.add(region)
            if (hit == null) misses.add(regions.lastIndex) else reused += 1
        }

        var translated = 0
        if (misses.isNotEmpty()) {
            val texts = misses.map { regions[it].source }
            val outputs = translator.translate(texts, request.script)
            misses.forEachIndexed { index, regionIndex ->
                val text = outputs.getOrElse(index) { "" }
                if (text.isNotBlank()) translated += 1
                regions[regionIndex] = regions[regionIndex].copy(translation = text)
            }
        }

        val rows = memory.savePage(
            StoredPage(
                imageHash = request.imageHash,
                seriesId = seriesId,
                chapter = request.chapter,
                page = request.page,
                width = page.width,
                height = page.height,
                engine = engine.id,
                regions = regions,
            ),
        )

        // savePage returns one row per region, in order: the overlay needs the local row ids so a
        // manual edit can be addressed without a round trip to the server.
        val storedRegions = regions.mapIndexed { index, region ->
            val row = rows.getOrNull(index)
            if (row == null) region else region.copy(id = row.id, status = row.status, version = row.version)
        }

        return PageResult(
            imageHash = request.imageHash,
            width = page.width,
            height = page.height,
            regions = storedRegions,
            ocrEngine = engine.id,
            translator = translator.id,
            reused = reused,
            translated = translated,
        )
    }
}
