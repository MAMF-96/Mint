package com.mamf.mint

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * The Android side of price_service.dart: reads one public file of exchange rates
 * and metal prices. Every phone asks for the same file, so the request tells
 * nothing about the user. Never add a currency, an amount or an id to it.
 */
class Prices(private val activity: Activity, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "mint/prices").setMethodCallHandler { call, result ->
            if (call.method != "latest") return@setMethodCallHandler result.notImplemented()
            Thread {
                try {
                    val text = try { read(MAIN) } catch (e: IOException) { read(SPARE) }
                    activity.runOnUiThread { result.success(text) }
                } catch (e: Exception) {
                    activity.runOnUiThread { result.error("prices_failed", e.message, null) }
                }
            }.start()
        }
    }

    private fun read(url: String): String {
        val c = URL(url).openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 15_000
            c.readTimeout = 15_000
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
                    if (out.size() > MAX_BYTES) throw IOException("the file is larger than expected")
                }
            }
            return out.toString("UTF-8")
        } finally {
            c.disconnect()
        }
    }

    private companion object {
        const val MAX_BYTES = 200_000
        const val MAIN = "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json"
        const val SPARE = "https://latest.currency-api.pages.dev/v1/currencies/usd.min.json"
    }
}
