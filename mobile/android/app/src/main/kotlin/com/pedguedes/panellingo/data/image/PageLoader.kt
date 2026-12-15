package com.pedguedes.panellingo.data.image

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.net.Uri
import androidx.exifinterface.media.ExifInterface
import com.pedguedes.panellingo.core.hashing.ImageHash
import com.pedguedes.panellingo.domain.ImageScaling
import com.pedguedes.panellingo.domain.PageImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException

/** A decoded page: the Android [PageImage] the OCR engines read, plus the bitmap the overlay paints. */
class BitmapPageImage(val bitmap: Bitmap) : PageImage {
    override val width: Int get() = bitmap.width
    override val height: Int get() = bitmap.height
}

/** Bytes handed to the server: the same pixels the OCR ran on, re-encoded so orientation is baked in. */
data class LoadedPage(
    val image: BitmapPageImage,
    val pngBytes: ByteArray,
    val hash: String,
)

/**
 * Reads an image from the share sheet, bakes in the EXIF rotation (a phone photo of a page is
 * usually stored sideways) and downsamples it. The SHA-256 of the encoded bytes is the image
 * identity, matching `hashlib.sha256(image_bytes).hexdigest()` on the server.
 */
class PageLoader(private val resolver: ContentResolver) {

    suspend fun load(uri: Uri, maxDimension: Int = 2048): LoadedPage = withContext(Dispatchers.IO) {
        val raw = resolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw IOException("cannot open image: $uri")
        val decoded = decode(raw, maxDimension) ?: throw IOException("cannot decode image: $uri")
        val rotation = ImageScaling.rotationOfOrientation(orientationOf(raw))
        val oriented = rotate(decoded, rotation)
        if (oriented !== decoded) decoded.recycle()
        val png = ByteArrayOutputStream().use { stream ->
            oriented.compress(Bitmap.CompressFormat.PNG, 100, stream)
            stream.toByteArray()
        }
        LoadedPage(BitmapPageImage(oriented), png, ImageHash.sha256Hex(png))
    }

    private fun decode(bytes: ByteArray, maxDimension: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val options = BitmapFactory.Options().apply {
            inSampleSize = ImageScaling.sampleSize(bounds.outWidth, bounds.outHeight, maxDimension)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    }

    private fun orientationOf(bytes: ByteArray): Int = runCatching {
        ExifInterface(ByteArrayInputStream(bytes))
            .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

    private fun rotate(bitmap: Bitmap, degrees: Int): Bitmap {
        if (degrees == 0) return bitmap
        val matrix = Matrix().apply { postRotate(degrees.toFloat()) }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }
}
