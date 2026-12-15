package com.pedguedes.panellingo.domain

import com.pedguedes.panellingo.core.export.CocoImage
import com.pedguedes.panellingo.core.geometry.Script
import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.Region
import com.pedguedes.panellingo.core.model.Segment
import com.pedguedes.panellingo.core.model.SegmentStatus
import com.pedguedes.panellingo.core.model.Term
import com.pedguedes.panellingo.core.model.WritingDirection
import com.pedguedes.panellingo.core.tm.TmKey
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TranslatePageUseCaseTest {
    private class FakePageImage(override val width: Int, override val height: Int) : PageImage

    private class FakeEngine(
        override val script: Script,
        private val lines: List<OcrLine>,
        override val id: String = "fake-${script.wire}",
    ) : OcrEngine {
        var calls = 0
            private set

        override suspend fun recognize(image: PageImage): OcrPage {
            calls += 1
            return OcrPage(lines = lines, width = image.width, height = image.height)
        }
    }

    private class FakeSelector(private val engine: OcrEngine) : OcrEngineSelector {
        override fun engineFor(script: Script): OcrEngine = engine
    }

    private class FakeTranslator(private val answers: Map<String, String>) : Translator {
        override val id: String = "fake-mt"
        val batches = ArrayList<List<String>>()

        override suspend fun translate(texts: List<String>, source: Script): List<String> {
            batches.add(texts)
            return texts.map { answers[it] ?: "" }
        }

        override fun close() = Unit
    }

    private class FakeMemory(initial: List<Segment> = emptyList()) : TranslationMemoryRepository {
        val rows = initial.toMutableList()
        var savedPage: StoredPage? = null
        private var nextId = 100L

        override suspend fun cached(seriesId: String, sourceNorm: String): Segment? =
            rows.filter { it.sourceNorm == sourceNorm && it.translation.isNotBlank() }
                .sortedByDescending { it.seriesId == seriesId }
                .firstOrNull()

        override suspend fun savePage(page: StoredPage): List<Segment> {
            savedPage = page
            return page.regions.map { region ->
                val segment = Segment(
                    id = nextId++,
                    imageHash = page.imageHash,
                    seriesId = page.seriesId,
                    chapter = page.chapter,
                    page = page.page,
                    ord = page.regions.indexOf(region),
                    box = region.box,
                    source = region.source,
                    translation = region.translation,
                    engine = page.engine,
                    writingDirection = region.writingDirection,
                    alignment = region.alignment,
                    status = region.status,
                    version = region.version,
                )
                rows.add(segment)
                segment
            }
        }

        override suspend fun segment(id: Long): Segment? = rows.firstOrNull { it.id == id }

        override suspend fun updateTranslation(
            id: Long,
            translation: String,
            version: Int,
            editedBy: String,
        ): UpdateOutcome {
            val index = rows.indexOfFirst { it.id == id }
            if (index < 0) return UpdateOutcome.Missing
            val current = rows[index]
            if (current.version != version) return UpdateOutcome.Conflict(current)
            val updated = current.copy(
                translation = translation,
                version = version + 1,
                status = SegmentStatus.CONFIRMED,
            )
            rows[index] = updated
            return UpdateOutcome.Updated(updated)
        }

        override suspend fun listSegments(seriesId: String?, status: SegmentStatus?, limit: Int): List<Segment> =
            rows.filter { seriesId == null || it.seriesId == seriesId }
                .filter { status == null || it.status == status }
                .take(limit)

        override suspend fun imageSizes(seriesId: String?): Map<String, CocoImage> = emptyMap()

        override suspend fun terms(seriesId: String?): List<Term> = emptyList()

        override suspend fun pendingPush(limit: Int): List<Segment> = emptyList()

        override suspend fun markPushed(id: Long, remoteId: Long, version: Int, status: SegmentStatus) = Unit

        override suspend fun markConflict(id: Long) = Unit

        override suspend fun mergeRemote(segments: List<Segment>) {
            rows.addAll(segments)
        }

        override suspend fun mergeTerms(terms: List<Term>) = Unit

        override suspend fun applyRemoteTranslation(remoteId: Long, translation: String, version: Int): Boolean = false
    }

    private fun line(text: String, w: Double = 0.4, h: Double = 0.1) =
        OcrLine(text = text, box = Box(0.1, 0.1, w, h))

    @Test
    fun `cache hits are reused and only misses are translated`() = runTest {
        val stored = Segment(
            id = 5,
            remoteId = 42,
            seriesId = "s1",
            box = Box(0.1, 0.1, 0.4, 0.1),
            source = "こんにちは",
            translation = "Xin chào",
            status = SegmentStatus.CONFIRMED,
            version = 7,
            updatedAt = "2024-05-01 10:00:00",
        )
        val memory = FakeMemory(listOf(stored))
        val translator = FakeTranslator(mapOf("元気?" to "Khoẻ chứ?"))
        val useCase = TranslatePageUseCase(
            engines = FakeSelector(FakeEngine(Script.JAPANESE, listOf(line("こんにちは"), line("元気?")))),
            translator = translator,
            memory = memory,
        )

        val result = useCase.run(FakePageImage(800, 1200), PageRequest(imageHash = "abc", seriesId = "s1"))

        assertEquals(2, result.regions.size)
        assertEquals(1, result.reused)
        assertEquals(1, result.translated)
        assertEquals(listOf(listOf("元気?")), translator.batches)

        val hit = result.regions[0]
        assertEquals("Xin chào", hit.translation)
        assertTrue(hit.cached)
        assertEquals(SegmentStatus.CONFIRMED, hit.status)
        assertEquals(7, hit.version)
        // The overlay addresses rows by local id; the server id lives on the stored segment.
        assertEquals(100L, hit.id)

        val fresh = result.regions[1]
        assertEquals("Khoẻ chứ?", fresh.translation)
        assertFalse(fresh.cached)
        assertEquals(SegmentStatus.DRAFT, fresh.status)
    }

    @Test
    fun `nothing is translated when the whole page is cached`() = runTest {
        val memory = FakeMemory(
            listOf(
                Segment(
                    id = 1,
                    seriesId = "s1",
                    box = Box(0.1, 0.1, 0.2, 0.2),
                    source = "a",
                    translation = "A",
                ),
                Segment(
                    id = 2,
                    seriesId = "s1",
                    box = Box(0.4, 0.4, 0.2, 0.2),
                    source = "b",
                    translation = "B",
                ),
            ),
        )
        val translator = FakeTranslator(emptyMap())
        val useCase = TranslatePageUseCase(
            engines = FakeSelector(FakeEngine(Script.JAPANESE, listOf(line("a"), line("b")))),
            translator = translator,
            memory = memory,
        )

        val result = useCase.run(FakePageImage(100, 100), PageRequest(imageHash = "h", seriesId = "s1"))

        assertEquals(2, result.reused)
        assertEquals(0, result.translated)
        assertTrue(translator.batches.isEmpty())
    }

    @Test
    fun `blank OCR lines are dropped`() = runTest {
        val useCase = TranslatePageUseCase(
            engines = FakeSelector(FakeEngine(Script.JAPANESE, listOf(line("   "), line("実")))) ,
            translator = FakeTranslator(mapOf("実" to "quả")),
            memory = FakeMemory(),
        )

        val result = useCase.run(FakePageImage(500, 500), PageRequest(imageHash = "h"))

        assertEquals(1, result.regions.size)
        assertEquals("実", result.regions.single().source)
    }

    @Test
    fun `stored rows supply the local ids and the page is saved once`() = runTest {
        val memory = FakeMemory()
        val useCase = TranslatePageUseCase(
            engines = FakeSelector(FakeEngine(Script.CHINESE, listOf(line("你好")))),
            translator = FakeTranslator(mapOf("你好" to "Xin chào")),
            memory = memory,
        )

        val result = useCase.run(
            FakePageImage(640, 960),
            PageRequest(imageHash = "hash", seriesId = "s2", chapter = 3, page = 7, script = Script.CHINESE),
        )

        assertEquals(100L, result.regions.single().id)
        val saved = memory.savedPage!!
        assertEquals("hash", saved.imageHash)
        assertEquals("s2", saved.seriesId)
        assertEquals(3, saved.chapter)
        assertEquals(7, saved.page)
        assertEquals(640, saved.width)
        assertEquals(960, saved.height)
        assertTrue(saved.engine.startsWith("fake"))
        assertEquals("你好", saved.regions.single().source)
    }

    @Test
    fun `tall lines are marked vertical and keep the stored direction on a hit`() = runTest {
        val memory = FakeMemory(
            listOf(
                Segment(
                    id = 9,
                    seriesId = "s1",
                    box = Box(0.6, 0.2, 0.05, 0.3),
                    source = "よろしく",
                    translation = "Rất vui được gặp",
                    writingDirection = WritingDirection.VERTICAL,
                    status = SegmentStatus.REFINED,
                ),
            ),
        )
        val useCase = TranslatePageUseCase(
            engines = FakeSelector(
                FakeEngine(
                    Script.JAPANESE,
                    listOf(
                        line("よろしく", w = 0.05, h = 0.3),
                        line("またね", w = 0.05, h = 0.3),
                        line("横書き", w = 0.4, h = 0.05),
                    ),
                ),
            ),
            translator = FakeTranslator(mapOf("またね" to "Hẹn gặp lại", "横書き" to "chữ ngang")),
            memory = memory,
        )

        val result = useCase.run(FakePageImage(700, 1000), PageRequest(imageHash = "h", seriesId = "s1"))

        assertEquals(WritingDirection.VERTICAL, result.regions[0].writingDirection)
        assertEquals(SegmentStatus.REFINED, result.regions[0].status)
        assertEquals(WritingDirection.VERTICAL, result.regions[1].writingDirection)
        assertEquals(WritingDirection.HORIZONTAL, result.regions[2].writingDirection)
        assertEquals(TmKey.normalize("またね"), result.regions[1].sourceNorm)
    }

    @Test
    fun `failed translation leaves an empty text but keeps the region`() = runTest {
        val useCase = TranslatePageUseCase(
            engines = FakeSelector(FakeEngine(Script.JAPANESE, listOf(line("ダメ")))),
            translator = FakeTranslator(emptyMap()),
            memory = FakeMemory(),
        )

        val result = useCase.run(FakePageImage(300, 300), PageRequest(imageHash = "h"))

        assertEquals(0, result.translated)
        assertEquals("", result.regions.single().translation)
        assertEquals("ダメ", result.regions.single().source)
    }

    @Test
    fun `region from a stored segment keeps the confirmed status`() {
        val region: Region = Segment(
            id = 3,
            remoteId = 11,
            box = Box(0.2, 0.2, 0.1, 0.1),
            source = "hello",
            translation = "xin chào",
            status = SegmentStatus.CONFIRMED,
            version = 4,
        ).asRegion()

        assertEquals(11L, region.id)
        assertEquals(SegmentStatus.CONFIRMED, region.status)
        assertEquals(4, region.version)
    }
}
