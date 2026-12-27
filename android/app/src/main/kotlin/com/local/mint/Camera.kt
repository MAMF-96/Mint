package com.local.mint

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.provider.MediaStore
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Takes one picture with the phone's own camera app, so Mint needs no camera permission.
 * "take" returns the path of a cache file, which Dart deletes, or null when the user goes back.
 */
class Camera(private val activity: FragmentActivity, messenger: BinaryMessenger) {
    private val folder = File(activity.cacheDir, "camera")
    private var pending: Pair<File, MethodChannel.Result>? = null

    private val launcher = activity.activityResultRegistry.register(
        "mint_camera", ActivityResultContracts.StartActivityForResult()
    ) { answer ->
        val waiting = pending
        pending = null
        if (waiting == null) {
            // The app was restarted meanwhile, so nobody will ask for the picture.
            folder.deleteRecursively()
        } else {
            val (file, result) = waiting
            val taken = answer.resultCode == Activity.RESULT_OK && file.length() > 0
            if (!taken) file.delete()
            result.success(if (taken) file.path else null)
        }
    }

    init {
        MethodChannel(messenger, "mint/camera").setMethodCallHandler { call, result ->
            if (call.method == "take") take(result) else result.notImplemented()
        }
    }

    private fun take(result: MethodChannel.Result) {
        if (pending != null) return result.success(null) // A double tap.
        try {
            folder.mkdirs()
            val file = File(folder, "${System.nanoTime()}.jpg")
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.camera", file)
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                .putExtra(MediaStore.EXTRA_OUTPUT, uri)
                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            // The flags cover the clip, not the extra.
            intent.clipData = ClipData.newRawUri("", uri)
            pending = file to result
            launcher.launch(intent)
        } catch (e: Exception) { // No camera app, or a policy that turns it off.
            pending = null
            result.error("no_camera", e.message, null)
        }
    }
}
