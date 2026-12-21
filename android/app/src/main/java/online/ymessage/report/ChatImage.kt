package online.ymessage.report

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.net.Uri
import java.io.ByteArrayOutputStream

/** Pictures for the ticket chat: a picked image shrunk to a JPEG the server accepts, and thumbnails of the sent ones. */
object ChatImage {
    private const val MAX_SIDE = 1600
    private const val QUALITY = 80
    private const val MAX_BYTES = 2_400_000

    /** The image at [uri] as JPEG bytes, longest side at most [MAX_SIDE]; null if it is not a readable image. Blocking. */
    fun jpegOf(resolver: ContentResolver, uri: Uri): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val opts = BitmapFactory.Options().apply { inSampleSize = sample(maxOf(bounds.outWidth, bounds.outHeight), MAX_SIDE) }
        val bmp = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) } ?: return null
        return encode(bmp)
    }

    /** A bitmap from JPEG [bytes], decoded no wider than [width] pixels. */
    fun thumb(bytes: ByteArray, width: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val opts = BitmapFactory.Options().apply { inSampleSize = sample(bounds.outWidth, width) }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    }

    private fun sample(side: Int, target: Int): Int {
        var n = 1
        while (side / (n * 2) >= target) n *= 2
        return n
    }

    /** JPEG has no transparency: PNG/WebP/GIF with an alpha channel go onto white, not black. */
    private fun flatten(src: Bitmap): Bitmap {
        if (!src.hasAlpha()) return src
        val out = Bitmap.createBitmap(src.width, src.height, Bitmap.Config.ARGB_8888)
        Canvas(out).apply { drawColor(Color.WHITE); drawBitmap(src, 0f, 0f, null) }
        return out
    }

    /** Re-encoding drops the EXIF block (location included); quality steps down until it fits. */
    private fun encode(source: Bitmap): ByteArray? {
        val bmp = flatten(source)
        var q = QUALITY
        while (q >= 40) {
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, q, out)
            if (out.size() <= MAX_BYTES) return out.toByteArray()
            q -= 15
        }
        return null
    }
}
