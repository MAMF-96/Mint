package com.mamf.mint

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * The Android side of update_service.dart, and the only code in Mint that goes
 * online. It reads this project's releases on GitHub and sends nothing about the user.
 */
class Updater(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "mint/update")
    private var busy = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "latest" -> inBackground(result) { latest() }
                "allowed" -> result.success(activity.packageManager.canRequestPackageInstalls())
                "allow" -> {
                    activity.startActivity(
                        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")),
                    )
                    result.success(null)
                }
                "install" -> {
                    if (busy) return@setMethodCallHandler result.error("busy", null, null)
                    busy = true
                    inBackground(result) {
                        try {
                            install(call.argument<String>("url")!!, call.argument<Number>("size")!!.toLong(), call.argument("sha256"))
                            null
                        } finally {
                            busy = false
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun inBackground(result: MethodChannel.Result, work: () -> Any?) {
        Thread {
            try {
                val value = work()
                activity.runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                activity.runOnUiThread { result.error("update_failed", e.message, null) }
            }
        }.start()
    }

    /** GitHub's answer about the newest release, or null when there is none yet. */
    private fun latest(): String? {
        val c = open("https://api.github.com/repos/$REPO/releases/latest")
        try {
            if (c.responseCode == 404) return null
            if (c.responseCode != 200) throw IOException("HTTP ${c.responseCode}")
            return c.inputStream.bufferedReader().readText()
        } finally {
            c.disconnect()
        }
    }

    /** Hands the file to Android, which then asks the user. */
    private fun install(url: String, size: Long, sha256: String?) {
        require(url.startsWith("https://github.com/$REPO/releases/download/")) { "unexpected address" }
        val installer = activity.packageManager.packageInstaller
        installer.mySessions.forEach { installer.abandonSession(it.sessionId) }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        // Android refuses any other app, an older version, and a file signed with another key.
        params.setAppPackageName(activity.packageName)
        params.setSize(size)
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                download(url, size, sha256, session)
                val status = Intent(activity, UpdateReceiver::class.java)
                val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                session.commit(
                    PendingIntent.getBroadcast(activity, 0, status, PendingIntent.FLAG_UPDATE_CURRENT or mutable).intentSender,
                )
            }
        } catch (e: Exception) {
            runCatching { installer.abandonSession(id) }
            throw e
        }
    }

    private fun download(url: String, size: Long, sha256: String?, session: PackageInstaller.Session) {
        val c = open(url)
        try {
            if (c.responseCode != 200) throw IOException("HTTP ${c.responseCode}")
            val digest = MessageDigest.getInstance("SHA-256")
            var done = 0L
            var shown = -1
            session.openWrite("mint.apk", 0, size).use { out ->
                c.inputStream.use { input ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        done += n
                        if (done > size) throw IOException("the file is larger than expected")
                        out.write(buffer, 0, n)
                        digest.update(buffer, 0, n)
                        val percent = (done * 100 / size).toInt()
                        if (percent != shown) {
                            shown = percent
                            activity.runOnUiThread { channel.invokeMethod("progress", percent) }
                        }
                    }
                }
                session.fsync(out)
            }
            if (done != size) throw IOException("the download stopped early")
            val actual = digest.digest().joinToString("") { "%02x".format(it) }
            if (sha256 != null && !actual.equals(sha256, ignoreCase = true)) throw IOException("the file is damaged")
        } finally {
            c.disconnect()
        }
    }

    /** Follows redirects, but never from https to http. */
    private fun open(url: String) = (URL(url).openConnection() as HttpURLConnection).apply {
        connectTimeout = 15_000
        readTimeout = 30_000
        setRequestProperty("User-Agent", "Mint")
    }

    companion object {
        private const val REPO = "MAMF-96/Mint"

        /** Android's install dialog. It cannot open while Mint is in the background, so it waits here. */
        private var waiting: Intent? = null
        private var inFront: Activity? = null

        fun onResume(activity: Activity) {
            inFront = activity
            waiting?.let(activity::startActivity)
            waiting = null
        }

        fun onPause() {
            inFront = null
        }

        fun ask(dialog: Intent) {
            inFront?.startActivity(dialog) ?: run { waiting = dialog }
        }
    }
}

/** Android's answer about the file: normally "ask the user", which opens its own install dialog. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION") // The typed version needs Android 13.
                intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)?.let(Updater::ask)
            }
            // The user said no, or it worked.
            PackageInstaller.STATUS_FAILURE_ABORTED, PackageInstaller.STATUS_SUCCESS -> Unit
            else -> Toast.makeText(context, R.string.update_refused, Toast.LENGTH_LONG).show()
        }
    }
}
