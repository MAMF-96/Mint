package com.mamf.mint

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** The Add panel over whatever is on the screen. Runs quickAdd in main.dart, in an engine of its own. */
class AddActivity : MainActivity() {
    override val isPanel = true

    override fun getBackgroundMode() = BackgroundMode.transparent

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mint/panel").setMethodCallHandler { call, result ->
            if (call.method != "close") return@setMethodCallHandler result.notImplemented()
            result.success(null)
            call.argument<String>("text")?.let { Toast.makeText(applicationContext, it, Toast.LENGTH_LONG).show() }
            if (call.argument<Boolean>("changed") == true) Arrivals.changed(applicationContext)
            if (call.argument<Boolean>("open") == true) {
                startActivity(
                    Intent(this, MainActivity::class.java).setAction(ACTION_ADD)
                        // CLEAR_TOP closes a camera or picker over MainActivity, which then gets this in onNewIntent.
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                )
            }
            finishAndRemoveTask()
        }
    }

    companion object {
        /** CLEAR_TASK: one left open before could have an old date, old accounts, or be from before there was a PIN. */
        fun intent(context: Context): Intent = Intent(context, AddActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)

        fun pending(context: Context): PendingIntent = PendingIntent.getActivity(
            context, 0, intent(context), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }
}
