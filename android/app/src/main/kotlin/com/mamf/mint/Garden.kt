package com.mamf.mint

import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.Layout
import android.text.SpannableString
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextDirectionHeuristics
import android.text.TextPaint
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.util.Base64
import kotlin.math.ceil
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** The colours of a widget. [fill] is the full part of a leaf with text on it, [empty] the rest. */
class Palette(
    val card: Int, val ink: Int, val soft: Int, val leaf: Int, val pale: Int, val stem: Int,
    val fill: Int, val empty: Int, val warning: Int, val shadow: Boolean = false,
) {
    companion object {
        private fun c(hex: String) = Color.parseColor(hex)
        val light = Palette(c("#F5F7F0"), c("#234E40"), c("#4B6459"), c("#3C7D67"), c("#D5E5DB"), c("#B9791F"), c("#A9D5C1"), c("#E4EFE6"), c("#8A5A12"))
        val dark = Palette(c("#21362D"), c("#EDF5F1"), c("#BFD3CA"), c("#8FD6BA"), c("#3D5A4D"), c("#F0C67C"), c("#3C7D67"), c("#2B463A"), c("#F0C67C"))
        private val green = Palette(c("#2F6F5A"), c("#FFFFFF"), c("#D9EEE4"), c("#BDEBD6"), c("#4A8571"), c("#F6D08A"), c("#1F4D3D"), c("#3D7C67"), c("#F6D08A"))

        fun of(look: Look, night: Boolean) = when (look.colour) {
            "light" -> light
            "dark" -> dark
            "green" -> green
            "glass" -> Palette(Color.argb(255 * (100 - look.seeThrough) / 100, 16, 32, 26), c("#FFFFFF"), c("#E6F0EB"), c("#9BE3C4"),
                c("#40FFFFFF"), c("#F0C67C"), c("#CC2F6F5A"), c("#26FFFFFF"), c("#F0C67C"), shadow = true)
            else -> if (night) dark else light
        }

        fun isNight(context: Context) =
            context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    }
}

/** A line of text. What is [money] has its currency small, and pale unless it is [onLeaf]. The [extra] ones go first when there is no room. */
class Line(val text: String, val size: Float, val colour: Int, val bold: Boolean = false, val money: Boolean = false, val extra: Boolean = false, val lines: Int = 1, val onLeaf: Boolean = false)

enum class Side { START, MIDDLE, END }

/**
 * Draws on a bitmap of [width] by [height] dp, because a widget can show nothing else with the app's letters and shapes.
 * Everything is placed from the left, and lands on the other side in Arabic.
 */
class Garden(private val context: Context, val width: Float, val height: Float, private val rtl: Boolean, val palette: Palette, private val textScale: Float) {
    // A widget may not hold more than one and a half screens of pixels, and this one may hold two pictures.
    private val scale = context.resources.displayMetrics.let {
        minOf(it.density, sqrt(it.widthPixels * it.heightPixels * 0.6f / (width * height)))
    }
    val bitmap: Bitmap = Bitmap.createBitmap((width * scale).roundToInt().coerceAtLeast(1), (height * scale).roundToInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
    private val canvas = Canvas(bitmap).apply { scale(scale, scale) }

    private fun fill(colour: Int) = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = colour }
    private fun stroke(colour: Int, width: Float) = fill(colour).apply {
        style = Paint.Style.STROKE
        strokeWidth = width
        strokeCap = Paint.Cap.ROUND
    }

    /** Where something [w] wide starts. */
    private fun at(x: Float, w: Float) = if (rtl) width - x - w else x

    private fun mirrored(x: Float, y: Float, w: Float, by: Float, draw: Canvas.() -> Unit) {
        canvas.save()
        canvas.translate(if (rtl) width - x else x, y)
        canvas.scale(if (rtl) -by else by, by)
        canvas.draw()
        canvas.restore()
    }

    private fun layout(line: Line, w: Float, shrink: Float): StaticLayout {
        val text = SpannableString(line.text)
        if (line.money) {
            for (m in CURRENCY.findAll(line.text)) {
                text.setSpan(RelativeSizeSpan(0.62f), m.range.first, m.range.last + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                if (line.colour == palette.ink && !line.onLeaf) text.setSpan(ForegroundColorSpan(palette.soft), m.range.first, m.range.last + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
            color = line.colour
            typeface = font(context, line.bold)
            textSize = line.size * textScale * shrink
            if (palette.shadow) setShadowLayer(2f, 0f, 0.5f, 0x80000000.toInt())
        }
        if (line.lines == 1) {
            // Half a number would be a wrong one, so an amount becomes as small as it must.
            val least = paint.textSize * if (line.money) 0.4f else SHRINK
            while (paint.textSize > least && Layout.getDesiredWidth(text, paint) > w) paint.textSize *= 0.97f
        }
        return StaticLayout.Builder.obtain(text, 0, text.length, paint, ceil(w).toInt().coerceAtLeast(1))
            .setIncludePad(false)
            .setMaxLines(line.lines)
            .setEllipsize(TextUtils.TruncateAt.END)
            .setTextDirection(if (rtl) TextDirectionHeuristics.RTL else TextDirectionHeuristics.LTR)
            .build()
    }

    /** How wide [line] is when nothing holds it back. */
    fun widthOf(line: Line) = layout(line, 1000f, 1f).getLineMax(0)

    private fun put(layout: StaticLayout, x: Float, y: Float, w: Float, side: Side) {
        val wide = (0 until layout.lineCount).maxOf { layout.getLineMax(it) }
        val shift = when (side) {
            Side.START -> 0f
            Side.MIDDLE -> (w - wide) / 2
            Side.END -> w - wide
        }
        canvas.save()
        // The layout is as wide as the whole place, and starts at its own side of it.
        canvas.translate(at(x + shift, layout.width.toFloat()), y)
        layout.draw(canvas)
        canvas.restore()
    }

    /** [lines] under each other, in the middle of [h]. Smaller, or without the extra ones, if they do not fit. */
    fun stack(lines: List<Line>, x: Float, y: Float, w: Float, h: Float, side: Side = Side.START) {
        var shown = lines.filter { it.text.isNotEmpty() }
        while (true) {
            for (shrink in listOf(1f, 0.92f, 0.84f, 0.76f)) {
                val laid = shown.map { layout(it, w, shrink) }
                val tall = laid.sumOf { it.height }
                if (tall > h) {
                    if (shrink < 0.9f && shown.any { it.extra }) break
                    if (shrink > 0.8f) continue
                }
                var top = y + (h - tall) / 2
                for (one in laid) {
                    put(one, x, top, w, side)
                    top += one.height
                }
                return
            }
            shown = shown - shown.last { it.extra }
        }
    }

    /** One line in the middle of [h], at most [room] wide. Returns how wide it came out. */
    fun line(line: Line, x: Float, y: Float, w: Float, h: Float, side: Side = Side.START, room: Float = w): Float {
        if (line.text.isEmpty() || room <= 0) return 0f
        val laid = layout(line, room, 1f)
        put(laid, x, y + (h - laid.height) / 2, w, side)
        return laid.getLineMax(0)
    }

    fun dot(x: Float, y: Float, size: Float, colour: Int) =
        canvas.drawCircle(at(x, size) + size / 2, y + size / 2, size / 2, fill(colour))

    /** The leaf of the icon, filled up to [level] of 1. */
    fun leaf(x: Float, y: Float, size: Float, level: Float, on: Int, off: Int, veins: Int? = null) =
        mirrored(x, y, size, size / 20.5f) {
            translate(-1.5f, -2.4f)
            drawPath(LEAF, fill(off))
            save()
            clipPath(LEAF)
            val top = 21.7f - 18.9f * level.coerceIn(0f, 1f)
            val water = Path().apply {
                moveTo(0f, top)
                repeat(4) { rQuadTo(3f, if (it % 2 == 0) -1.3f else 1.3f, 6f, 0f) }
                lineTo(24f, 24f)
                lineTo(0f, 24f)
                close()
            }
            if (level > 0) if (level >= 1) drawPath(LEAF, fill(on)) else drawPath(water, fill(on))
            restore()
            if (veins != null) drawPath(VEINS, stroke(veins, 0.55f))
        }

    fun mark(x: Float, y: Float, size: Float) {
        val left = at(x, size).roundToInt()
        context.getDrawable(R.drawable.ic_mark)?.apply {
            setBounds(left, y.roundToInt(), left + size.roundToInt(), y.roundToInt() + size.roundToInt())
            draw(canvas)
        }
    }

    /** A plant with ten leaves, one for each tenth of [percent]. Half as wide as it is tall. */
    fun sprout(x: Float, y: Float, h: Float, percent: Int) = mirrored(x, y, h / 2, h / 124f) {
        translate(-18f, 6f)
        drawPath(Path().apply { moveTo(50f, 108f); cubicTo(48f, 70f, 52f, 40f, 50f, 12f) }, stroke(palette.stem, 2.4f))
        for (i in 0 until 10) {
            val right = i % 2 == 1
            twig(if (right) 53f else 47f, 92 - i * 8.6f, if (right) -8f else 98f, 1 - i * 0.035f, if (i < percent / 10) palette.leaf else palette.pale)
        }
    }

    private fun Canvas.twig(x: Float, y: Float, turn: Float, by: Float, colour: Int) {
        save()
        translate(x, y)
        rotate(turn)
        scale(by, by)
        drawPath(TWIG, fill(colour))
        restore()
    }

    /** A branch [w] long and 52 tall. */
    fun branch(x: Float, y: Float, w: Float) = mirrored(x, y, w, 1f) {
        drawPath(Path().apply {
            moveTo(0f, 30f)
            cubicTo(w * .25f, 12f, w * .3f, 46f, w * .5f, 30f)
            cubicTo(w * .7f, 14f, w * .8f, 14f, w, 28f)
        }, stroke(palette.stem, 3f))
        for (i in 0 until 8) {
            twig(w * (0.03f + i * 0.13f), if (i % 2 == 0) 26f else 34f, if (i % 2 == 0) -30f else 60f, 0.55f, palette.leaf)
        }
    }

    /** A company's [logo] as an asset or "data:" and base64, else the [emoji] on its [colour]. */
    fun picture(x: Float, y: Float, size: Float, emoji: String, colour: Int, logo: String) {
        val image = runCatching {
            if (logo.startsWith("data:")) {
                Base64.decode(logo.substring(5), Base64.DEFAULT).let { BitmapFactory.decodeByteArray(it, 0, it.size) }
            } else if (logo.isNotEmpty()) {
                context.assets.open("flutter_assets/$logo").use(BitmapFactory::decodeStream)
            } else {
                null
            }
        }.getOrNull()
        val left = at(x, size)
        val box = RectF(left, y, left + size, y + size)
        val corner = size * 0.27f
        canvas.drawRoundRect(box, corner, corner, fill(Color.WHITE))
        if (image != null) {
            val by = size / minOf(image.width, image.height)
            canvas.drawRoundRect(box, corner, corner, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
                shader = BitmapShader(image, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                    setLocalMatrix(Matrix().apply {
                        setScale(by, by)
                        postTranslate(left + (size - image.width * by) / 2, y + (size - image.height * by) / 2)
                    })
                }
            })
            return
        }
        canvas.drawRoundRect(box, corner, corner, fill(colour).apply { alpha = 40 })
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = size * 0.58f
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(emoji, left + size / 2, y + size / 2 - (paint.ascent() + paint.descent()) / 2, paint)
    }

    companion object {
        /** The smallest a line becomes before it is cut. */
        const val SHRINK = 0.72f
        private val CURRENCY = Regex("""\p{L}[\p{L}.]*""")
        private val fonts = mutableMapOf<Boolean, Typeface>()

        fun font(context: Context, bold: Boolean): Typeface = fonts.getOrPut(bold) {
            val file = if (bold) "ReadexPro_700Bold" else "ReadexPro_400Regular"
            runCatching { Typeface.createFromAsset(context.assets, "flutter_assets/assets/fonts/$file.ttf") }
                .getOrDefault(if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT)
        }

        // The leaf and its veins as in ic_mark, which tool/brand_icons.py draws.
        private val LEAF = Path().apply {
            arcTo(RectF(2.3f, 3.1f, 20.9f, 21.7f), 0f, 270f)
            cubicTo(14.6f, 3.1f, 17.7f, 3f, 20.2f, 3.8f)
            cubicTo(21f, 6.3f, 20.9f, 9.4f, 20.9f, 12.4f)
            close()
        }
        private val VEINS = Path().apply {
            moveTo(6.61f, 17.39f); lineTo(17.29f, 6.71f)
            for (v in listOf(
                floatArrayOf(8.81f, 15.19f, 11.14f, 15.27f, 13.89f, 15.03f), floatArrayOf(8.81f, 15.19f, 8.73f, 12.86f, 8.97f, 10.11f),
                floatArrayOf(11.25f, 12.75f, 13.78f, 12.84f, 16.77f, 12.57f), floatArrayOf(11.25f, 12.75f, 11.16f, 10.22f, 11.43f, 7.23f),
                floatArrayOf(13.69f, 10.31f, 15.51f, 10.37f, 17.66f, 10.19f), floatArrayOf(13.69f, 10.31f, 13.63f, 8.49f, 13.81f, 6.34f),
            )) {
                moveTo(v[0], v[1]); quadTo(v[2], v[3], v[4], v[5])
            }
        }
        private val TWIG = Path().apply {
            cubicTo(2f, -13f, 13f, -15f, 21f, -13f)
            cubicTo(20f, -4f, 12f, 3f, 0f, 0f)
            close()
        }
    }
}
