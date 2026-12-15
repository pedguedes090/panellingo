package com.pedguedes.panellingo.domain

import com.pedguedes.panellingo.core.geometry.Script
import com.pedguedes.panellingo.core.model.Box

/**
 * A page image an OCR engine can read. Deliberately platform-free: the Android implementation
 * wraps a `Bitmap`, the unit tests wrap nothing at all.
 */
interface PageImage {
    val width: Int
    val height: Int
}

/** One recognised line: the text plus its box in the server's normalised convention. */
data class OcrLine(
    val text: String,
    val box: Box,
    val confidence: Float = 0f,
)

/** Everything an OCR pass returns for one page. */
data class OcrPage(
    val lines: List<OcrLine>,
    val width: Int,
    val height: Int,
)

/**
 * OCR backend. ML Kit is the shipped implementation; a second engine (PaddleOCR, Tesseract, a
 * server-side OCR) only has to return an [OcrPage] and the pipeline keeps working unchanged.
 */
interface OcrEngine {
    val id: String
    val script: Script

    suspend fun recognize(image: PageImage): OcrPage
}

/** Chooses the engine for the script found on the page. */
interface OcrEngineSelector {
    fun engineFor(script: Script): OcrEngine
}
