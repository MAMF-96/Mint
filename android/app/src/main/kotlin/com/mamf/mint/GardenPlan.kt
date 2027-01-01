package com.mamf.mint

import android.content.Context
import android.graphics.Bitmap
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.sqrt

/** A bill, an account or an amount in a widget, as glance_provider.dart wrote it. */
class Row(cells: JSONArray, hide: Boolean) {
    val name: String = cells.optString(0)
    val date: String = cells.optString(1)
    val amount: String = cells.optString(2).let { if (hide) GardenPlan.masked(it) else it }
    val emoji: String = cells.optString(3)
    val colour: Int = cells.optInt(4)
    val logo: String = cells.optString(5)
    val id: Int = cells.optInt(6)
    /** Days until a bill, or how much of all the money is in an account, of 1000. */
    val weight: Int = cells.optInt(7)
}

/** What a widget of one [kind] shows with [look], and where it stands for its size. */
class GardenPlan(private val kind: String, all: JSONObject?, private val message: String?, private val name: String, private val look: Look) {
    private val data: JSONObject? = if (kind == "goal") goalOf(all, look.goal) else all
    private val monthly = if (look.month) data?.optJSONObject("month") else null
    private val title = (monthly ?: data)?.optString("title") ?: name
    private val big = text("big", monthly ?: data)
    private val note = text("note")
    /** Where there is no room to say that something is missing. */
    private val about = if (note.isEmpty()) "" else "≈"
    private val warning = (monthly ?: data)?.optBoolean("warning") == true
    private val percent = data?.optInt("bar") ?: 0
    private val rows: List<Row> = data?.optJSONArray("rows").let { rows -> (0 until (rows?.length() ?: 0)).map { Row(rows!!.getJSONArray(it), look.hide) } }
        .let { rows ->
            // None when those chosen are gone.
            if (kind == "accounts" && look.accounts != null) rows.filter { it.id in look.accounts }.ifEmpty { rows } else rows
        }

    private fun text(key: String, from: JSONObject? = data) = from?.optString(key).orEmpty().let { if (look.hide) masked(it) else it }

    /** For a screen reader. */
    val spoken: String
        get() = (listOf(title, big, if (kind == "goal" && data?.has("bar") == true) "$percent%" else "", note, message.orEmpty()) +
            rows.flatMap { listOf(it.name, it.date, it.amount) }).filter { it.isNotEmpty() }.joinToString(", ")

    fun drawn(context: Context, rtl: Boolean, palette: Palette, width: Int, height: Int): Bitmap {
        val scale = context.resources.configuration.fontScale.coerceIn(0.85f, 1.3f) * TEXT_SIZES[look.textSize]
        return Garden(context, width.toFloat(), height.toFloat(), rtl, palette, scale).also(::draw).bitmap
    }

    private fun draw(g: Garden) {
        val small = g.width < 120
        // No room to say from when they are.
        if (data == null || small && message != null) return empty(g, message.orEmpty())
        if (big.isEmpty() && rows.isEmpty()) return empty(g, note)
        var h = g.height
        if (message != null) {
            val said = if (g.width >= 270) 16f else 26f
            g.stack(listOf(Line(message, 10.5f, g.palette.soft, lines = if (g.width >= 270) 1 else 2)), PAD, h - said - 8, g.width - 2 * PAD, said)
            h -= said + 2
        }
        when (kind) {
            "safe" -> safe(g, h)
            "goal" -> goal(g, h)
            "balance" -> balance(g, h)
            "bills" -> bills(g, h)
            else -> accounts(g, h)
        }
    }

    private fun empty(g: Garden, why: String) {
        if (g.width < 120) {
            val s = minOf(g.width, g.height) * 0.6f
            return g.mark((g.width - s) / 2, (g.height - s) / 2, s)
        }
        val s = if (g.height < LOW) 36f else 44f
        g.mark(PAD, (g.height - s) / 2, s)
        g.stack(listOf(g.title(title), Line(why, 13f, g.palette.ink, lines = 3)), PAD + s + 10, 8f, g.width - 2 * PAD - s - 10, g.height - 16)
    }

    private fun Garden.title(text: String, extra: Boolean = false) = Line(text, 13f, palette.soft, extra = extra)
    private fun Garden.big(size: Float, onLeaf: Boolean = false) =
        Line(big, size, if (warning) palette.warning else palette.ink, bold = true, money = true, onLeaf = onLeaf)

    private fun safe(g: Garden, h: Float) {
        val p = g.palette
        val level = (100 - percent - (data?.optInt("bills") ?: 0)) / 100f
        val short = if (monthly != null) title else data?.optString("short").orEmpty().ifEmpty { title }
        // What is missing is always told.
        val under = note.ifEmpty { if (look.details) text("days") else "" }
        if (g.width < 120) {
            val s = minOf(g.width, h) - 10
            val x = (g.width - s) / 2
            val y = (h - s) / 2
            g.leaf(x, y, s, level, p.fill, p.empty)
            val minus = if (warning || "−" in big) "−" else ""
            val number = about + minus + (NUMBER.find(big)?.value ?: big)
            return g.stack(listOf(Line(number, 17f, if (warning) p.warning else p.ink, bold = true, money = true)), x + s * .08f, y, s * .84f, s, Side.MIDDLE)
        }
        if (h < LOW) {
            val s = minOf(54f, h - 22)
            g.leaf(PAD, (h - s) / 2, s, level, p.leaf, p.pale, p.card or 0xFF000000.toInt())
            return g.stack(listOf(g.title(if (g.width < WIDE) short else title), g.big(22f), Line(if (g.width < WIDE) note else under, 12f, p.soft, extra = note.isEmpty())),
                PAD + s + 10, 8f, g.width - 2 * PAD - s - 10, h - 16)
        }
        val beside = g.width >= WIDE && look.details && rows.isNotEmpty()
        val s = minOf(h - 18, if (beside) g.width * .48f else g.width - 14, 260f)
        val x = if (beside) PAD - 2 else (g.width - s) / 2
        val y = (h - s) / 2
        g.leaf(x, y, s, level, p.fill, p.empty)
        g.stack(listOf(Line(if (beside) short else title, 13f, p.ink), g.big(29f * maxOf(1f, s / 190), onLeaf = true), Line(under, 12.5f, p.ink, extra = note.isEmpty(), lines = if (note.isEmpty()) 1 else 2)),
            x + s * .09f, y + s * .2f, s * .82f, s * .6f, Side.MIDDLE)
        if (beside) {
            val left = x + s + 14
            amounts(g, text("side"), left, g.width - PAD - left, h, listOf(p.pale, p.stem, p.leaf))
        }
    }

    /** [head] and the rows as a name and an amount each, in the middle of [h]. */
    private fun amounts(g: Garden, head: String, x: Float, w: Float, h: Float, dots: List<Int> = emptyList(), top: Float = 0f) {
        val line = 21f
        val lead = if (head.isEmpty()) 0f else 22f
        val shown = rows.take(((h - lead - 12) / line).toInt())
        var y = top + (h - lead - shown.size * line) / 2
        if (head.isNotEmpty()) g.line(g.title(head), x, y, w, 18f)
        y += lead
        for ((i, row) in shown.withIndex()) {
            val dot = dots.getOrNull(i)
            if (dot != null) g.dot(x, y + line / 2 - 4, 8f, dot)
            val from = x + if (dot != null) 14 else 0
            val value = if (row.amount.isEmpty()) Line(row.date, 13.5f, g.palette.ink, bold = true) else Line(row.amount, 13.5f, g.palette.ink, bold = true, money = true)
            val used = g.line(value, x, y, w, line, Side.END, room = w * .68f)
            g.line(Line(row.name, 13f, g.palette.soft), from, y, x + w - used - 6 - from, line)
            y += line
        }
    }

    private fun goal(g: Garden, h: Float) {
        val p = g.palette
        val share = "$percent%"
        if (g.width < 120) {
            val tall = minOf(h - 16, 90f)
            g.sprout(4f, (h - tall) / 2, tall, percent)
            return g.stack(listOf(Line(about + share, 17f, p.ink, bold = true)), 4 + tall * .47f, 0f, g.width - tall * .47f - 10, h)
        }
        if (h < LOW) {
            val tall = minOf(h - 18, 90f)
            g.sprout(8f, (h - tall) / 2, tall, percent)
            val x = 8 + tall / 2 + 6
            return g.stack(listOf(g.title("$title · $share"), g.big(21f), Line(if (look.details && g.width >= WIDE) text("of") else note, 12f, p.soft, extra = note.isEmpty())),
                x, 8f, g.width - PAD - x, h - 16)
        }
        val beside = g.width >= WIDE && look.details
        val tall = minOf(h - 24, g.width * .9f, 240f)
        g.sprout(6f, (h - tall) / 2, tall, percent)
        val x = 6 + tall / 2 + if (beside) 14 else 6
        val w = g.width - PAD - x
        val share2 = Line(share, if (beside) 36f else 31f, p.ink, bold = true)
        if (beside) {
            val block = 21f * rows.size
            val head = minOf(h - block - 20, if (note.isEmpty()) 72f else 100f)
            val top = (h - head - block) / 2
            g.stack(listOf(g.title(title), share2, Line(note, 11.5f, p.soft, lines = 2)), x, top, w, head)
            return amounts(g, "", x, w, block + 12, top = top + head - 6)
        }
        g.stack(listOf(g.title(title), share2, g.big(17f), Line(note.ifEmpty { if (look.details) text("of") else "" }, 11.5f, p.soft, extra = note.isEmpty(), lines = if (note.isEmpty()) 1 else 3)),
            x, 10f, w, h - 20)
    }

    private fun balance(g: Garden, h: Float) {
        val p = g.palette
        val said = Line(note, 11.5f, p.soft, lines = 2)
        if (h < LOW) {
            if (g.width < WIDE) return g.stack(listOf(g.title(title), g.big(24f), said), PAD, 8f, g.width - 2 * PAD, h - 16)
            g.mark(PAD, (h - 36) / 2, 36f)
            val x = PAD + 46
            val side = if (look.details) minOf(g.width * .42f, 150f) else 0f
            g.stack(listOf(g.title(title), g.big(25f), said), x, 8f, g.width - PAD - side - 10 - x, h - 16)
            if (look.details) amounts(g, "", g.width - PAD - side, side, h)
            return
        }
        val block = if (look.details) 21f * rows.size + 10 else 0f
        g.mark(PAD, 12f, 30f)
        g.stack(listOf(g.title(title), g.big(if (g.width >= WIDE) 32f else 24f), said), PAD, 44f, g.width - 2 * PAD, h - 44 - block - 6)
        if (block > 0) amounts(g, "", PAD, g.width - 2 * PAD, block + 12, top = h - block - 12)
    }

    private fun Garden.picture(row: Row, x: Float, y: Float, size: Float) = picture(x, y, size, row.emoji, row.colour, row.logo)

    private fun fits(h: Float) = (h / 31).toInt()

    /** As many of the rows as fit under [y], spread over the room there is. */
    private fun list(g: Garden, y: Float, h: Float) {
        val p = g.palette
        val fit = fits(h).coerceIn(1, rows.size)
        val each = minOf(h / fit, 52f)
        val logo = minOf(each - 4, 30f)
        val shown = rows.take(fit)
        val x = PAD + logo + 9
        val end = g.width - PAD
        fun amount(row: Row) = Line(row.amount, 15f, p.ink, bold = true, money = true)
        fun name(row: Row) = Line(row.name, 14f, p.ink)
        fun room(row: Row) = end - x - 8 - g.widthOf(amount(row))
        // All the same way. A cut name says less than the picture does.
        val named = shown.all { room(it) >= minOf(g.widthOf(name(it)) * Garden.SHRINK, 90f) }
        for ((i, row) in shown.withIndex()) {
            val top = y + i * each + (h - each * fit) / 2 * (if (fit == rows.size) 1 else 0)
            g.picture(row, PAD, top + (each - logo) / 2, logo)
            if (!named && row.date.isEmpty() && look.details) {
                g.stack(listOf(Line(row.name, 11.5f, p.soft), amount(row)), x, top, end - x, each)
                continue
            }
            val used = g.line(amount(row), PAD, top, end - PAD, each, Side.END, room = end - x - 24)
            val room = end - used - 8 - x
            val date = Line(if (look.details) row.date else "", 12f, p.soft)
            when {
                !named -> g.line(date, x, top, room, each)
                row.date.isEmpty() -> if (look.details) g.line(name(row), x, top, room, each)
                each >= 36 -> g.stack(listOf(name(row), date), x, top, room, each)
                else -> {
                    val w = g.line(name(row), x, top, room, each)
                    if (room - w > 46) g.line(date, x + w + 8, top, room - w - 8, each)
                }
            }
        }
    }

    private fun bills(g: Garden, h: Float) {
        val p = g.palette
        if (h < LOW) {
            val row = rows.first()
            val s = minOf(42f, h - 20)
            g.picture(row, PAD, (h - s) / 2, s)
            val x = PAD + s + 10
            val due = text("brief").ifEmpty { row.date }
            val amount = Line(row.amount, 21f, p.ink, bold = true, money = true)
            return if (g.width < WIDE) {
                g.stack(listOf(g.title(due), amount), x, 8f, g.width - PAD - x, h - 16)
            } else {
                val w = g.line(amount, x, 0f, g.width - PAD - x, h, Side.END, room = (g.width - PAD - x) * .6f)
                g.stack(listOf(Line(row.name, 15f, p.ink), g.title(due)), x, 8f, g.width - PAD - x - w - 8, h - 16)
            }
        }
        val inner = g.width - 2 * PAD
        val tall = h >= TALL
        val hung = rows.take((inner / 68).toInt())
        val listed = if (tall) maxOf(hung.size, minOf(rows.size, fits(h - 100))) else hung.size
        val sum = data?.optJSONArray("totals")?.optString(listed - 1).orEmpty().let { if (look.hide) masked(it) else it }
        val total = if (g.width >= WIDE) g.line(Line(sum, 18f, p.ink, bold = true, money = true), PAD, 10f, inner, 22f, Side.END, room = inner * .6f) else 0f
        g.line(g.title(title), PAD, 10f, inner - total - 8, 22f)
        if (g.width < WIDE) return list(g, 34f, h - 42)
        val y = if (tall) 36f else 34 + (h - 34 - 72) / 2 - 14
        g.branch(8f, y, g.width - 16)
        val places = spread(hung.map { it.weight }, inner - 64, 68f)
        for ((i, row) in hung.withIndex()) {
            val middle = PAD + 32 + places[i]
            g.picture(row, middle - 16, y + 12, 32f)
            if (!tall) {
                g.line(Line(row.amount, 14f, p.ink, bold = true, money = true), middle - 32, y + 50, 64f, 20f, Side.MIDDLE)
                if (look.details) g.line(Line(row.date, 11.5f, p.soft), middle - 32, y + 68, 64f, 16f, Side.MIDDLE)
            }
        }
        if (tall) list(g, 92f, h - 100)
    }

    /** Where on a line of [length] each of [days] stands: by its day, but at least [gap] after the one before. */
    private fun spread(days: List<Int>, length: Float, gap: Float): List<Float> {
        val last = (days.maxOrNull() ?: 0).coerceAtLeast(10)
        val at = days.map { it.coerceAtLeast(0) * length / last }.toMutableList()
        for (i in 1 until at.size) at[i] = maxOf(at[i], at[i - 1] + gap)
        for (i in at.indices.reversed()) at[i] = minOf(at[i], length - (at.size - 1 - i) * gap)
        return at
    }

    private fun accounts(g: Garden, h: Float) {
        val p = g.palette
        if (h < LOW) return list(g, 8f, h - 16)
        g.line(g.title(title), PAD, 10f, g.width - 2 * PAD, 20f)
        if (g.width < WIDE) return list(g, 32f, h - 40)
        val inner = g.width - 2 * PAD
        val tall = h >= TALL
        val shown = rows.take((inner / 74).toInt())
        val each = inner / shown.size
        val most = if (tall) 84f else minOf(h - 32 - 48, each - 4, 130f)
        val largest = shown.maxOf { it.weight }.coerceAtLeast(1)
        val floor = 32 + most + if (tall) 0f else maxOf((h - 32 - 48 - most) / 2, 0f)
        for ((i, row) in shown.withIndex()) {
            // The leaf, not its height, is as large as the account.
            val s = maxOf(most * sqrt(row.weight.coerceAtLeast(0) / largest.toFloat()), 44f)
            val middle = PAD + each * (i + .5f)
            g.leaf(middle - s / 2, floor - s, s, 1f, p.leaf, p.leaf)
            val logo = minOf(30f, s * .54f)
            g.picture(row, middle - logo / 2, floor - s / 2 - logo / 2 + s * .02f, logo)
            if (!tall) {
                if (look.details) g.line(Line(row.name, 12f, p.soft), middle - each / 2 + 2, floor + 3, each - 4, 17f, Side.MIDDLE)
                g.line(Line(row.amount, 14.5f, p.ink, bold = true, money = true), middle - each / 2 + 2, floor + if (look.details) 20 else 6, each - 4, 20f, Side.MIDDLE)
            }
        }
        if (tall) list(g, floor + 8, h - floor - 16)
    }

    companion object {
        /** Small, normal and large. */
        private val TEXT_SIZES = listOf(0.88f, 1f, 1.15f)
        private const val PAD = 14f
        /** Less is one row of the home screen. */
        private const val LOW = 130f
        private const val TALL = 250f
        private const val WIDE = 270f
        private val NUMBER = Regex("""[0-9•][0-9.,•]*""")

        fun masked(text: String) = text.replace(NUMBER, "••••")

        /** The goal chosen, or else the nearest that is not reached. */
        fun goalOf(all: JSONObject?, id: Int?): JSONObject? {
            val goals = all?.optJSONArray("goals") ?: return all
            val list = (0 until goals.length()).map(goals::getJSONObject)
            return list.firstOrNull { it.optInt("id") == id } ?: list.firstOrNull { it.optInt("bar") < 100 } ?: list.firstOrNull() ?: all
        }
    }
}
