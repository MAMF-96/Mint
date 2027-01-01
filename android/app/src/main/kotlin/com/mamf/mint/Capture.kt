package com.mamf.mint

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.provider.Settings
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.AtomicFile
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File

/** What bank messages and payment notifications share. Dart decides what is on and sends it here. */
object Capture {
    const val ACTION_REVIEW = "com.mamf.mint.REVIEW"
    const val TXN = "txn"
    private const val ALERT = 4310
    private const val ADDED = 4311
    private const val CHANNEL = "bank_messages"
    private const val MAX_KEPT = 200
    private const val MAX_AGE = 30L * 24 * 60 * 60 * 1000

    fun prefs(context: Context): SharedPreferences = context.getSharedPreferences("capture", Context.MODE_PRIVATE)

    /** Both parts are off in the manifest, so Android does not even start them until the user asks. */
    fun configure(context: Context, settings: Map<*, *>) {
        val notifications = settings["notifications"] == true
        prefs(context).edit()
            .putBoolean("notifications", notifications)
            .putStringSet("blocked", (settings["blocked"] as? List<*>).orEmpty().map { "$it" }.toSet())
            .putStringSet("keywords", (settings["keywords"] as? List<*>).orEmpty().map { "$it".trim() }.filter { it.isNotEmpty() }.toSet())
            .putBoolean("alerts", settings["alerts"] == true)
            .putBoolean("auto", settings["auto"] == true)
            .putString("addedTitle", settings["addedTitle"] as? String)
            .putString("addedText", settings["addedText"] as? String)
            .putString("title", settings["title"] as? String)
            .putString("text", settings["text"] as? String)
            .putString("channel", settings["channel"] as? String)
            .apply()
        enable(context, SmsReceiver::class.java, settings["liveSms"] == true)
        val started = enable(context, PaymentListener::class.java, notifications)
        if (!notifications) delete(context)
        if (started && hasNotificationAccess(context)) {
            runCatching { NotificationListenerService.requestRebind(ComponentName(context, PaymentListener::class.java)) }
        }
        // The app is open and shows what is waiting.
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.cancel(ALERT)
        manager.activeNotifications.filter { it.id == ADDED }.forEach { manager.cancel(it.tag, ADDED) }
    }

    /** True if this switched the component on. */
    private fun enable(context: Context, type: Class<*>, on: Boolean): Boolean {
        val part = ComponentName(context, type)
        val state =
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val old = context.packageManager.getComponentEnabledSetting(part)
        if (old == state || (!on && old == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)) return false
        context.packageManager.setComponentEnabledSetting(part, state, PackageManager.DONT_KILL_APP)
        return on
    }

    fun hasNotificationAccess(context: Context): Boolean =
        Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners").orEmpty().split(':')
            .any { ComponentName.unflattenFromString(it) == ComponentName(context, PaymentListener::class.java) }

    // The app checks each message again with a finer parser (text_parser.dart). This one only has to be quick and strict about codes.
    private const val CURRENCY =
        "EGP|L\\.?E\\.?|USD|US\\$|\\$|EUR|€|GBP|£|SAR|AED|KWD|QAR|جنيه|ج\\.?\\s?م|دولار|يورو|ريال|درهم|دينار"
    private const val DIGIT = "[0-9٠-٩]"
    private val money = Regex("(?:$CURRENCY)\\s*$DIGIT|$DIGIT\\s*(?:$CURRENCY)", RegexOption.IGNORE_CASE)
    private val moved = Regex(
        "purchase|IPN|spent|debited|deducted|withdraw|paid|payment|charged|transfer|sent|credited|deposit|received|refund|salary|cashback" +
            "|خصم|شراء|سحب|دفع|سداد|استخدام|مشتريات|تحويل|[إا]رسال|[إا]يداع|[إا]ضاف|[أا]ضيف|استلام|استلمت|استرداد|مرتب|راتب",
        RegexOption.IGNORE_CASE,
    )
    private val receiptCode = Regex(
        "(?<![A-Za-z])(?:approval|auth(?:ori[sz]ation)?|ref(?:erence)?) code|رمز (?:العملية|الموافقة|التفويض|المرجع)",
        RegexOption.IGNORE_CASE,
    )
    /** With this even a receipt's code is one to type in. */
    private val ask = Regex(
        "(?<![A-Za-z])(?:enter|confirm)(?![A-Za-z])|(?<![ء-ي])[أا]دخل|لتأكيد|ل[إا]تمام|code(?: is)?[ :]*$DIGIT{4,8}[ ,.]*to(?![A-Za-z])",
        RegexOption.IGNORE_CASE,
    )
    private val secret = Regex(
        "(?<![A-Za-z])(?:OTP|CVV|PIN|code|passcode|password)(?![A-Za-z])|one[- ]?time|verif|do not share|don't share|never share" +
            "|كود|رمز|الرقم السري|كلمة (?:السر|المرور)|لا تشارك",
        RegexOption.IGNORE_CASE,
    )

    /** [from] is who sent it: a keyword of the user can be that too. */
    fun looksLikePayment(context: Context, text: String, from: String = ""): Boolean =
        money.containsMatchIn(text) && (moved.containsMatchIn(text) || hasKeyword(context, "$from\n$text")) &&
            !secret.containsMatchIn(if (ask.containsMatchIn(text)) text else receiptCode.replace(text, ""))

    private fun hasKeyword(context: Context, text: String) =
        prefs(context).getStringSet("keywords", null).orEmpty().any { text.contains(it, ignoreCase = true) }

    /**
     * Says that a bank message came, or what was [recorded], as the map of CaptureNative.answer. A locked phone
     * that hides private notifications shows neither amount nor name. [tag] replaces an earlier one.
     */
    fun alert(context: Context, recorded: Map<*, *>? = null, tag: String? = null) {
        val added = recorded != null
        if (!prefs(context).getBoolean("alerts", true)) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        val words = prefs(context)
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                words.getString("channel", null) ?: "Bank messages",
                NotificationManager.IMPORTANCE_DEFAULT,
            ),
        )
        val txn = (recorded?.get("txn") as? Number)?.toInt()
        val open = PendingIntent.getActivity(
            context,
            // One for each transaction, or the newest would replace what the others open.
            if (added) 10 + (txn ?: 0) else 1,
            // CLEAR_TOP closes a camera or picker over MainActivity, which then gets this in onNewIntent.
            Intent(context, MainActivity::class.java)
                .setAction(if (added) Intent.ACTION_MAIN else ACTION_REVIEW)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .apply { if (txn != null) putExtra(TXN, txn) },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        fun build(title: String, text: String) = Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(open)
            .setAutoCancel(true)
        val plain = build(
            words.getString(if (added) "addedTitle" else "title", null) ?: "New bank message",
            words.getString(if (added) "addedText" else "text", null) ?: "Tap to open Mint.",
        ).build()
        if (recorded == null) return manager.notify(ALERT, plain)
        // Each of its own, so one payment does not hide another.
        val name = tag ?: "${System.nanoTime()}"
        val text = "${recorded["text"]}"
        val shown = build("${recorded["title"]}", text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(plain)
            .setOnlyAlertOnce(true)
        (recorded["about"] as? String)?.takeIf { it.isNotEmpty() }?.let { shown.setSubText(it) }
        if (txn != null) for (a in (recorded["actions"] as? List<*>).orEmpty()) {
            val action = a as? Map<*, *> ?: continue
            val tap = Intent(context, TrackedReceiver::class.java)
                // Makes each button an intent of its own.
                .setData(Uri.parse("mint://tracked/$txn/${action["id"]}"))
                .putExtra(TXN, txn).putExtra("answer", "${action["id"]}").putExtra("tag", name)
            val send = PendingIntent.getBroadcast(context, 0, tap, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val button = Notification.Action.Builder(null, "${action["label"]}", send)
            // Nobody else changes it on a locked phone.
            if (Build.VERSION.SDK_INT >= 31) button.setAuthenticationRequired(true)
            shown.addAction(button.build())
        }
        manager.notify(name, ADDED, shown.build())
    }

    fun clear(context: Context, tag: String?) = context.getSystemService(NotificationManager::class.java).cancel(tag, ADDED)

    fun canReadSms(context: Context) =
        context.checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED

    fun readSms(context: Context, since: Long, result: MethodChannel.Result) {
        if (!canReadSms(context)) return result.error("denied", "SMS permission is off", null)
        val main = Handler(Looper.getMainLooper())
        Thread {
            val rows = ArrayList<Map<String, Any?>>()
            try {
                context.contentResolver.query(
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
                main.post { result.success(rows) }
            } catch (e: Exception) {
                main.post { result.error("read_failed", e.message, null) }
            }
        }.start()
    }

    // Payment notifications wait in a file only this app can read, one JSON object a line, until the app is opened.

    private fun file(context: Context) = AtomicFile(File(context.filesDir, "payment_notifications"))

    @Synchronized
    fun read(context: Context): List<String> =
        runCatching { file(context).readFully().decodeToString().lines().filter { it.isNotBlank() } }.getOrDefault(emptyList())

    @Synchronized
    fun keep(context: Context, app: String, label: String, text: String, date: Long) {
        // Switched off while a notification was on its way.
        if (!prefs(context).getBoolean("notifications", false)) return
        val line = JSONObject(mapOf("app" to app, "label" to label, "text" to text, "date" to date)).toString()
        val oldest = System.currentTimeMillis() - MAX_AGE
        val lines = read(context).filter { runCatching { JSONObject(it).getLong("date") >= oldest }.getOrDefault(false) }
        if (line in lines) return
        write(context, (lines + line).takeLast(MAX_KEPT))
    }

    @Synchronized
    fun forget(context: Context, gone: Set<String>) {
        val left = read(context).filter { it !in gone }
        if (left.isEmpty()) delete(context) else write(context, left)
    }

    @Synchronized
    private fun delete(context: Context) = file(context).delete()

    private fun write(context: Context, lines: List<String>) {
        val file = file(context)
        val out = file.startWrite()
        try {
            out.write(lines.joinToString("\n").encodeToByteArray())
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
        }
    }
}

/**
 * Lets Dart record a bank SMS as it arrives (recordArrived in settings_repository.dart): in the open app, or in
 * an engine without a screen when there is none. One at a time, on the main thread.
 */
object Arrivals {
    /** Of the open app, or null. */
    var app: MethodChannel? = null
    /** [again] is the second try, by [RecordJob]. */
    private class Message(
        val context: Context,
        val question: Map<String, Any>,
        val again: Boolean,
        val done: () -> Unit,
        /** Of the notification whose button was tapped, or null for a message. */
        val tag: String? = null,
    )

    private val waiting = ArrayDeque<Message>()
    private var busy = false

    /** Stops the work on the widgets, when that is what runs: a message has seconds, they can wait. */
    private var makeWay: (() -> Unit)? = null

    /** Android gives a receiver 10 seconds, and a job minutes. */
    private const val LIMIT = 8500L
    private const val LIMIT_AGAIN = 60_000L

    fun add(context: Context, text: String, again: Boolean, done: () -> Unit) {
        waiting.add(Message(context, mapOf("text" to text, "minutes" to if (again) 15 else 1), again, done))
        makeWay?.invoke()
        next()
    }

    fun answer(context: Context, txn: Int, answer: String, tag: String, done: () -> Unit) {
        waiting.add(Message(context, mapOf("txn" to txn, "answer" to answer), false, done, tag))
        makeWay?.invoke()
        next()
    }

    /** The Add panel wrote to the data. An open app shows it and keeps the widgets right. */
    fun changed(context: Context) {
        app?.invokeMethod("changed", null) ?: WidgetJob.schedule(context)
    }

    /** Has the widgets' numbers worked out again. */
    fun refreshWidgets(context: Context, done: () -> Unit) {
        waiting.add(Message(context, mapOf("widgets" to true), true, done))
        next()
    }

    private fun next() {
        if (busy) return
        val message = waiting.removeFirstOrNull() ?: return
        val context = message.context
        val question = message.question
        busy = true
        val main = Handler(Looper.getMainLooper())
        var engine: FlutterEngine? = null
        var over = false
        // Whatever goes wrong, the user hears of the message and finds it in the app.
        fun finish(answer: Any?) {
            if (over) return
            over = true
            makeWay = null
            main.removeCallbacksAndMessages(null)
            val told = answer as? Map<*, *>
            if ("widgets" in question) {
                // The open app may have hidden the amounts meanwhile.
                if (app == null) (told?.get("glance") as? String)?.let { GlanceWidget.store(context, it) }
            } else if (message.tag != null) {
                // A button that could not do its work leaves its notification, to be tapped again.
                if (told?.get("outcome") == "added") Capture.alert(context, told, message.tag)
                if (told?.get("outcome") == "nothing") Capture.clear(context, message.tag)
            } else when (told?.get("outcome")) {
                "nothing" -> {}
                "added" -> Capture.alert(context, told)
                "waiting" -> Capture.alert(context)
                // A slow phone, or its SMS app has not saved the message yet.
                else -> if (message.again || !RecordJob.schedule(context, "${question["text"]}")) Capture.alert(context)
            }
            if (told?.get("outcome") == "added" || message.tag != null) WidgetJob.schedule(context)
            if (engine != null) app?.invokeMethod("changed", null)
            // Not inside a call from the engine itself.
            main.post {
                engine?.destroy()
                message.done()
                busy = false
                next()
            }
        }
        if ("widgets" in question) {
            makeWay = {
                finish(null)
                WidgetJob.schedule(context)
            }
        }
        main.postDelayed({ finish(null) }, if (message.again) LIMIT_AGAIN else LIMIT)
        try {
            val open = app
            if (open != null) {
                open.invokeMethod("arrived", question, object : MethodChannel.Result {
                    override fun success(result: Any?) = finish(result)
                    override fun error(code: String, message: String?, details: Any?) = finish(null)
                    override fun notImplemented() = finish(null)
                })
                return
            }
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(context)
            loader.ensureInitializationComplete(context, null)
            val made = FlutterEngine(context)
            engine = made
            val messenger = made.dartExecutor.binaryMessenger
            MethodChannel(messenger, "mint/native").setMethodCallHandler { call, result ->
                if (call.method == "readSms") {
                    Capture.readSms(context, (call.arguments as Number).toLong(), result)
                } else {
                    result.notImplemented()
                }
            }
            MethodChannel(messenger, "mint/arrived").setMethodCallHandler { call, result ->
                if (call.method == "message") {
                    result.success(question)
                } else {
                    result.success(null)
                    finish(call.arguments)
                }
            }
            made.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "smsArrived"))
        } catch (e: Throwable) {
            finish(null)
        }
    }
}

/** Keeps the widgets true while the app is closed: after a bank message, and when their day is over. */
class WidgetJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Arrivals.refreshWidgets(applicationContext) { jobFinished(params, false) }
        return true
    }

    override fun onStopJob(params: JobParameters) = false

    companion object {
        fun schedule(context: Context) {
            if (!GlanceWidget.showsAmounts(context) || !GlanceWidget.placed(context)) return
            runCatching {
                val job = JobInfo.Builder(ID, ComponentName(context, WidgetJob::class.java))
                    .setMinimumLatency(1_000)
                    .setOverrideDeadline(10_000)
                    .build()
                context.getSystemService(JobScheduler::class.java).schedule(job)
            }
        }

        private const val ID = 7301
    }
}

/** Runs only when an SMS arrives and the user asked for messages to be recorded or to be told. Stores nothing: the app reads the inbox itself. */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val parts = runCatching { Telephony.Sms.Intents.getMessagesFromIntent(intent) }.getOrNull().orEmpty()
        val text = parts.joinToString("") { it.displayMessageBody.orEmpty() }
        if (!Capture.looksLikePayment(context, text, parts.firstOrNull()?.displayOriginatingAddress.orEmpty())) return
        if (!Capture.prefs(context).getBoolean("auto", false) || !Capture.canReadSms(context)) return Capture.alert(context)
        val pending = goAsync()
        Arrivals.add(context.applicationContext, text, again = false) { pending.finish() }
    }
}

/** A button of the notification about a recorded payment. */
class TrackedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val answer = intent.getStringExtra("answer") ?: return
        val pending = goAsync()
        Arrivals.answer(context.applicationContext, intent.getIntExtra(Capture.TXN, 0), answer, intent.getStringExtra("tag").orEmpty()) {
            pending.finish()
        }
    }
}

/** Tries once more, seconds later, what could not be recorded as it arrived. */
class RecordJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val text = params.extras.getString("text") ?: return false
        Arrivals.add(applicationContext, text, again = true) { jobFinished(params, false) }
        return true
    }

    override fun onStopJob(params: JobParameters) = false

    companion object {
        fun schedule(context: Context, text: String): Boolean = runCatching {
            val job = JobInfo.Builder(text.hashCode(), ComponentName(context, RecordJob::class.java))
                .setMinimumLatency(3_000)
                .setOverrideDeadline(15_000)
                .setExtras(PersistableBundle().apply { putString("text", text) })
                .build()
            context.getSystemService(JobScheduler::class.java).schedule(job) == JobScheduler.RESULT_SUCCESS
        }.getOrDefault(false)
    }
}

/** Keeps payment notifications of bank and wallet apps. Runs only with the user's notification access. */
class PaymentListener : NotificationListenerService() {
    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val app = sbn.packageName
        val n = sbn.notification
        if (app == packageName || sbn.isOngoing || n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        if (app in Capture.prefs(this).getStringSet("blocked", null).orEmpty() || isMessaging(app, n)) return
        val extras = n.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val body = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))
            ?.toString().orEmpty()
        // All of it, so a code further down is not cut off before the check.
        val text = "$title\n$body".trim()
        if (!Capture.looksLikePayment(this, text)) return
        // The app's own time stays the same when it posts a notification again.
        val date = n.`when`.takeIf { it in sbn.postTime - DAY..sbn.postTime } ?: sbn.postTime
        Capture.keep(this, app, label(app, n), text.take(1000), date)
    }

    private fun isMessaging(app: String, n: Notification): Boolean =
        app == Telephony.Sms.getDefaultSmsPackage(this) || messaging.containsMatchIn(app) ||
            n.category in categories || n.extras.containsKey(Notification.EXTRA_MESSAGES)

    private fun label(app: String, n: Notification): String = runCatching {
        // Android hides most apps from Mint, but a notification carries its app's details.
        @Suppress("DEPRECATION")
        val info = n.extras.getParcelable<ApplicationInfo>("android.appInfo") ?: packageManager.getApplicationInfo(app, 0)
        packageManager.getApplicationLabel(info).toString()
    }.getOrDefault(app)

    companion object {
        private const val DAY = 24L * 60 * 60 * 1000
        private val categories = setOf(Notification.CATEGORY_MESSAGE, Notification.CATEGORY_EMAIL, Notification.CATEGORY_CALL)
        private val messaging = Regex(
            "whatsapp|telegram|securesms|messag|messenger|facebook|instagram|viber|snapchat|discord|slack|skype|\\.teams|\\.imo|wechat|\\.mm$" +
                "|\\.line\\.|\\.mms|\\.sms|truecaller|android\\.gm$|outlook|\\.mail|email|twitter|tiktok|musically",
            RegexOption.IGNORE_CASE,
        )
    }
}
