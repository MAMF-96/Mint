package com.mamf.mint

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.widget.Button
import android.widget.CheckBox
import android.widget.CompoundButton
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.Switch
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/** Opens when a widget is added, and from its edit button from Android 12 on. Changes only that widget. */
class GlanceSettings : Activity() {
    private val id by lazy { intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID) }
    private val palette by lazy { if (Palette.isNight(this)) Palette.dark else Palette.light }
    private lateinit var widget: GlanceWidget
    private lateinit var look: Look
    private lateinit var preview: FrameLayout
    private lateinit var seeThrough: View
    private lateinit var save: Button

    /** In the language of the app, which may not be the phone's. */
    override fun attachBaseContext(base: Context) {
        val all = GlanceWidget.stored(base)
        val locale = if (all.has("rtl")) Locale.forLanguageTag(if (all.getBoolean("rtl")) "ar" else "en") else null
        super.attachBaseContext(if (locale == null) base else base.createConfigurationContext(Configuration(base.resources.configuration).apply {
            setLocale(locale)
            setLayoutDirection(locale)
        }))
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val answer = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        // Going back without saving leaves a new widget off the home screen.
        setResult(RESULT_CANCELED, answer)
        val provider = AppWidgetManager.getInstance(this).getAppWidgetInfo(id)?.provider
        widget = provider?.takeIf { it.packageName == packageName }?.let { GlanceWidget.of(it.className) } ?: return finish()
        look = state?.getString("look")?.let(Look::read) ?: Look.of(this, id)
        show()
        save.setOnClickListener {
            look.save(this, id)
            widget.refresh(this)
            setResult(RESULT_OK, answer)
            finish()
        }
    }

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        if (::look.isInitialized) out.putString("look", look.json().toString())
    }

    private fun show() {
        val page = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = if (GlanceWidget.stored(context).optBoolean("rtl", resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL)) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
            setBackgroundColor(palette.card)
        }
        val body = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        // On a phone on its side they would leave no room for the rest.
        val top = if (resources.configuration.screenHeightDp < 480) body else page
        top.addView(text(getString(widget.label), 21f, bold = true).apply {
            setPadding(dp(20), dp(18), dp(20), dp(14))
            if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
        })
        preview = FrameLayout(this).apply {
            background = GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(0xFFBFD8E6.toInt(), 0xFF8FB3B9.toInt(), 0xFF5E8C86.toInt()))
            setPadding(dp(16), dp(20), dp(16), dp(20))
        }
        top.addView(preview, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val list = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), 0, dp(20), dp(16))
        }
        val data = GlanceWidget.stored(this).optJSONObject("widgets")?.optJSONObject(widget.kind)
        when (widget.kind) {
            "safe" -> if (data?.has("month") == true) {
                list.section(R.string.look_show, pills(listOf(R.string.look_today, R.string.look_month), if (look.month) 1 else 0) { change(look.copy(month = it == 1)) })
            }
            "goal" -> data?.optJSONArray("goals")?.objects()?.takeIf { it.size > 1 }?.let { goals ->
                val names = listOf(getString(R.string.look_nearest)) + goals.map { it.getString("title") }
                val ids = listOf(null) + goals.map { it.getInt("id") }
                list.section(R.string.look_goal, choices(names, maxOf(ids.indexOf(look.goal), 0)) { change(look.copy(goal = ids[it])) })
            }
            // An older Mint wrote them without an id.
            "accounts" -> data?.optJSONArray("rows")?.takeIf { it.length() > 0 && it.getJSONArray(0).length() > 6 }?.let { rows ->
                list.section(R.string.look_accounts, accounts((0 until rows.length()).map { rows.getJSONArray(it) }))
            }
        }
        list.section(R.string.look_colour, colours())
        seeThrough = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            section(R.string.look_see_through, slider())
        }
        list.addView(seeThrough)
        list.section(R.string.look_text_size, pills(listOf(R.string.look_small, R.string.look_normal, R.string.look_large), look.textSize) { change(look.copy(textSize = it)) })
        list.addView(switch(R.string.look_details, look.details) { change(look.copy(details = it)) }, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(12) })
        list.addView(switch(R.string.look_hide, look.hide) { change(look.copy(hide = it)) })
        body.addView(list)
        page.addView(ScrollView(this).apply { addView(body) }, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))

        save = Button(this).apply {
            text = getString(R.string.look_save)
            typeface = Garden.font(context, true)
            textSize = 16f
            isAllCaps = false
            stateListAnimator = null
            setTextColor(Color.WHITE)
            background = round(BRAND, 99f)
        }
        page.addView(save, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { setMargins(dp(20), dp(8), dp(20), dp(16)) })
        save.minHeight = dp(52)
        page.setOnApplyWindowInsetsListener { view, insets ->
            if (Build.VERSION.SDK_INT >= 30) {
                insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()).let { view.setPadding(it.left, it.top, it.right, it.bottom) }
            } else {
                @Suppress("DEPRECATION")
                view.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop, insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            }
            insets
        }
        setContentView(page)
        change(look)
    }

    private fun change(to: Look) {
        look = to
        seeThrough.visibility = if (look.colour == "glass") View.VISIBLE else View.GONE
        val (width, height) = widget.size(this, AppWidgetManager.getInstance(this), id)
        val room = resources.configuration.screenWidthDp - 32
        val w = minOf(width, room)
        val h = minOf(height, resources.configuration.screenHeightDp / 3)
        preview.removeAllViews()
        val view = widget.current(this, look, w, h).apply(applicationContext, preview)
        // It opens Mint on the home screen, not here.
        view.setOnClickListener(null)
        view.isClickable = false
        preview.addView(view, FrameLayout.LayoutParams(dp(w), dp(h), Gravity.CENTER))
    }

    private fun LinearLayout.section(title: Int, content: View) {
        addView(text(getString(title), 15f, bold = true).apply { setPadding(0, dp(18), 0, dp(8)) })
        content.contentDescription = getString(title).takeIf { content is SeekBar }
        addView(content, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
    }

    private fun text(text: String, size: Float, bold: Boolean = false) = TextView(this).apply { styled(text, size, bold) }

    private fun TextView.styled(label: String, size: Float, bold: Boolean = false) {
        text = label
        textSize = size
        typeface = Garden.font(context, bold)
        setTextColor(palette.ink)
    }

    /** Radio buttons side by side, each drawn by [look]. */
    private fun group(labels: List<String>, chosen: Int, pick: (Int) -> Unit, style: RadioButton.(Int) -> Unit) = RadioGroup(this).apply {
        orientation = LinearLayout.HORIZONTAL
        for ((i, label) in labels.withIndex()) {
            val one = RadioButton(context).apply {
                styled(label, 14f)
                id = i + 1
                // The groups use the same ids, and [look] is kept anyway.
                isSaveEnabled = false
                buttonDrawable = null
                gravity = Gravity.CENTER
                minHeight = dp(48)
                style(i)
            }
            addView(one, RadioGroup.LayoutParams(0, WRAP_CONTENT, 1f))
        }
        check(chosen + 1)
        setOnCheckedChangeListener { _, to -> pick(to - 1) }
    }

    private fun pills(labels: List<Int>, chosen: Int, pick: (Int) -> Unit) = group(labels.map(::getString), chosen, pick) {
        background = chosen(round(if (palette === Palette.light) Color.WHITE else palette.pale, 99f, palette.leaf), null)
    }.apply {
        background = round(palette.empty, 99f)
        setPadding(dp(4), dp(4), dp(4), dp(4))
    }

    private fun colours(): View {
        val names = listOf("phone", "light", "dark", "glass", "green")
        val labels = listOf(R.string.look_phone, R.string.look_light, R.string.look_dark, R.string.look_glass, R.string.look_green)
        return group(labels.map(::getString), maxOf(names.indexOf(look.colour), 0), { change(look.copy(colour = names[it])) }) { i ->
            fun swatch(ring: Boolean): Drawable {
                val card = when (names[i]) {
                    "phone" -> GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, intArrayOf(Palette.light.card, Palette.light.card, Palette.dark.card, Palette.dark.card))
                    "glass" -> GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(0xFF6F9196.toInt(), 0xFF46665F.toInt()))
                    else -> GradientDrawable().apply { setColor(Palette.of(Look(colour = names[i]), false).card) }
                }
                card.cornerRadii = floatArrayOf(16f, 16f, 7f, 7f, 16f, 16f, 16f, 16f).map { it * resources.displayMetrics.density }.toFloatArray()
                card.setStroke(dp(if (ring) 3 else 1), if (ring) palette.leaf else palette.pale)
                card.setSize(dp(54), dp(46))
                return card
            }
            setCompoundDrawablesRelativeWithIntrinsicBounds(null, chosen(swatch(true), swatch(false)), null, null)
            compoundDrawablePadding = dp(4)
            textSize = 12f
        }
    }

    private fun slider() = SeekBar(this).apply {
        // All the way, the letters would be lost on the wallpaper.
        max = MOST_SEE_THROUGH
        progress = look.seeThrough
        minimumHeight = dp(48)
        progressTintList = ColorStateList.valueOf(palette.leaf)
        thumbTintList = progressTintList
        setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(bar: SeekBar, to: Int, byUser: Boolean) {
                if (byUser) change(look.copy(seeThrough = to))
            }
            override fun onStartTrackingTouch(bar: SeekBar) {}
            override fun onStopTrackingTouch(bar: SeekBar) {}
        })
    }

    private fun tinted(button: CompoundButton) = button.apply {
        buttonTintList = ColorStateList(arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()), intArrayOf(palette.leaf, palette.soft))
        minHeight = dp(48)
        // An English name next to its button on an Arabic page.
        textAlignment = View.TEXT_ALIGNMENT_VIEW_START
    }

    private fun choices(names: List<String>, chosen: Int, pick: (Int) -> Unit) = RadioGroup(this).apply {
        for ((i, name) in names.withIndex()) {
            addView(tinted(RadioButton(context).apply { styled(name, 15f); id = i + 1; isSaveEnabled = false }), RadioGroup.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        }
        check(chosen + 1)
        setOnCheckedChangeListener { _, to -> pick(to - 1) }
    }

    private fun accounts(rows: List<JSONArray>) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        val ids = rows.map { it.getInt(6) }
        val picked = (look.accounts?.intersect(ids.toSet())?.takeIf { it.isNotEmpty() } ?: ids).toMutableSet()
        for ((i, row) in rows.withIndex()) {
            addView(tinted(CheckBox(context).apply {
                styled(row.getString(0), 15f)
                isChecked = ids[i] in picked
                setOnCheckedChangeListener { _, on ->
                    if (on) picked += ids[i] else picked -= ids[i]
                    save.isEnabled = picked.isNotEmpty()
                    save.alpha = if (save.isEnabled) 1f else 0.4f
                    if (save.isEnabled) change(look.copy(accounts = picked.toSet().takeIf { it.size < ids.size }))
                }
            }), LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        }
    }

    private fun switch(label: Int, on: Boolean, pick: (Boolean) -> Unit) = Switch(this).apply {
        styled(getString(label), 15f)
        isChecked = on
        minHeight = dp(48)
        val states = arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf())
        thumbTintList = ColorStateList(states, intArrayOf(palette.leaf, palette.soft))
        trackTintList = ColorStateList(states, intArrayOf(palette.leaf, palette.soft))
        setOnCheckedChangeListener { _, to -> pick(to) }
        layoutParams = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)
    }

    private fun round(colour: Int, radius: Float, ring: Int? = null) = GradientDrawable().apply {
        setColor(colour)
        cornerRadius = radius * resources.displayMetrics.density
        if (ring != null) setStroke(dp(2), ring)
    }

    private fun chosen(on: Drawable, off: Drawable?) = StateListDrawable().apply {
        addState(intArrayOf(android.R.attr.state_checked), on)
        if (off != null) addState(intArrayOf(), off)
    }

    private fun JSONArray.objects(): List<JSONObject> = (0 until length()).map(::getJSONObject)

    private fun dp(n: Int) = (n * resources.displayMetrics.density).toInt()

    private companion object {
        const val BRAND = 0xFF3C7D67.toInt()
        const val MOST_SEE_THROUGH = 80
    }
}
