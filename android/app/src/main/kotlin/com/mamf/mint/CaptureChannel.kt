package com.mamf.mint

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** The Android side of capture_native.dart. */
class CaptureChannel(private val activity: Activity) {
    private var reviewRequested = false
    private var tracked: Int? = null
    private var channel: MethodChannel? = null
    private var asked: MethodChannel.Result? = null

    fun attach(messenger: BinaryMessenger, intent: Intent?) {
        onIntent(intent)
        val channel = MethodChannel(messenger, "mint/capture")
        this.channel = channel
        Arrivals.app = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "configure" -> {
                    Capture.configure(activity, call.arguments as Map<*, *>)
                    result.success(null)
                }
                "hasLiveSms" -> result.success(hasLiveSms())
                "requestLiveSms" -> requestLiveSms(result)
                "takeReviewRequest" -> {
                    result.success(reviewRequested)
                    reviewRequested = false
                }
                "takeTracked" -> {
                    result.success(tracked)
                    tracked = null
                }
                "hasNotificationAccess" -> result.success(Capture.hasNotificationAccess(activity))
                "openNotificationAccess" -> openNotificationAccess(result)
                "readNotifications" -> result.success(Capture.read(activity))
                "forgetNotifications" -> {
                    Capture.forget(activity, (call.arguments as List<*>).map { "$it" }.toSet())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        if (Arrivals.app === channel) Arrivals.app = null
    }

    fun onIntent(intent: Intent?) {
        if (intent?.action == Capture.ACTION_REVIEW) reviewRequested = true
        intent?.getIntExtra(Capture.TXN, 0)?.takeIf { it != 0 }?.let { tracked = it }
    }

    private fun hasLiveSms() =
        activity.checkSelfPermission(Manifest.permission.RECEIVE_SMS) == PackageManager.PERMISSION_GRANTED

    private fun requestLiveSms(result: MethodChannel.Result) {
        if (hasLiveSms()) return result.success(true)
        asked?.success(false)
        asked = result
        activity.requestPermissions(arrayOf(Manifest.permission.RECEIVE_SMS), LIVE_SMS_REQUEST)
    }

    fun onPermissionResult(code: Int) {
        if (code != LIVE_SMS_REQUEST) return
        asked?.success(hasLiveSms())
        asked = null
    }

    private fun openNotificationAccess(result: MethodChannel.Result) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val part = ComponentName(activity, PaymentListener::class.java).flattenToString()
                try {
                    activity.startActivity(
                        Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                            .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, part),
                    )
                    return result.success(null)
                } catch (e: Exception) {
                    // Some phones have only the list.
                }
            }
            activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            result.success(null)
        } catch (e: Exception) {
            result.error("no_settings", e.message, null)
        }
    }

    private companion object {
        const val LIVE_SMS_REQUEST = 4302
    }
}
