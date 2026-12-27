package com.local.mint

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject

/**
 * Home-screen widgets with data. They show the strings the app last sent
 * (glance_provider.dart) and count nothing themselves. After the time those are
 * true for, they ask the user to open Mint.
 */
abstract class GlanceWidget(private val kind: String, private val label: Int) : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_EXPIRED, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> refresh(context)
        }
    }

    // Also after a restart, which forgets alarms.
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = draw(context, manager, ids)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        draw(context, manager, intArrayOf(id))

    fun refresh(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        draw(context, manager, manager.getAppWidgetIds(ComponentName(context, javaClass)))
    }

    private fun draw(context: Context, manager: AppWidgetManager, ids: IntArray) {
        if (ids.isEmpty()) return
        val all = JSONObject(prefs(context).getString(DATA, null) ?: "{}")
        val hidden = all.optJSONObject("widgets") == null
        val now = System.currentTimeMillis()
        val data = all.optJSONObject("widgets")?.optJSONObject(kind)
            // Before "from" the phone's clock was moved back.
            ?.takeIf { now >= it.getLong("from") && now < it.getLong("until") }
        if (data != null) scheduleExpiry(context, data.getLong("until"))
        val message = if (data != null) "" else all.optString(if (hidden) "hidden" else "stale", context.getString(R.string.widget_open))
        for (id in ids) manager.updateAppWidget(id, views(context, all.optBoolean("rtl"), data, message, room(context, manager, id)))
    }

    private fun views(context: Context, rtl: Boolean, data: JSONObject?, message: String, room: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.glance_widget)
        val title = data?.getString("title") ?: context.getString(label)
        val big = data?.optString("big").orEmpty()
        val note = data?.optString("note") ?: message
        val spoken = mutableListOf(title, big, note)
        views.setInt(R.id.glance, "setLayoutDirection", if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR)
        views.setTextViewText(R.id.glance_title, title)
        views.setTextViewText(R.id.glance_big, big)
        views.setViewVisibility(R.id.glance_big, if (big.isEmpty()) View.GONE else View.VISIBLE)
        views.setTextViewText(R.id.glance_note, note)
        views.setViewVisibility(R.id.glance_note, if (note.isEmpty()) View.GONE else View.VISIBLE)
        val bar = data?.optInt("bar", -1) ?: -1
        views.setViewVisibility(R.id.glance_bar, if (bar < 0) View.GONE else View.VISIBLE)
        views.setInt(R.id.glance_bar, "setProgress", maxOf(bar, 0))
        views.setInt(R.id.glance_bar, "setSecondaryProgress", data?.optInt("mark") ?: 0)
        views.removeAllViews(R.id.glance_rows)
        val rows = data?.getJSONArray("rows")
        // Lines already taken by the title and the headline.
        val fit = maxOf(1, room - if (big.isEmpty()) 1 else 3)
        for (i in 0 until minOf(rows?.length() ?: 0, fit)) {
            val cells = rows!!.getJSONArray(i)
            val row = RemoteViews(context.packageName, R.layout.glance_row)
            for ((n, cell) in listOf(R.id.row_name, R.id.row_date, R.id.row_amount).withIndex()) {
                val text = cells.optString(n)
                row.setTextViewText(cell, text)
                row.setViewVisibility(cell, if (text.isEmpty()) View.GONE else View.VISIBLE)
                spoken.add(text)
            }
            views.addView(R.id.glance_rows, row)
        }
        views.setContentDescription(R.id.glance, spoken.filter { it.isNotEmpty() }.joinToString(", "))
        views.setOnClickPendingIntent(R.id.glance, open(context, data?.getString("tab") ?: "Home"))
        return views
    }

    /** How many lines of text fit, at the user's text size. */
    private fun room(context: Context, manager: AppWidgetManager, id: Int): Int {
        val options = manager.getAppWidgetOptions(id)
        val portrait = context.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        val height = options.getInt(
            if (portrait) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT,
        )
        if (height == 0) return 5 // Not known yet.
        return ((height - 20) / (25 * context.resources.configuration.fontScale)).toInt()
    }

    private fun open(context: Context, tab: String): PendingIntent = PendingIntent.getActivity(
        context,
        // Extras do not tell two intents apart, the action does.
        0,
        Intent(context, MainActivity::class.java)
            .setAction("com.local.mint.OPEN_$tab")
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
        private const val ACTION_EXPIRED = "com.local.mint.EXPIRED"

        fun prefs(context: Context) = context.getSharedPreferences("glance", Context.MODE_PRIVATE)

        fun refreshAll(context: Context) =
            listOf(SafeWidget(), BillsWidget(), BalanceWidget(), AccountsWidget(), GoalWidget()).forEach { it.refresh(context) }
    }
}

class SafeWidget : GlanceWidget("safe", R.string.widget_safe)
class BillsWidget : GlanceWidget("bills", R.string.widget_bills)
class BalanceWidget : GlanceWidget("balance", R.string.widget_balance)
class AccountsWidget : GlanceWidget("accounts", R.string.widget_accounts)
class GoalWidget : GlanceWidget("goal", R.string.widget_goal)
