package com.mamf.mint

import android.app.Activity
import android.os.Bundle
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.ScrollView
import org.json.JSONArray
import org.json.JSONObject

/** The home-screen widgets at several sizes, with made-up numbers. tool/emulator_test.sh takes a picture of it. */
class WidgetPreview : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // As the app does when a PIN is turned on or off.
        if (intent.hasExtra("off")) GlanceWidget.store(this, JSONObject().put("off", intent.getBooleanExtra("off", false)).toString())
        val rtl = intent.getBooleanExtra("rtl", false)
        val grid = GridLayout(this).apply { columnCount = 2 }
        fun show(widget: GlanceWidget, data: JSONObject?, width: Int, height: Int, message: String? = null) {
            val density = resources.displayMetrics.density
            val frame = FrameLayout(this)
            frame.addView(widget.views(this, rtl, data, message, "Home", width, height).apply(applicationContext, frame))
            grid.addView(frame, GridLayout.LayoutParams().apply {
                this.width = (width * density).toInt()
                this.height = (height * density).toInt()
                setMargins(6, 6, 6, 6)
            })
        }
        val safe = JSONObject("""{"title":"Left from your income","big":"EGP 13,895","note":"49% spent, 5 days left","bar":49,"bills":8,"mark":83,"rows":[]}""")
        val goal = JSONObject("""{"title":"Trip","big":"EGP 50,000","note":"25% of EGP 200,000, by 3 Jun","bar":25,"rows":[]}""")
        val balance = JSONObject("""{"title":"Balance","big":"EGP 246,765","brief":"Spent this month: EGP 13,625","rows":[["Spent this month","","EGP 13,625"],["You owe on cards","","EGP 14,230"]]}""")
        val bills = list("Next bills",
            listOf("Netflix", "3 Jan", "EGP 200", "📺", RED, "assets/logos/netflix.webp"),
            listOf("Rent", "5 Jan", "EGP 7,000", "🏠", RED, ""),
            listOf("Electricity", "9 Jan", "EGP 480", "💡", RED, ""),
            listOf("Phone", "12 Jan", "EGP 650", "📱", RED, ""))
        val accounts = list("Accounts",
            listOf("Cash", "", "EGP 2,300", "💵", RED, ""),
            listOf("NBE", "", "EGP 120,000", "🏦", RED, "assets/logos/nbe.webp"),
            listOf("CIB", "", "EGP 124,465", "🏦", RED, "assets/logos/cib.webp"),
            listOf("A card with a long name", "", "−EGP 14,230", "💳", RED, ""))
        show(BalanceWidget(), balance, 192, 89)
        show(SafeWidget(), safe, 126, 89)
        show(BillsWidget(), bills, 192, 186)
        show(GoalWidget(), goal, 126, 89)
        show(AccountsWidget(), accounts, 192, 186)
        show(SafeWidget(), safe, 180, 186)
        show(BalanceWidget(), balance, 192, 140)
        show(BillsWidget(), bills, 180, 89)
        show(AccountsWidget(), null, 192, 89, "Hidden. Tap to open Mint.")
        show(SafeWidget(), safe, 126, 110, "As of 1 Jan. Open Mint to update")
        val add = FrameLayout(this)
        layoutInflater.inflate(R.layout.add_widget, add)
        grid.addView(add, GridLayout.LayoutParams().apply {
            width = (72 * resources.displayMetrics.density).toInt()
            height = width
        })
        setContentView(ScrollView(this).apply { addView(grid); setBackgroundColor(0xFF5B6B7B.toInt()); setPadding(0, 90, 0, 0) })
    }

    private fun list(title: String, vararg rows: List<Any>) =
        JSONObject().put("title", title).put("rows", JSONArray(rows.map { JSONArray(it) }))

    private companion object {
        const val RED = 0xFFEF4444.toInt()
    }
}
