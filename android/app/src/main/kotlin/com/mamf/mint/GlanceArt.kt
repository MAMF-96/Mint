package com.mamf.mint

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.util.Base64
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/** The pictures in the widgets, which can only show a ready bitmap. */
object GlanceArt {
    private const val TICKS = 54
    private const val PICTURE = 24

    /** The dial of Home (MintDial in charts.dart). [spent], [bills] and [today] are percentages. */
    fun dial(context: Context, side: Int, spent: Int, bills: Int, today: Int, rtl: Boolean): Bitmap {
        val density = context.resources.displayMetrics.density
        val size = (side * density).roundToInt()
        val bitmap = Bitmap.createBitmap(size, (size * 0.86f).roundToInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val tick = size * 0.06f
        val middle = size / 2f
        val radius = middle - tick
        val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            strokeWidth = size * 0.019f
            strokeCap = Paint.Cap.ROUND
        }
        fun count(share: Int) = if (share <= 0) 0 else if (share >= 100) TICKS else (share * TICKS / 100f).roundToInt().coerceIn(1, TICKS - 1)
        fun at(share: Float): Pair<Float, Float> {
            val angle = Math.PI * (0.86 + 1.28 * share)
            return (cos(angle) * if (rtl) -1 else 1).toFloat() to sin(angle).toFloat()
        }
        val green = count(spent)
        val warm = count(spent + bills)
        for (i in 0 until TICKS) {
            val (x, y) = at(i / (TICKS - 1f))
            val half = if (i in green until warm) tick * 0.3f else tick / 2
            line.color = context.getColor(if (i < green) R.color.glance_bar else if (i < warm) R.color.glance_warm else R.color.glance_track)
            canvas.drawLine(middle + x * (radius - half), middle + y * (radius - half), middle + x * (radius + half), middle + y * (radius + half), line)
        }
        val (x, y) = at(today.coerceIn(0, 100) / 100f)
        canvas.drawCircle(middle + x * radius, middle + y * radius, tick, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = context.getColor(R.color.glance_card) })
        context.getDrawable(R.drawable.ic_mark)?.apply {
            val half = tick * 0.82f
            setBounds((middle + x * radius - half).roundToInt(), (middle + y * radius - half).roundToInt(),
                (middle + x * radius + half).roundToInt(), (middle + y * radius + half).roundToInt())
            draw(canvas)
        }
        return bitmap
    }

    /** A company's [logo] as an asset or "data:" and base64, else the [emoji] on its colour. Null without either. */
    fun picture(context: Context, emoji: String, colour: Int, logo: String): Bitmap? {
        val size = (PICTURE * context.resources.displayMetrics.density).roundToInt()
        val image = runCatching {
            if (logo.startsWith("data:")) {
                Base64.decode(logo.substring(5), Base64.DEFAULT).let { BitmapFactory.decodeByteArray(it, 0, it.size) }
            } else if (logo.isNotEmpty()) {
                context.assets.open("flutter_assets/$logo").use(BitmapFactory::decodeStream)
            } else {
                null
            }
        }.getOrNull()
        if (image == null && emoji.isEmpty()) return null
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val corner = size * 0.27f
        if (image != null) {
            val scale = size.toFloat() / minOf(image.width, image.height)
            paint.shader = BitmapShader(image, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                setLocalMatrix(Matrix().apply {
                    setScale(scale, scale)
                    postTranslate((size - image.width * scale) / 2, (size - image.height * scale) / 2)
                })
            }
            canvas.drawRoundRect(0f, 0f, size.toFloat(), size.toFloat(), corner, corner, paint)
            return bitmap
        }
        paint.color = colour
        paint.alpha = 56
        canvas.drawRoundRect(0f, 0f, size.toFloat(), size.toFloat(), corner, corner, paint)
        paint.alpha = 255
        paint.textSize = size * 0.58f
        paint.textAlign = Paint.Align.CENTER
        canvas.drawText(emoji, size / 2f, size / 2f - (paint.ascent() + paint.descent()) / 2, paint)
        return bitmap
    }
}
