package com.mamf.mint

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.RemoteViews

/** The home-screen button that opens the Add panel. The only widget that stays with a PIN. */
class AddWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.add_widget)
        views.setOnClickPendingIntent(R.id.add_widget, AddActivity.pending(context))
        manager.updateAppWidget(ids, views)
    }
}

/** The same in the phone's quick settings. */
class AddTile : TileService() {
    override fun onStartListening() {
        qsTile?.apply {
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() {
        if (isLocked) unlockAndRun(::open) else open()
    }

    @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated")
    private fun open() {
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(AddActivity.pending(this))
        } else {
            startActivityAndCollapse(AddActivity.intent(this))
        }
    }
}
