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
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject

/**
 * Home-screen widgets with data. They show the strings the app last sent
 * (glance_provider.dart) and count nothing themselves. After the time those are
 * true for, they ask Mint for new ones, and say from when theirs are until then.
 */
abstract class GlanceWidget(private val kind: String, private val label: Int) : AppWidgetProvider() {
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

    fun refresh(context: Context, ask: Boolean = true) {
        val manager = AppWidgetManager.getInstance(context)
        draw(context, manager, manager.getAppWidgetIds(ComponentName(context, javaClass)), ask)
    }

    /** [ask] for new numbers when these are out of date. Not with numbers that just came, or it would never end. */
    private fun draw(context: Context, manager: AppWidgetManager, ids: IntArray, ask: Boolean = true) {
        if (ids.isEmpty()) return
        val all = JSONObject(prefs(context).getString(DATA, null) ?: "{}")
        val data = all.optJSONObject("widgets")?.optJSONObject(kind)
        val now = System.currentTimeMillis()
        // Before "from" the phone's clock was moved back.
        val fresh = data != null && now >= data.getLong("from") && now < data.getLong("until")
        if (fresh) scheduleExpiry(context, data!!.getLong("until")) else if (ask) WidgetJob.schedule(context)
        val message = when {
            fresh -> null
            data != null -> all.optString("stale")
            else -> all.optString("hidden", context.getString(R.string.widget_open))
        }
        for (id in ids) {
            val (width, height) = size(context, manager, id)
            manager.updateAppWidget(id, views(context, all.optBoolean("rtl"), data, message, data?.optString("tab") ?: "Home", width, height))
        }
    }

    /** What fits in [width] by [height] dp. [message] takes the place of the note. */
    fun views(context: Context, rtl: Boolean, data: JSONObject?, message: String?, tab: String, width: Int, height: Int): RemoteViews {
        val dial = kind == "safe" && data?.has("bar") == true && width >= 150 && height >= 140
        val views = RemoteViews(context.packageName, if (dial) R.layout.glance_dial else R.layout.glance_widget)
        val title = data?.getString("title") ?: context.getString(label)
        val big = data?.optString("big").orEmpty()
        var note = message ?: data?.optString("note").orEmpty()
        val spoken = mutableListOf(title, big)
        views.setInt(R.id.glance, "setLayoutDirection", if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR)
        views.setTextViewText(R.id.glance_title, title)
        views.setTextViewText(R.id.glance_big, big)
        // By name, so that it changes with the phone's dark mode. Before Android 12 only a warning stays as it was drawn.
        val ink = if (data?.optBoolean("warning") == true) R.color.glance_warm else R.color.glance_ink
        if (Build.VERSION.SDK_INT >= 31) {
            views.setColor(R.id.glance_big, "setTextColor", ink)
        } else if (ink != R.color.glance_ink) {
            views.setTextColor(R.id.glance_big, context.getColor(ink))
        }
        val bar = data?.optInt("bar", -1) ?: -1
        var lines = 2
        if (dial) {
            val side = minOf(width - 28, height - 44)
            fun drawn(mode: Context) = GlanceArt.dial(mode, side, bar, data!!.optInt("bills"), data.optInt("mark"), rtl)
            if (Build.VERSION.SDK_INT >= 31) {
                fun icon(night: Int) = Icon.createWithBitmap(drawn(context.createConfigurationContext(Configuration(context.resources.configuration).apply {
                    uiMode = uiMode and Configuration.UI_MODE_NIGHT_MASK.inv() or night
                })))
                views.setIcon(R.id.glance_dial, "setImageIcon", icon(Configuration.UI_MODE_NIGHT_NO), icon(Configuration.UI_MODE_NIGHT_YES))
            } else {
                views.setImageViewBitmap(R.id.glance_dial, drawn(context))
            }
        } else {
            val scale = context.resources.configuration.fontScale
            // What is left for lines under the title, the headline and the bar.
            var left = height - 16 - 20 * scale
            if (big.isNotEmpty()) left -= 32
            views.setViewVisibility(R.id.glance_big, if (big.isEmpty()) View.GONE else View.VISIBLE)
            // From when the numbers are matters more than the bar.
            val barred = bar >= 0 && left >= 14 + (if (message == null) 0f else 30 * scale)
            if (barred) left -= 14
            views.setViewVisibility(R.id.glance_bar, if (barred) View.VISIBLE else View.GONE)
            views.setInt(R.id.glance_bar, "setProgress", maxOf(bar, 0))
            views.setInt(R.id.glance_bar, "setSecondaryProgress", data?.optInt("mark") ?: 0)

            val rows = data?.getJSONArray("rows")
            val count = rows?.length() ?: 0
            val dated = (0 until count).any { rows!!.getJSONArray(it).optString(1).isNotEmpty() }
            val line = (if (dated) 38 else 28) * scale
            if (message != null && count > 0) left -= 18 * scale
            val fit = if (count == 0) 0 else minOf(count, (left / line).toInt())
            // A headline with no room for its lines says the first of them in short. A list shows one whatever happens.
            val shown = if (fit == 0 && big.isEmpty() && count > 0) 1 else fit
            if (shown == 0 && note.isEmpty()) note = data?.optString("brief").orEmpty()
            // Whole lines only: the widget cuts off what is too low. One that stands alone is smaller, to say more.
            if (message != null && count > 0 && shown == 0) left += 18 * scale
            val small = shown == 0 && left < 36 * scale
            lines = if (shown > 0) 1 else minOf(2, (left / ((if (small) 15 else 18) * scale)).toInt())
            views.setTextViewTextSize(R.id.glance_note, TypedValue.COMPLEX_UNIT_SP, if (small) 11f else 13f)
            views.setInt(R.id.glance_note, "setMaxLines", maxOf(lines, 1))
            views.removeAllViews(R.id.glance_rows)
            for (i in 0 until shown) {
                val cells = rows!!.getJSONArray(i)
                views.addView(R.id.glance_rows, row(context, cells))
                for (n in 0..2) spoken.add(cells.optString(n))
            }
            views.setInt(R.id.glance, "setGravity", if (shown > 0) Gravity.TOP else Gravity.CENTER_VERTICAL)
        }
        spoken.add(note)
        views.setTextViewText(R.id.glance_note, note)
        views.setViewVisibility(R.id.glance_note, if (note.isEmpty() || lines == 0) View.GONE else View.VISIBLE)
        views.setContentDescription(R.id.glance, spoken.filter { it.isNotEmpty() }.joinToString(", "))
        views.setOnClickPendingIntent(R.id.glance, open(context, tab))
        return views
    }

    private fun row(context: Context, cells: JSONArray): RemoteViews {
        val row = RemoteViews(context.packageName, R.layout.glance_row)
        for ((n, cell) in listOf(R.id.row_name, R.id.row_date, R.id.row_amount).withIndex()) {
            val text = cells.optString(n)
            row.setTextViewText(cell, text)
            row.setViewVisibility(cell, if (text.isEmpty()) View.GONE else View.VISIBLE)
        }
        val picture = GlanceArt.picture(context, cells.optString(3), cells.optInt(4), cells.optString(5))
        if (picture != null) row.setImageViewBitmap(R.id.row_picture, picture)
        row.setViewVisibility(R.id.row_picture, if (picture == null) View.GONE else View.VISIBLE)
        return row
    }

    /** In dp. */
    private fun size(context: Context, manager: AppWidgetManager, id: Int): Pair<Int, Int> {
        val options = manager.getAppWidgetOptions(id)
        val portrait = context.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        val width = options.getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH)
        val height = options.getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
        // Not known yet.
        return if (width == 0 || height == 0) 180 to 110 else width to height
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

        fun showsAmounts(context: Context) = JSONObject(prefs(context).getString(DATA, null) ?: "{}").has("widgets")

        fun store(context: Context, data: String) {
            // commit: what was hidden must be off the disk before the app goes on.
            prefs(context).edit().putString(DATA, data).commit()
            allow(context, !JSONObject(data).optBoolean("off"))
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

        /** Whether any is on a home screen. */
        fun placed(context: Context) = AppWidgetManager.getInstance(context).let { manager ->
            all().any { manager.getAppWidgetIds(ComponentName(context, it.javaClass)).isNotEmpty() }
        }

        fun refreshAll(context: Context) =
            all().forEach { it.refresh(context, ask = false) }
    }
}

class SafeWidget : GlanceWidget("safe", R.string.widget_safe)
class BillsWidget : GlanceWidget("bills", R.string.widget_bills)
class BalanceWidget : GlanceWidget("balance", R.string.widget_balance)
class AccountsWidget : GlanceWidget("accounts", R.string.widget_accounts)
class GoalWidget : GlanceWidget("goal", R.string.widget_goal)
