package com.mamf.mint

import android.app.Activity
import android.app.ActivityOptions
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject

/**
 * The home-screen widgets with made-up numbers. tool/emulator_test.sh takes pictures of it.
 * "off" turns them off as a PIN does, "host" adds one as a home screen would, and otherwise all are drawn at many sizes.
 */
class WidgetPreview : Activity() {
    private val host by lazy { AppWidgetHost(this, 1) }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.decorView.setBackgroundColor(0xFF7FA3A8.toInt())
        // As the app does when a PIN is turned on or off.
        if (intent.hasExtra("off")) return GlanceWidget.store(this, JSONObject().put("off", intent.getBooleanExtra("off", false)).toString())
        // Once it is on the screen, as a home screen is, and not again when Android makes this page anew.
        intent.getStringExtra("host")?.let { kind ->
            if (state == null) window.decorView.post { host(kind) }
            return
        }
        val rtl = intent.getBooleanExtra("rtl", false)
        val page = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(0, 90, 0, 0) }
        for (shelf in Samples.shelves) {
            val row = LinearLayout(this)
            for (one in shelf) row.addView(one.view(this, rtl), LinearLayout.LayoutParams(dp(one.width), dp(one.height)).apply { setMargins(dp(3), dp(3), dp(3), dp(3)) })
            page.addView(row)
        }
        setContentView(ScrollView(this).apply { addView(page) })
    }

    /** Needs "appwidget grantbind". Android opens GlanceSettings, and what was saved there is shown. */
    private fun host(kind: String) {
        GlanceWidget.store(this, Samples.all(intent.getBooleanExtra("rtl", false)).toString())
        host.deleteHost()
        val id = host.allocateAppWidgetId()
        check(AppWidgetManager.getInstance(this).bindAppWidgetIdIfAllowed(id, ComponentName(this, "com.mamf.mint.$kind")))
        // Android 14 wants a home screen to say that it means to open a page of another app.
        val options = if (Build.VERSION.SDK_INT >= 34) {
            ActivityOptions.makeBasic().setPendingIntentBackgroundActivityStartMode(ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED).toBundle()
        } else null
        host.startAppWidgetConfigureActivityForResult(this, id, 0, 7, options)
    }

    @Deprecated("The host has no other way")
    override fun onActivityResult(request: Int, result: Int, data: android.content.Intent?) {
        super.onActivityResult(request, result, data)
        if (request != 7) return
        if (result != RESULT_OK) return setContentView(TextView(this).apply { text = "Not added" })
        val id = data!!.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)
        host.startListening()
        val view = host.createView(applicationContext, id, AppWidgetManager.getInstance(this).getAppWidgetInfo(id))
        setContentView(FrameLayout(this).apply {
            setPadding(dp(20), dp(120), 0, 0)
            addView(view, FrameLayout.LayoutParams(dp(330), dp(190)))
        })
        view.updateAppWidgetSize(null, 330, 190, 330, 190)
    }

    private fun dp(n: Int) = (n * resources.displayMetrics.density).toInt()
}

/** Made-up numbers, in the form glance_provider.dart sends them. */
object Samples {
    class One(val kind: String, val width: Int, val height: Int, val look: Look = Look(), val stale: Boolean = false, val hidden: Boolean = false, val over: Boolean = false) {
        fun view(context: Context, rtl: Boolean): View {
            val message = if (hidden) say(rtl, "Hidden. Tap to open Mint.", "مخفي. اضغط لفتح Mint.") else if (stale) say(rtl, "As of 1 Jan. Open Mint to update", "حتى 1 يناير. افتح Mint للتحديث") else null
            val data = if (hidden) null else all(rtl).getJSONObject("widgets").getJSONObject(kind).let { if (over) it.put("warning", true).put("big", "EGP 1,213,895").put("note", "USD not included") else it }
            val widget = listOf(SafeWidget(), BillsWidget(), BalanceWidget(), AccountsWidget(), GoalWidget()).first { it.kind == kind }
            return widget.views(context, rtl, data, message, "Home", width, height, look).apply(context.applicationContext, FrameLayout(context))
        }
    }

    val shelves = listOf(
        listOf(One("safe", 80, 89), One("safe", 168, 89), One("goal", 80, 89)),
        listOf(One("safe", 168, 186), One("goal", 168, 186)),
        listOf(One("balance", 345, 89)),
        listOf(One("bills", 345, 186)),
        listOf(One("accounts", 345, 186)),
        listOf(One("bills", 168, 89), One("accounts", 168, 89)),
        listOf(One("bills", 168, 186), One("accounts", 168, 186)),
        listOf(One("safe", 345, 186)),
        listOf(One("goal", 345, 186)),
        listOf(One("bills", 345, 290)),
        listOf(One("accounts", 345, 290)),
        listOf(One("balance", 168, 186), One("goal", 168, 89)),
        listOf(One("bills", 345, 89)),
        listOf(One("safe", 168, 186, Look("glass")), One("goal", 168, 186, Look("green", hide = true))),
        listOf(One("safe", 168, 186, Look("dark", textSize = 2, details = false, month = true)), One("balance", 168, 186, Look("light", textSize = 0))),
        listOf(One("safe", 168, 89, stale = true), One("accounts", 168, 89, hidden = true)),
        listOf(One("safe", 345, 186, Look(textSize = 2), stale = true)),
        listOf(One("safe", 80, 89, hidden = true), One("bills", 250, 186, Look("green"), stale = true)),
        listOf(One("accounts", 345, 186, Look("glass", details = false, accounts = setOf(1, 3)))),
        listOf(One("goal", 250, 186, Look(goal = 2)), One("safe", 80, 89, over = true)),
    )

    private fun say(rtl: Boolean, english: String, arabic: String) = if (rtl) arabic else english

    fun all(rtl: Boolean): JSONObject {
        fun money(n: String) = if (rtl) "\u2067\u2066$n\u2069 ج.م\u2069" else if (n.startsWith("−")) "−EGP ${n.drop(1)}" else "EGP $n"
        fun day(n: Int) = say(rtl, "$n Jan", "$n يناير")
        fun t(english: String, arabic: String) = say(rtl, english, arabic)
        fun rows(vararg rows: List<Any>) = JSONArray(rows.map { JSONArray(it) })
        fun widget(title: String, vararg more: Pair<String, Any>) =
            JSONObject().put("tab", "Home").put("title", title).put("from", 0).put("until", Long.MAX_VALUE).apply { more.forEach { (k, v) -> put(k, v) } }
        return JSONObject().put("rtl", rtl).put("stale", "").put("hidden", "").put("widgets", JSONObject()
            .put("safe", widget(t("Safe to spend today", "المتاح للصرف اليوم"), "short" to t("Today", "اليوم"), "big" to money("1,179"), "bar" to 30, "bills" to 2,
                "days" to t("5 days left", "باقي 5 أيام"), "side" to t("This month", "هذا الشهر"), "month" to JSONObject().put("title", t("Left this month", "الباقي هذا الشهر")).put("big", money("5,895")),
                "rows" to rows(listOf(t("Spent", "المصروفات"), "", money("13,625")), listOf(t("For bills", "للفواتير"), "", money("480")), listOf(t("Free", "متاح"), "", money("5,895")))))
            .put("goal", widget(t("Goal", "الهدف"), "goals" to JSONArray(listOf(
                widget(t("Trip", "رحلة"), "id" to 1, "big" to money("50,000"), "bar" to 25, "of" to t("of ${money("200,000")}", "من ${money("200,000")}"),
                    "rows" to rows(listOf(t("Saved", "المدخر"), "", money("50,000")), listOf(t("Left", "الباقي"), "", money("150,000")), listOf(t("By", "حتى"), t("3 Jun", "3 يونيو"), ""))),
                widget(t("A new car for the family", "سيارة جديدة للعائلة"), "id" to 2, "big" to money("900,000"), "bar" to 90, "of" to t("of ${money("1,000,000")}", "من ${money("1,000,000")}"), "rows" to rows())))))
            .put("balance", widget(t("Balance", "الرصيد"), "big" to money("246,765"),
                "rows" to rows(listOf(t("Spent", "المصروفات"), "", money("13,625")), listOf(t("Cards", "البطاقات"), "", money("14,230")))))
            .put("bills", widget(t("Next bills", "الفواتير القادمة"), "brief" to t("In 2 days", "بعد يومين"), "totals" to JSONArray(listOf(money("200"), money("7,200"), money("7,680"), money("8,330"))), "rows" to rows(
                listOf("Netflix", day(3), money("200"), "📺", RED, "assets/logos/netflix.webp", 0, 2),
                listOf(t("Rent", "الإيجار"), day(5), money("7,000"), "🏠", RED, "", 0, 4),
                listOf(t("Electricity", "الكهرباء"), day(9), money("480"), "💡", RED, "", 0, 8),
                listOf(t("Phone", "الهاتف"), day(12), money("650"), "📱", RED, "", 0, 11))))
            .put("accounts", widget(t("Accounts", "الحسابات"), "rows" to rows(
                listOf(t("Cash", "نقدي"), "", money("2,300"), "💵", RED, "", 1, 9),
                listOf("NBE", "", money("120,000"), "🏦", RED, "assets/logos/nbe.webp", 2, 486),
                listOf("CIB", "", money("124,465"), "🏦", RED, "assets/logos/cib.webp", 3, 505),
                listOf(t("A card with a long name", "بطاقة باسم طويل جدًا"), "", money("−14,230"), "💳", RED, "", 4, 0)))))
    }

    private const val RED = 0xFFEF4444.toInt()
}
