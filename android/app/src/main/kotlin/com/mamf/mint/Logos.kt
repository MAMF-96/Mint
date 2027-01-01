package com.mamf.mint

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Callable
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * The Android side of logo_service.dart: looks for the logo of a company, only when the
 * user taps Search. The words in the search box are all that is sent. Never add anything else.
 */
class Logos(private val activity: Activity, messenger: BinaryMessenger) {
    private class Found(val name: String, val url: String)

    init {
        MethodChannel(messenger, "mint/logos").setMethodCallHandler { call, result ->
            val words = call.argument<String>("words")?.trim()?.take(60)
            if (call.method != "find" || words.isNullOrEmpty()) return@setMethodCallHandler result.notImplemented()
            Thread {
                try {
                    val found = find(words)
                    activity.runOnUiThread { result.success(found) }
                } catch (e: Exception) {
                    activity.runOnUiThread { result.error("logos_failed", e.message, null) }
                }
            }.start()
        }
    }

    /** Fails only when no source could be reached: finding nothing is an answer. */
    private fun find(words: String): List<Map<String, Any>> {
        val pool = Executors.newFixedThreadPool(8)
        try {
            val q = URLEncoder.encode(words, "UTF-8")
            val sources = listOf(Callable { companies(q, pool) }, Callable { apps(q) }).map { pool.submit(it) }
            var failure: Exception? = null
            val lists = sources.mapNotNull { s ->
                try { s.get(25, TimeUnit.SECONDS) } catch (e: Exception) { failure = e; null }
            }
            if (lists.isEmpty()) throw failure!!
            return lists.flatten().distinctBy { it.url }
                .map { f -> pool.submit(Callable { mapOf("name" to f.name, "image" to small(read(f.url, MAX_IMAGE))) }) }
                .mapNotNull { try { it.get(20, TimeUnit.SECONDS) } catch (e: Exception) { null } }
        } finally {
            pool.shutdownNow()
        }
    }

    /** Companies with a logo in Wikidata, as small pictures. */
    private fun companies(q: String, pool: ExecutorService): List<Found> {
        val pages = JSONObject(text("$WIKIDATA&gsrsearch=$q%20haswbstatement:P154")).optJSONObject("query")?.optJSONObject("pages") ?: return emptyList()
        // One small question for each: all that Wikidata knows about a company can be megabytes.
        val files = pages.keys().asSequence().map { pages.getJSONObject(it) }.sortedBy { it.optInt("index") }.toList().map { page ->
            page to pool.submit(Callable {
                val claims = JSONObject(text("$CLAIMS&entity=${page.getString("title")}")).getJSONObject("claims").getJSONArray("P154")
                // The newest logo is marked as preferred, or stands last.
                val all = (0 until claims.length()).map { claims.getJSONObject(it) }
                (all.firstOrNull { it.optString("rank") == "preferred" } ?: all.last())
                    .getJSONObject("mainsnak").getJSONObject("datavalue").getString("value")
            })
        }.mapNotNull { (page, file) ->
            try {
                val f = file.get(12, TimeUnit.SECONDS)
                "File:$f" to (page.optJSONObject("terms")?.optJSONArray("label")?.optString(0) ?: f.substringBeforeLast('.'))
            } catch (e: Exception) { null }
        }
        if (files.isEmpty()) return emptyList()
        val info = JSONObject(text("$COMMONS&titles=${files.joinToString("%7C") { URLEncoder.encode(it.first, "UTF-8") }}"))
            .getJSONObject("query").getJSONObject("pages")
        val urls = info.keys().asSequence().map { info.getJSONObject(it) }
            .associate { it.getString("title") to it.optJSONArray("imageinfo")?.optJSONObject(0)?.optString("thumburl") }
        return files.mapNotNull { (file, label) -> urls[file.replace('_', ' ')]?.let { Found(label, it) } }
    }

    /** The icons of apps in Egypt. */
    private fun apps(q: String): List<Found> {
        val list = JSONObject(text("$APPS&term=$q")).getJSONArray("results")
        return (0 until list.length()).map { list.getJSONObject(it) }
            .map { Found(it.getString("trackName"), it.getString("artworkUrl100").replace("100x100bb", "256x256bb")) }
    }

    private fun text(url: String) = read(url, MAX_TEXT).toString(Charsets.UTF_8)

    private fun read(url: String, max: Int): ByteArray {
        val u = URL(url)
        if (u.protocol != "https" || HOSTS.none { u.host == it || u.host.endsWith(".$it") }) throw IOException("not a known address")
        val c = u.openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 10_000
            c.readTimeout = 10_000
            c.instanceFollowRedirects = false
            c.setRequestProperty("User-Agent", "Mint")
            if (c.responseCode != 200) throw IOException("HTTP ${c.responseCode}")
            val out = ByteArrayOutputStream()
            c.inputStream.use { input ->
                val buffer = ByteArray(16 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    if (out.size() > max) throw IOException("the file is larger than expected")
                }
            }
            return out.toByteArray()
        } finally {
            c.disconnect()
        }
    }

    /** Drawn again as a small square on white, so only pixels of a known size are kept. */
    private fun small(bytes: ByteArray): ByteArray {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, size)
        if (size.outWidth !in 1..2000 || size.outHeight !in 1..2000) throw IOException("not a picture")
        val picture = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: throw IOException("not a picture")
        val square = Bitmap.createBitmap(SIDE, SIDE, Bitmap.Config.ARGB_8888)
        // App icons fill the square. A wide logo keeps a margin.
        val room = if (picture.width == picture.height && !picture.hasAlpha()) SIDE.toFloat() else SIDE * 0.84f
        val scale = room / maxOf(picture.width, picture.height)
        val w = (picture.width * scale).toInt().coerceAtLeast(1)
        val h = (picture.height * scale).toInt().coerceAtLeast(1)
        Canvas(square).apply {
            drawColor(Color.WHITE)
            drawBitmap(picture, null, Rect((SIDE - w) / 2, (SIDE - h) / 2, (SIDE + w) / 2, (SIDE + h) / 2), Paint(Paint.FILTER_BITMAP_FLAG))
        }
        val out = ByteArrayOutputStream()
        @Suppress("DEPRECATION")
        square.compress(if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else Bitmap.CompressFormat.WEBP, 88, out)
        return out.toByteArray()
    }

    private companion object {
        const val SIDE = 128
        const val MAX_TEXT = 1_000_000
        const val MAX_IMAGE = 1_000_000
        val HOSTS = listOf("www.wikidata.org", "commons.wikimedia.org", "upload.wikimedia.org", "itunes.apple.com", "mzstatic.com")
        const val WIKIDATA = "https://www.wikidata.org/w/api.php?action=query&format=json&generator=search&gsrlimit=6&prop=pageterms&wbptterms=label&wbptlanguage=en"
const val CLAIMS = "https://www.wikidata.org/w/api.php?action=wbgetclaims&format=json&property=P154"
        const val COMMONS = "https://commons.wikimedia.org/w/api.php?action=query&format=json&prop=imageinfo&iiprop=url&iiurlwidth=256"
        const val APPS = "https://itunes.apple.com/search?entity=software&country=eg&limit=12"
    }
}
