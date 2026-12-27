package com.local.mint

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity is required by local_auth.
class MainActivity : FlutterFragmentActivity() {
    private var smsResult: MethodChannel.Result? = null
    private var addRequested = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        addRequested = intent?.action == ACTION_ADD
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mint/native").setMethodCallHandler { call, result ->
            when (call.method) {
                "requestSms" -> requestSms(result)
                "readSms" -> readSms((call.arguments as Number).toLong(), result)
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

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == ACTION_ADD) addRequested = true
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

    companion object {
        const val ACTION_ADD = "com.local.mint.ADD"
        private const val SMS_REQUEST = 4301
    }
}
