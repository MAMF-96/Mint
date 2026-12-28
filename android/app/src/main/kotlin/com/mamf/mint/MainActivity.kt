package com.mamf.mint

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

// FlutterFragmentActivity is required by local_auth.
class MainActivity : FlutterFragmentActivity() {
    private var smsResult: MethodChannel.Result? = null
    private var addRequested = false
    private val capture = CaptureChannel(this)

    /** Null when Android only brings the app back, from Recents or after it was killed: that must not repeat the action. */
    var launchIntent: Intent? = null
        private set

    override fun onCreate(savedInstanceState: Bundle?) {
        // Once per process: a second activity can start while the first waits for a picker.
        if (savedInstanceState == null && !started) deletePickerLeftovers()
        started = true
        // Before super, which can already start the Flutter engine.
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) launchIntent = intent
        super.onCreate(savedInstanceState)
    }

    /** Plain-text copies flutter_file_dialog and glance_native.dart leave when the app is killed during an import or export. */
    private fun deletePickerLeftovers() {
        // Imports: file_dialog-<uuid>/. Exports: the file name from settings_screen.dart plus random digits.
        val prefixes = listOf("file_dialog-", "mint-backup-", "mint-transactions-", "mint-report-", "mint-work-", "camera")
        cacheDir.listFiles()?.filter { f -> prefixes.any { f.name.startsWith(it) } }?.forEach { it.deleteRecursively() }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        addRequested = launchIntent?.action == ACTION_ADD
        Glance(this, flutterEngine.dartExecutor.binaryMessenger)
        Camera(this, flutterEngine.dartExecutor.binaryMessenger)
        Receipts(this, flutterEngine.dartExecutor.binaryMessenger)
        Updater(this, flutterEngine.dartExecutor.binaryMessenger)
        Prices(this, flutterEngine.dartExecutor.binaryMessenger)
        capture.attach(flutterEngine.dartExecutor.binaryMessenger, launchIntent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mint/native").setMethodCallHandler { call, result ->
            when (call.method) {
                "requestSms" -> requestSms(result)
                "hasSms" -> result.success(hasSms())
                "readSms" -> readSms((call.arguments as Number).toLong(), result)
                "uptime" -> result.success(SystemClock.elapsedRealtime())
                "shrinkPhoto" -> shrinkPhoto(call.arguments as String, result)
                "setSecure" -> {
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                }
                "takeAddRequest" -> {
                    result.success(addRequested)
                    addRequested = false
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        Updater.onResume(this)
    }

    override fun onPause() {
        Updater.onPause()
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == ACTION_ADD) addRequested = true
        capture.onIntent(intent)
    }

    private fun hasSms() = checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED

    private fun requestSms(result: MethodChannel.Result) {
        if (hasSms()) return result.success(true)
        smsResult?.success(false)
        smsResult = result
        requestPermissions(arrayOf(Manifest.permission.READ_SMS), SMS_REQUEST)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        capture.onPermissionResult(requestCode)
        if (requestCode != SMS_REQUEST) return
        smsResult?.success(hasSms())
        smsResult = null
    }

    private fun readSms(since: Long, result: MethodChannel.Result) {
        if (!hasSms()) return result.error("denied", "SMS permission is off", null)
        Thread {
            val rows = ArrayList<Map<String, Any?>>()
            try {
                contentResolver.query(
                    Uri.parse("content://sms/inbox"),
                    arrayOf("address", "body", "date"),
                    "date >= ?",
                    arrayOf(since.toString()),
                    "date ASC",
                )?.use { c ->
                    while (c.moveToNext()) {
                        rows.add(mapOf("sender" to c.getString(0), "body" to c.getString(1), "date" to c.getLong(2)))
                    }
                }
                runOnUiThread { result.success(rows) }
            } catch (e: Exception) {
                runOnUiThread { result.error("read_failed", e.message, null) }
            }
        }.start()
    }

    private fun shrinkPhoto(path: String, result: MethodChannel.Result) {
        Thread {
            try {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                val longest = maxOf(bounds.outWidth, bounds.outHeight)
                if (longest <= 0) throw IllegalArgumentException("not a picture")
                // Powers of two here, so a huge photo never fills memory; the exact size below.
                val options = BitmapFactory.Options().apply { inSampleSize = Integer.highestOneBit(maxOf(1, longest / MAX_PHOTO)) }
                val raw = BitmapFactory.decodeFile(path, options) ?: throw IllegalArgumentException("not a picture")
                val turn = when (ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
                val scale = minOf(1f, MAX_PHOTO.toFloat() / maxOf(raw.width, raw.height))
                val matrix = Matrix().apply { postScale(scale, scale); postRotate(turn) }
                val out = ByteArrayOutputStream()
                val written = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
                    .compress(Bitmap.CompressFormat.JPEG, 80, out)
                if (!written) throw IllegalStateException("cannot write the picture")
                val bytes = out.toByteArray()
                runOnUiThread { result.success(bytes) }
            } catch (e: Throwable) { // OutOfMemoryError is not an Exception.
                runOnUiThread { result.error("bad_photo", e.message, null) }
            }
        }.start()
    }

    companion object {
        private var started = false
        private const val MAX_PHOTO = 1600
        const val ACTION_ADD = "com.mamf.mint.ADD"
        private const val SMS_REQUEST = 4301
    }
}
