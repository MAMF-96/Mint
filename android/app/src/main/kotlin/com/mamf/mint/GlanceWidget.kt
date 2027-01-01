package com.mamf.mint

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.widget.RemoteViews
import org.json.JSONObject

/**
 * Home-screen widgets with data. They show the strings the app last sent
 * (glance_provider.dart) and count nothing themselves. After the time those are
 * true for, they ask Mint for new ones, and say from when theirs are until then.
 */
abstract class GlanceWidget(val kind: String, val label: Int, private val usual: Pair<Int, Int>) : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_EXPIRED, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> {
                refresh(context)
                // Also when the clock went from one day to another inside the time they are true for.
                WidgetJob.schedule(context)
            }
        }
    }

    // Also after a restart, which forgets alarms.
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = draw(context, manager, ids)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        draw(context, manager, intArrayOf(id))

    override fun onDeleted(context: Context, ids: IntArray) = Look.forget(context, ids)

    fun refresh(context: Context, ask: Boolean = true) {
        val manager = AppWidgetManager.getInstance(context)
        draw(context, manager, manager.getAppWidgetIds(ComponentName(context, javaClass)), ask)
    }

    /** [ask] for new numbers when these are out of date. Not with numbers that just came, or it would never end. */
    private fun draw(context: Context, manager: AppWidgetManager, ids: IntArray, ask: Boolean = true) {
        if (ids.isEmpty()) return
        val data = mine(context)
        if (isFresh(data)) scheduleExpiry(context, data!!.getLong("until")) else if (ask) WidgetJob.schedule(context)
        for (id in ids) {
            val (width, height) = size(context, manager, id)
            manager.updateAppWidget(id, current(context, Look.of(context, id), width, height))
        }
    }

    private fun mine(context: Context) = stored(context).optJSONObject("widgets")?.optJSONObject(kind)

    private fun isFresh(data: JSONObject?): Boolean {
        val now = System.currentTimeMillis()
        // Before "from" the phone's clock was moved back.
        return data != null && now >= data.getLong("from") && now < data.getLong("until")
    }

    /** [views] with the numbers there are now. */
    fun current(context: Context, look: Look, width: Int, height: Int): RemoteViews {
        val all = stored(context)
        val data = mine(context)
        val message = when {
            isFresh(data) -> null
            data != null -> all.optString("stale")
            else -> all.optString("hidden", context.getString(R.string.widget_open))
        }
        return views(context, all.optBoolean("rtl"), data, message, data?.optString("tab") ?: "Home", width, height, look)
    }

    /** What fits in [width] by [height] dp. [message] says why there are no numbers, or from when they are. */
    fun views(context: Context, rtl: Boolean, data: JSONObject?, message: String?, tab: String, width: Int, height: Int, look: Look): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.glance_widget)
        val plan = GardenPlan(kind, data, message, context.getString(label), look)
        fun drawn(palette: Palette) = plan.drawn(context, rtl, palette, width, height)
        if (look.colour == "phone" && Build.VERSION.SDK_INT >= 31) {
            views.setColorInt(R.id.glance_card, "setColorFilter", Palette.light.card, Palette.dark.card)
            // The launcher keeps what an earlier colour set.
            views.setInt(R.id.glance_card, "setImageAlpha", 255)
            views.setIcon(R.id.glance_art, "setImageIcon", Icon.createWithBitmap(drawn(Palette.light)), Icon.createWithBitmap(drawn(Palette.dark)))
        } else {
            // shortcut: before Android 12 the phone's dark mode shows at the next change of the numbers, drop with minSdk 31.
            val palette = Palette.of(look, Palette.isNight(context))
            views.setInt(R.id.glance_card, "setColorFilter", palette.card or 0xFF000000.toInt())
            views.setInt(R.id.glance_card, "setImageAlpha", palette.card ushr 24)
            views.setImageViewBitmap(R.id.glance_art, drawn(palette))
        }
        views.setContentDescription(android.R.id.background, plan.spoken)
        views.setOnClickPendingIntent(android.R.id.background, open(context, tab))
        return views
    }

    /** In dp. */
    fun size(context: Context, manager: AppWidgetManager, id: Int): Pair<Int, Int> {
        val options = manager.getAppWidgetOptions(id)
        val portrait = context.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        val width = options.getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH)
        val height = options.getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
        // Not known yet.
        return if (width == 0 || height == 0) usual else width to height
    }

    private fun open(context: Context, tab: String): PendingIntent = PendingIntent.getActivity(
        context,
        // Extras do not tell two intents apart, the action does.
        0,
        Intent(context, MainActivity::class.java)
            .setAction("com.mamf.mint.OPEN_$tab")
            .putExtra(EXTRA_TAB, tab)
            // CLEAR_TOP closes a camera or picker over MainActivity, which then gets this in onNewIntent.
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** Does not wake the phone: nobody sees the widget while it sleeps. */
    private fun scheduleExpiry(context: Context, at: Long) {
        val expired = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, javaClass).setAction(ACTION_EXPIRED),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        context.getSystemService(AlarmManager::class.java).setWindow(AlarmManager.RTC, at, 10 * 60 * 1000L, expired)
    }

    companion object {
        const val DATA = "data"
        const val EXTRA_TAB = "tab"
        private const val ACTION_EXPIRED = "com.mamf.mint.EXPIRED"

        fun prefs(context: Context) = context.getSharedPreferences("glance", Context.MODE_PRIVATE)

        fun stored(context: Context) = JSONObject(prefs(context).getString(DATA, null) ?: "{}")

        fun showsAmounts(context: Context) = stored(context).has("widgets")

        fun store(context: Context, data: String) {
            // commit: what was hidden must be off the disk before the app goes on.
            prefs(context).edit().putString(DATA, data).commit()
            val off = JSONObject(data).optBoolean("off")
            allow(context, !off)
            // They are gone from the home screen without onDeleted.
            if (off) Look.forgetAll(context)
            refreshAll(context)
        }

        /** With a PIN there are no widgets but AddWidget. Android takes those of a receiver that is off from the home screen and the list. */
        private fun allow(context: Context, on: Boolean) {
            val state = if (on) PackageManager.COMPONENT_ENABLED_STATE_DEFAULT else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            for (widget in all()) {
                val name = ComponentName(context, widget.javaClass)
                if (context.packageManager.getComponentEnabledSetting(name) != state) {
                    context.packageManager.setComponentEnabledSetting(name, state, PackageManager.DONT_KILL_APP)
                }
            }
        }

        private fun all() = listOf(SafeWidget(), BillsWidget(), BalanceWidget(), AccountsWidget(), GoalWidget())

        fun of(className: String) = all().firstOrNull { it.javaClass.name == className }

        /** Whether any is on a home screen. */
        fun placed(context: Context) = AppWidgetManager.getInstance(context).let { manager ->
            all().any { manager.getAppWidgetIds(ComponentName(context, it.javaClass)).isNotEmpty() }
        }

        fun refreshAll(context: Context) =
            all().forEach { it.refresh(context, ask = false) }
    }
}

class SafeWidget : GlanceWidget("safe", R.string.widget_safe, 180 to 190)
class BillsWidget : GlanceWidget("bills", R.string.widget_bills, 330 to 190)
class BalanceWidget : GlanceWidget("balance", R.string.widget_balance, 330 to 90)
class AccountsWidget : GlanceWidget("accounts", R.string.widget_accounts, 330 to 190)
class GoalWidget : GlanceWidget("goal", R.string.widget_goal, 180 to 190)
