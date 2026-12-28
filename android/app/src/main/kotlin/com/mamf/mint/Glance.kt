package com.mamf.mint

import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.net.Uri
import android.provider.DocumentsContract
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.DataInputStream
import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException
import java.text.Normalizer
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec
import kotlin.math.abs

/** The Android side of glance_native.dart: widgets, flip sensor, encryption, backup folder. */
class Glance(private val activity: MainActivity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, SensorEventListener, DefaultLifecycleObserver {
    private val channel = MethodChannel(messenger, "mint/glance")
    private val prefs = GlanceWidget.prefs(activity)
    private var tab: String? = activity.launchIntent?.getStringExtra(GlanceWidget.EXTRA_TAB)

    init {
        channel.setMethodCallHandler(this)
        activity.addOnNewIntentListener { tab = it.getStringExtra(GlanceWidget.EXTRA_TAB) ?: tab }
        activity.lifecycle.addObserver(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "push" -> {
                // commit: what was hidden must be off the disk before the app goes on.
                prefs.edit().putString(GlanceWidget.DATA, call.arguments as String).commit()
                GlanceWidget.refreshAll(activity)
                result.success(null)
            }
            "takeTab" -> {
                result.success(tab)
                tab = null
            }
            "watchFlip" -> {
                watching = call.arguments == true
                listen()
                result.success(sensor != null)
            }
            "crypt" -> inBackground(result) {
                crypt(call)
                null
            }
            "pickFolder" -> pickFolder(result)
            "folder" -> inBackground(result) { folder()?.let(::nameOf) }
            "keepBackups" -> {
                prefs.edit().remove(FILES).commit()
                result.success(null)
            }
            "writeBackup" -> inBackground(result) {
                writeBackup(call.argument("name")!!, File(call.argument<String>("path")!!), call.argument("keep")!!)
                null
            }
            else -> result.notImplemented()
        }
    }

    private fun inBackground(result: MethodChannel.Result, action: () -> Any?) {
        Thread {
            try {
                val value = action()
                activity.runOnUiThread { result.success(value) }
            } catch (e: AEADBadTagException) {
                activity.runOnUiThread { result.error("bad", null, null) }
            } catch (e: Throwable) { // OutOfMemoryError is not an Exception.
                activity.runOnUiThread { result.error("failed", e.message, null) }
            }
        }.start()
    }

    // Flip to hide.

    private val sensors = activity.getSystemService(SensorManager::class.java)
    private val sensor: Sensor? = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private var watching = false
    private var downSince = 0L

    override fun onResume(owner: LifecycleOwner) = listen()

    override fun onPause(owner: LifecycleOwner) = sensors.unregisterListener(this)

    private fun listen() {
        sensors.unregisterListener(this)
        downSince = 0
        if (watching && activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
            sensors.registerListener(this, sensor ?: return, SensorManager.SENSOR_DELAY_NORMAL)
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        val (x, y, z) = event.values
        // Gravity is 9.8. Close to flat, so reading in bed does not count.
        if (z > -8.5f || abs(x) > 3 || abs(y) > 3) {
            downSince = 0
        } else if (downSince == 0L) {
            downSince = event.timestamp
        } else if (downSince != DONE && event.timestamp - downSince > 600_000_000L) {
            downSince = DONE
            channel.invokeMethod("flipped", null)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    // Encryption. sealed.dart holds the file format.

    /** Replaces what is in the file at "path". */
    private fun crypt(call: MethodCall) {
        val passphrase = Normalizer.normalize(call.argument<String>("passphrase")!!, Normalizer.Form.NFC)
        val spec = PBEKeySpec(passphrase.toCharArray(), call.argument<ByteArray>("salt"), call.argument<Int>("iterations")!!, 256)
        val key = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
        spec.clearPassword()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            if (call.argument<Boolean>("encrypt")!!) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE,
            SecretKeySpec(key, "AES"),
            GCMParameterSpec(128, call.argument<ByteArray>("nonce")),
        )
        key.fill(0)
        cipher.updateAAD(call.argument<ByteArray>("header"))
        val file = File(call.argument<String>("path")!!)
        file.writeBytes(cipher.doFinal(file.readBytes()))
    }

    // Automatic backups.

    private var picking = false

    private fun pickFolder(result: MethodChannel.Result) {
        if (picking) return result.success(null) // A double tap.
        picking = true
        var launcher: ActivityResultLauncher<Uri?>? = null
        launcher = activity.activityResultRegistry.register("mint_folder", ActivityResultContracts.OpenDocumentTree()) { uri ->
            picking = false
            launcher?.unregister()
            if (uri == null) return@register result.success(null)
            inBackground(result) {
                val old = folder()
                activity.contentResolver.takePersistableUriPermission(uri, ACCESS)
                if (uri != old) {
                    // Files in the old folder stay: Mint can no longer reach them.
                    prefs.edit().putString(FOLDER, uri.toString()).remove(FILES).commit()
                    if (old != null) activity.contentResolver.releasePersistableUriPermission(old, ACCESS)
                }
                nameOf(uri)
            }
        }
        // Answered already, with a folder picked just before Android killed the app.
        if (!picking) return launcher.unregister()
        try {
            launcher.launch(null)
        } catch (e: Exception) { // No app to pick a folder with.
            picking = false
            launcher.unregister()
            result.error("failed", e.message, null)
        }
    }

    /** The chosen folder, if Mint may still write there. */
    private fun folder(): Uri? {
        val uri = Uri.parse(prefs.getString(FOLDER, null) ?: return null)
        return uri.takeIf { activity.contentResolver.persistedUriPermissions.any { p -> p.uri == uri && p.isWritePermission } }
    }

    private fun document(folder: Uri) =
        DocumentsContract.buildDocumentUriUsingTree(folder, DocumentsContract.getTreeDocumentId(folder))

    /** Null when the folder itself was deleted. */
    private fun nameOf(folder: Uri): String? = try {
        activity.contentResolver
            .query(document(folder), arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
    } catch (e: Exception) {
        null
    }

    private fun writeBackup(name: String, data: File, keep: Int) {
        val resolver = activity.contentResolver
        val folder = folder() ?: throw FileNotFoundException("no folder")
        // Android adds a number to the name if a file has it already.
        val file = DocumentsContract.createDocument(resolver, document(folder), "application/octet-stream", name)
            ?: throw FileNotFoundException("not created")
        try {
            (resolver.openFileDescriptor(file, "w") ?: throw FileNotFoundException("not opened")).use { fd ->
                FileOutputStream(fd.fileDescriptor).use {
                    data.inputStream().use { source -> source.copyTo(it) }
                    runCatching { it.fd.sync() } // Not every folder can.
                }
            }
            (resolver.openInputStream(file) ?: throw FileNotFoundException("not opened")).use { compare(data, DataInputStream(it)) }
        } catch (e: Throwable) {
            runCatching { DocumentsContract.deleteDocument(resolver, file) }
            throw e
        }
        // Only files in this list are ever deleted.
        val files = prefs.getString(FILES, "")!!.split("\n").filter { it.isNotEmpty() } + file.toString()
        prefs.edit().putString(FILES, files.takeLast(keep).joinToString("\n")).commit()
        // The user may have moved or deleted one already.
        files.dropLast(keep).forEach { runCatching { DocumentsContract.deleteDocument(resolver, Uri.parse(it)) } }
    }

    /** In parts: a backup with many photos may not fit in memory. A copy that is too short ends in an EOFException. */
    private fun compare(data: File, copy: DataInputStream) = DataInputStream(data.inputStream()).use { source ->
        val expected = ByteArray(1 shl 16)
        val actual = ByteArray(expected.size)
        var left = data.length()
        while (left > 0) {
            val n = minOf(left, expected.size.toLong()).toInt()
            source.readFully(expected, 0, n)
            copy.readFully(actual, 0, n)
            if (!actual.contentEquals(expected)) throw IOException("the file is not complete")
            left -= n
        }
        if (copy.read() != -1) throw IOException("the file is not complete")
    }

    companion object {
        private const val DONE = -1L
        private const val FOLDER = "folder"
        private const val FILES = "files"
        private const val ACCESS = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    }
}
