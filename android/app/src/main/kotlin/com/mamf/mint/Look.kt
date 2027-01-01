package com.mamf.mint

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** How one widget looks and what it shows, as chosen in GlanceSettings. Each on the home screen has its own. */
data class Look(
    val colour: String = "phone",
    /** Of 100, for the colour "glass". */
    val seeThrough: Int = 45,
    val textSize: Int = 1,
    val details: Boolean = true,
    val hide: Boolean = false,
    val month: Boolean = false,
    /** Null for all, also those added later. */
    val accounts: Set<Int>? = null,
    /** Null for the nearest. */
    val goal: Int? = null,
) {
    fun json(): JSONObject = JSONObject().put("colour", colour).put("seeThrough", seeThrough).put("textSize", textSize)
            .put("details", details).put("hide", hide).put("month", month)
            .put("accounts", accounts?.let { JSONArray(it) }).put("goal", goal)

    fun save(context: Context, id: Int) = prefs(context).edit().putString("$id", json().toString()).apply()

    companion object {
        private fun prefs(context: Context) = context.getSharedPreferences("looks", Context.MODE_PRIVATE)

        fun of(context: Context, id: Int) = prefs(context).getString("$id", null)?.let(::read) ?: Look()

        fun read(text: String): Look {
            val json = JSONObject(text)
            return Look(
                json.getString("colour"), json.getInt("seeThrough"), json.getInt("textSize"),
                json.getBoolean("details"), json.getBoolean("hide"), json.getBoolean("month"),
                json.optJSONArray("accounts")?.let { ids -> (0 until ids.length()).map(ids::getInt).toSet() },
                if (json.has("goal")) json.getInt("goal") else null,
            )
        }

        fun forget(context: Context, ids: IntArray) =
            prefs(context).edit().apply { ids.forEach { remove("$it") } }.apply()

        fun forgetAll(context: Context) = prefs(context).edit().clear().apply()
    }
}
