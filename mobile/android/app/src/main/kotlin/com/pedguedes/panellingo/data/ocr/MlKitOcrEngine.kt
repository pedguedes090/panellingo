package com.pedguedes.panellingo.data.ocr

import android.graphics.Point
import android.graphics.Rect
import com.google.android.gms.tasks.Task
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import com.pedguedes.panellingo.core.geometry.QuadMapper
import com.pedguedes.panellingo.core.geometry.Script
import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.PixelPoint
import com.pedguedes.panellingo.data.image.BitmapPageImage
import com.pedguedes.panellingo.domain.OcrEngine
import com.pedguedes.panellingo.domain.OcrEngineSelector
import com.pedguedes.panellingo.domain.OcrLine
import com.pedguedes.panellingo.domain.OcrPage
import com.pedguedes.panellingo.domain.PageImage
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** `Task.getResult()` without the listeners: ML Kit talks callbacks, the pipeline talks suspends. */
internal suspend fun <T> Task<T>.awaitResult(): T = suspendCancellableCoroutine { continuation ->
    addOnSuccessListener { value -> if (continuation.isActive) continuation.resume(value) }
    addOnFailureListener { error -> if (continuation.isActive) continuation.resumeWithException(error) }
    addOnCanceledListener { if (continuation.isActive) continuation.resumeWithException(IOException("task cancelled")) }
}

/**
 * ML Kit Text Recognition v2 adapter. One model per script family (Japanese, Chinese) — the
 * Korean and Latin models can be added the same way without touching the pipeline.
 *
 * A line is the unit of a region, which is what manga columns need: `cornerPoints` gives the
 * rotation, so a tilted page keeps the boxes on its letters.
 */
class MlKitOcrEngine(override val script: Script) : OcrEngine {
    override val id: String = "mlkit-${script.wire}"

    private val recognizer: TextRecognizer by lazy {
        when (script) {
            Script.JAPANESE -> TextRecognition.getClient(JapaneseTextRecognizerOptions.Builder().build())
            Script.CHINESE -> TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
        }
    }

    override suspend fun recognize(image: PageImage): OcrPage {
        val page = image as? BitmapPageImage
            ?: throw IllegalArgumentException("${this.id} needs a BitmapPageImage, got ${image::class.simpleName}")
        val text = recognizer.process(InputImage.fromBitmap(page.bitmap, 0)).awaitResult()
        return OcrPage(lines = text.toLines(page.width, page.height), width = page.width, height = page.height)
    }

    fun close() {
        recognizer.close()
    }

    private fun Text.toLines(width: Int, height: Int): List<OcrLine> {
        val lines = ArrayList<OcrLine>()
        for (block in textBlocks) {
            for (line in block.lines) {
                val content = line.text.trim()
                if (content.isEmpty()) continue
                val box = line.toBox(width, height) ?: continue
                lines.add(OcrLine(text = content, box = box, confidence = line.confidence))
            }
        }
        return lines
    }

    private fun Text.Line.toBox(width: Int, height: Int): Box? {
        val quad = cornerPoints
        val box = if (quad != null && quad.size == 4) {
            QuadMapper.fromCorners(
                topLeft = quad[0].toPixelPoint(),
                topRight = quad[1].toPixelPoint(),
                bottomRight = quad[2].toPixelPoint(),
                bottomLeft = quad[3].toPixelPoint(),
                imageWidth = width,
                imageHeight = height,
            )
        } else {
            val rect: Rect? = boundingBox
            if (rect == null) return null
            QuadMapper.fromRect(rect.left, rect.top, rect.right, rect.bottom, width, height)
        }
        return box.takeUnless { it.isEmpty }
    }

    private fun Point.toPixelPoint() = PixelPoint(x.toDouble(), y.toDouble())
}

/** Selector over the shipped ML Kit engines, keyed by the script detected on the page. */
class MlKitOcrEngines : OcrEngineSelector {
    private val engines: Map<Script, MlKitOcrEngine> = mapOf(
        Script.JAPANESE to MlKitOcrEngine(Script.JAPANESE),
        Script.CHINESE to MlKitOcrEngine(Script.CHINESE),
    )

    override fun engineFor(script: Script): OcrEngine = engines.getValue(script)

    fun close() = engines.values.forEach { it.close() }
}
