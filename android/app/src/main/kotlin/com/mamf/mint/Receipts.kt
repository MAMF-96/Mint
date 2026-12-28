package com.mamf.mint

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import com.googlecode.tesseract.android.TessBaseAPI
import com.googlecode.tesseract.android.TessBaseAPI.PageIteratorLevel
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Reads the text of a receipt photo on the phone. "read" takes the picture's bytes and returns
 * the same lines twice: read as Arabic and English, and as English only. See receipt_reader.dart.
 */
class Receipts(private val activity: Activity, messenger: BinaryMessenger) {
    private class Gray(val pixels: ByteArray, val width: Int, val height: Int)

    init {
        MethodChannel(messenger, "mint/receipt").setMethodCallHandler { call, result ->
            if (call.method == "read") read(call.arguments as ByteArray, result) else result.notImplemented()
        }
    }

    private fun read(photo: ByteArray, result: MethodChannel.Result) {
        reader.execute {
            try {
                val data = trainedData()
                val picture = even(upright(photo))
                val texts = listOf("ara+eng", "eng").map { recognise(picture, data, it) }
                activity.runOnUiThread { result.success(texts) }
            } catch (e: Throwable) { // OutOfMemoryError and UnsatisfiedLinkError are not Exceptions.
                activity.runOnUiThread { result.error("not_read", e.message, null) }
            }
        }
    }

    /** Tesseract opens files only, so its data is copied out of the app once. */
    private fun trainedData(): File {
        val folder = File(activity.noBackupFilesDir, "tessdata").apply { mkdirs() }
        for (name in listOf("ara.traineddata", "eng.traineddata")) {
            val file = File(folder, name)
            if (file.exists()) continue
            // Renamed when complete, so a copy that was cut short is never used.
            val part = File(folder, "$name.part")
            activity.assets.open("tessdata/$name").use { from -> part.outputStream().use { from.copyTo(it) } }
            if (!part.renameTo(file)) throw IllegalStateException("cannot copy $name")
        }
        return activity.noBackupFilesDir
    }

    private fun upright(photo: ByteArray): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(photo, 0, photo.size, bounds)
        val longest = maxOf(bounds.outWidth, bounds.outHeight)
        if (longest <= 0) throw IllegalArgumentException("not a picture")
        val options = BitmapFactory.Options().apply { inSampleSize = Integer.highestOneBit(maxOf(1, longest / MAX_SIDE)) }
        val raw = BitmapFactory.decodeByteArray(photo, 0, photo.size, options) ?: throw IllegalArgumentException("not a picture")
        val turn = when (ExifInterface(photo.inputStream()).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> 0f
        }
        val scale = minOf(1f, MAX_SIDE.toFloat() / maxOf(raw.width, raw.height))
        return Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, Matrix().apply { postScale(scale, scale); postRotate(turn) }, true)
    }

    /**
     * Grey, with shadows evened out and a darker table around the paper made white: Tesseract uses one
     * threshold for the whole picture. Tuned on photos with shade across the paper.
     */
    private fun even(bitmap: Bitmap): Gray {
        val w = bitmap.width
        val h = bitmap.height
        val argb = IntArray(w * h)
        bitmap.getPixels(argb, 0, w, 0, 0, w, h)
        bitmap.recycle()
        val gray = ByteArray(w * h) { i ->
            val p = argb[i]
            (((p shr 16 and 255) * 299 + (p shr 8 and 255) * 587 + (p and 255) * 114) / 1000).toByte()
        }
        // The colour of the paper in each cell: brighter than four fifths of its pixels.
        val cell = maxOf(8, maxOf(w, h) / 40)
        val cols = (w + cell - 1) / cell
        val rows = (h + cell - 1) / cell
        val paper = Array(rows) { r ->
            FloatArray(cols) { c ->
                val counts = IntArray(256)
                var n = 0
                for (y in r * cell until minOf(h, (r + 1) * cell)) for (x in c * cell until minOf(w, (c + 1) * cell)) {
                    counts[gray[y * w + x].toInt() and 255]++
                    n++
                }
                var value = 0
                var seen = counts[0]
                while (seen * 5 < n * 4) seen += counts[++value]
                value.toFloat()
            }
        }
        val smooth = Array(rows) { r ->
            FloatArray(cols) { c ->
                var sum = 0f
                for (y in r - 1..r + 1) for (x in c - 1..c + 1) sum += paper[y.coerceIn(0, rows - 1)][x.coerceIn(0, cols - 1)]
                sum / 9
            }
        }
        val brightest = maxOf(1f, smooth.maxOf { it.max() })
        for (y in 0 until h) {
            // Between the middles of the four nearest cells.
            val fy = ((y + .5f) / cell - .5f).coerceIn(0f, rows - 1f)
            val r = fy.toInt()
            val below = smooth[minOf(r + 1, rows - 1)]
            for (x in 0 until w) {
                val fx = ((x + .5f) / cell - .5f).coerceIn(0f, cols - 1f)
                val c = fx.toInt()
                val next = minOf(c + 1, cols - 1)
                val a = smooth[r][c] + (smooth[r][next] - smooth[r][c]) * (fx - c)
                val b = below[c] + (below[next] - below[c]) * (fx - c)
                val white = maxOf(a + (b - a) * (fy - r), brightest * .45f)
                val i = y * w + x
                gray[i] = if (smooth[y / cell][x / cell] <= brightest / 2) WHITE.toByte()
                else minOf(255f, (gray[i].toInt() and 255) * WHITE / white).toInt().toByte()
            }
        }
        return Gray(gray, w, h)
    }

    /** One line of text for each line on the paper, empty ones too, so that two readings can be laid side by side. */
    private fun recognise(picture: Gray, data: File, languages: String): String {
        val tesseract = TessBaseAPI()
        try {
            if (!tesseract.init(data.path, languages)) throw IllegalStateException("cannot start")
            // One block keeps a name and its price, at the two edges of the paper, on one line.
            tesseract.pageSegMode = TessBaseAPI.PageSegMode.PSM_SINGLE_BLOCK
            tesseract.setImage(picture.pixels, picture.width, picture.height, 1, picture.width)
            tesseract.utF8Text // Runs the recognition.
            val words = tesseract.resultIterator ?: return ""
            val text = StringBuilder()
            words.begin()
            do {
                if (words.isAtBeginningOf(PageIteratorLevel.RIL_TEXTLINE)) text.append('\n')
                // Below this it is nearly always the table, a fold or a logo.
                if (words.confidence(PageIteratorLevel.RIL_WORD) >= 50) {
                    text.append(words.getUTF8Text(PageIteratorLevel.RIL_WORD) ?: "").append(' ')
                }
            } while (words.next(PageIteratorLevel.RIL_WORD))
            words.delete()
            return text.toString()
        } finally {
            tesseract.recycle()
        }
    }

    companion object {
        /** One at a time: a reading takes much memory, and the first one copies the data. */
        private val reader = Executors.newSingleThreadExecutor()
        private const val MAX_SIDE = 2000
        private const val WHITE = 235
    }
}
