package com.local.mint

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.provider.Settings
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File

/** What bank messages and payment notifications share. Dart decides what is on and sends it here. */
object Capture {
    const val ACTION_REVIEW = "com.local.mint.REVIEW"
    private const val ALERT = 4310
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
        context.getSystemService(NotificationManager::class.java).cancel(ALERT)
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
        "purchase|spent|debited|deducted|withdraw|paid|payment|charged|transfer|sent|credited|deposit|received|refund|salary|cashback" +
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

    fun looksLikePayment(text: String): Boolean =
        money.containsMatchIn(text) && moved.containsMatchIn(text) &&
            !secret.containsMatchIn(if (ask.containsMatchIn(text)) text else receiptCode.replace(text, ""))

    /** Says only that a bank message came. No amount and no name: it can show on the lock screen. */
    fun alert(context: Context) {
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
        val open = PendingIntent.getActivity(
            context,
            1,
            // CLEAR_TOP closes a camera or picker over MainActivity, which then gets this in onNewIntent.
            Intent(context, MainActivity::class.java)
                .setAction(ACTION_REVIEW)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        manager.notify(
            ALERT,
            Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(words.getString("title", null) ?: "New bank message")
                .setContentText(words.getString("text", null) ?: "Tap to add it.")
                .setContentIntent(open)
                .setAutoCancel(true)
                .build(),
        )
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

/** Runs only when an SMS arrives and the user asked to be told. Stores nothing: the app reads the inbox itself. */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val text = runCatching {
            Telephony.Sms.Intents.getMessagesFromIntent(intent).joinToString("") { it.displayMessageBody.orEmpty() }
        }.getOrDefault("")
        if (Capture.looksLikePayment(text)) Capture.alert(context)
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
        if (!Capture.looksLikePayment(text)) return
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
