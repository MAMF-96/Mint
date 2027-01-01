package com.mamf.mint

import android.app.Application
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/** Draws the widgets without an emulator. See draw.sh. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class WidgetShots {
    private val out = File(System.getProperty("shots")!!)

    private fun save(view: View, width: Int, height: Int, name: String, format: Bitmap.CompressFormat = Bitmap.CompressFormat.PNG) {
        view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, if (height == 0) View.MeasureSpec.UNSPECIFIED else View.MeasureSpec.EXACTLY))
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        val bitmap = Bitmap.createBitmap(view.measuredWidth, view.measuredHeight, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        File(out, name).outputStream().use { bitmap.compress(format, 90, it) }
    }

    private fun shelves(context: Context, rtl: Boolean, shelves: List<List<Samples.One>>, name: String) {
        fun dp(n: Int) = (n * context.resources.displayMetrics.density).toInt()
        val page = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(0xFF7FA3A8.toInt()); setPadding(dp(8), dp(8), dp(8), dp(8)) }
        for (shelf in shelves) page.addView(LinearLayout(context).apply {
            for (one in shelf) addView(one.view(context, rtl), LinearLayout.LayoutParams(dp(one.width), dp(one.height)).apply { setMargins(dp(4), dp(4), dp(4), dp(4)) })
        })
        save(page, dp(369), 0, name)
    }

    @Test
    @Config(qualifiers = "w411dp-h891dp-xhdpi")
    fun light() {
        val half = Samples.shelves.size / 2
        shelves(RuntimeEnvironment.getApplication(), false, Samples.shelves.take(half), "light-1.png")
        shelves(RuntimeEnvironment.getApplication(), false, Samples.shelves.drop(half), "light-2.png")
    }

    @Test
    @Config(qualifiers = "w411dp-h891dp-night-xhdpi")
    fun dark() {
        val half = Samples.shelves.size / 2
        shelves(RuntimeEnvironment.getApplication(), true, Samples.shelves.take(half), "dark-1.png")
        shelves(RuntimeEnvironment.getApplication(), true, Samples.shelves.drop(half), "dark-2.png")
    }

    /** The page that opens when a widget is added. */
    private fun settings(kind: String, rtl: Boolean, name: String, look: Look, width: Int = 411, height: Int = 891) {
        val context = RuntimeEnvironment.getApplication()
        GlanceWidget.prefs(context).edit().putString(GlanceWidget.DATA, Samples.all(rtl).toString()).commit()
        look.save(context, 1)
        val info = AppWidgetProviderInfo().apply { provider = ComponentName(context, "com.mamf.mint.$kind") }
        val activity = Robolectric.buildActivity(GlanceSettings::class.java, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 1))
        shadowOf(activity.get().getSystemService(AppWidgetManager::class.java)).addBoundWidget(1, info)
        val page = activity.setup().get()
        check(!page.isFinishing)
        save(page.findViewById<ViewGroup>(android.R.id.content).getChildAt(0), width * 2, height * 2, name)
    }

    @Test
    @Config(qualifiers = "w411dp-h891dp-xhdpi")
    fun settingsLight() {
        settings("SafeWidget", false, "settings-safe.png", Look())
        settings("AccountsWidget", true, "settings-accounts.png", Look("glass"))
    }

    @Test
    @Config(qualifiers = "w891dp-h411dp-land-xhdpi")
    fun settingsOnItsSide() = settings("GoalWidget", false, "settings-side.png", Look(), 891, 411)

    @Test
    @Config(qualifiers = "w411dp-h891dp-night-xhdpi")
    fun settingsDark() {
        settings("GoalWidget", true, "settings-goal.png", Look("green"))
        settings("BillsWidget", false, "settings-bills.png", Look())
    }

    /** What the phone's list of widgets shows. */
    @Test
    @Config(qualifiers = "w411dp-h891dp-xhdpi")
    fun previews() {
        for (rtl in listOf(false, true)) {
            File(out, if (rtl) "ar" else "en").mkdirs()
            shelves(RuntimeEnvironment.getApplication(), rtl, listOf(
                listOf(Samples.One("safe", 168, 186), Samples.One("goal", 168, 186, Look("green"))),
                listOf(Samples.One("bills", 345, 186)),
                listOf(Samples.One("balance", 345, 89, Look("dark"))),
                listOf(Samples.One("accounts", 345, 186, Look("glass"))),
            ), "${if (rtl) "ar" else "en"}/widgets.png")
            for (one in listOf(Samples.One("safe", 168, 186), Samples.One("goal", 168, 186), Samples.One("balance", 330, 89), Samples.One("bills", 330, 186), Samples.One("accounts", 330, 186))) {
                @Suppress("DEPRECATION")
                save(one.view(RuntimeEnvironment.getApplication(), rtl), one.width * 2, one.height * 2, "${if (rtl) "ar" else "en"}/preview_${one.kind}.webp", Bitmap.CompressFormat.WEBP)
            }
        }
    }
}
