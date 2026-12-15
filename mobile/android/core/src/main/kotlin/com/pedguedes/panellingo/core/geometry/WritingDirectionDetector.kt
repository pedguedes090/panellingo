package com.pedguedes.panellingo.core.geometry

import com.pedguedes.panellingo.core.model.Box
import com.pedguedes.panellingo.core.model.WritingDirection

/** Script family an OCR model recognises; one ML Kit model per family on Android. */
enum class Script(val wire: String) {
    JAPANESE("japanese"),
    CHINESE("chinese"),
    ;

    companion object {
        fun fromWire(value: String?): Script =
            if (value?.trim()?.lowercase()?.startsWith("c") == true) CHINESE else JAPANESE
    }
}

/**
 * Guesses the writing direction of a recognised line. Manga and manhwa set dialogue in columns,
 * which OCR reports as tall, narrow boxes; horizontal prose sits in wide boxes. The thresholds are
 * deliberately coarse — a wrong guess only changes how the overlay wraps the translation.
 */
object WritingDirectionDetector {
    const val VERTICAL_ASPECT = 1.4

    fun detect(box: Box, script: Script = Script.JAPANESE, characters: Int = 0): WritingDirection {
        if (box.isEmpty) return WritingDirection.HORIZONTAL
        val tall = box.h >= box.w * VERTICAL_ASPECT
        if (!tall) return WritingDirection.HORIZONTAL
        // A single wide-ish glyph is a bubble punctuation mark, not a column.
        if (script == Script.CHINESE && characters == 1) return WritingDirection.HORIZONTAL
        return WritingDirection.VERTICAL
    }

    /** Script chosen by the characters present: kana is decisive, anything else defaults to Han. */
    fun scriptOf(text: String): Script {
        for (character in text) {
            val code = character.code
            if (code in 0x3040..0x309F) return Script.JAPANESE // hiragana
            if (code in 0x30A0..0x30FF) return Script.JAPANESE // katakana
            if (code in 0xFF66..0xFF9D) return Script.JAPANESE // half-width katakana
        }
        return Script.CHINESE
    }
}
