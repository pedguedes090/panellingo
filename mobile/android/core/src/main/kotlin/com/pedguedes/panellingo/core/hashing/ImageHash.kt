package com.pedguedes.panellingo.core.hashing

import java.security.MessageDigest

/**
 * Image identity used by the server (`hashlib.sha256(image_bytes).hexdigest()`), so a page OCR'd
 * on the phone lands in the same `images` row as the same page translated by the browser.
 */
object ImageHash {
    private val HEX = "0123456789abcdef".toCharArray()

    fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val out = CharArray(digest.size * 2)
        for (index in digest.indices) {
            val value = digest[index].toInt() and 0xff
            out[index * 2] = HEX[value ushr 4]
            out[index * 2 + 1] = HEX[value and 0x0f]
        }
        return String(out)
    }
}
