package music.serene.serene_music

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.io.File

/**
 * Pinned items. Core writes pins_widget.json into the app files folder
 * ({"pins":[{"kind","id","title","subtitle","art"}]}); this shows up to 4
 * (2 when the widget is small). Missing or empty file: the "Pin playlists in
 * Library" frame. A tap on a pin opens it (a song plays), elsewhere the app.
 */
class PinsWidget : AppWidgetProvider() {
    private class Pin(val kind: String, val id: String, val title: String, val subtitle: String?, val art: String?)

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) draw(context, manager, id)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, newOptions: Bundle) {
        draw(context, manager, id)
    }

    private fun readPins(ctx: Context): List<Pin> = try {
        val file = File(ctx.filesDir, "pins_widget.json")
        if (!file.exists()) emptyList() else {
            val arr = JSONObject(file.readText()).optJSONArray("pins")
            val out = ArrayList<Pin>()
            if (arr != null) for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val title = o.optString("title", "")
                if (title.isEmpty()) continue
                out.add(Pin(o.optString("kind"), o.optString("id"), title, o.optString("subtitle", "").ifEmpty { null }, o.optString("art", "").ifEmpty { null }))
            }
            out
        }
    } catch (_: Throwable) {
        emptyList()
    }

    private fun draw(ctx: Context, manager: AppWidgetManager, id: Int) {
        val h = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0)
        val limit = if (h >= 180) 4 else 2
        val pins = readPins(ctx).take(limit)
        val v = RemoteViews(ctx.packageName, R.layout.widget_pins)
        v.setInt(R.id.w_bg, "setColorFilter", WidgetKit.FALLBACK_TINT)
        v.setOnClickPendingIntent(R.id.w_root, WidgetKit.openApp(ctx))
        if (pins.isEmpty()) {
            v.setViewVisibility(R.id.w_empty, View.VISIBLE)
            v.setViewVisibility(R.id.w_list, View.GONE)
            v.setTextViewText(R.id.w_title, "Pin playlists in Library")
            v.setTextViewText(R.id.w_artist, "Long-press a playlist, then Pin")
        } else {
            v.setViewVisibility(R.id.w_empty, View.GONE)
            v.setViewVisibility(R.id.w_list, View.VISIBLE)
            val rows = listOf(
                Triple(R.id.p0_row, R.id.p0_art, Pair(R.id.p0_title, R.id.p0_sub)),
                Triple(R.id.p1_row, R.id.p1_art, Pair(R.id.p1_title, R.id.p1_sub)),
                Triple(R.id.p2_row, R.id.p2_art, Pair(R.id.p2_title, R.id.p2_sub)),
                Triple(R.id.p3_row, R.id.p3_art, Pair(R.id.p3_title, R.id.p3_sub)),
            )
            rows.forEachIndexed { i, (row, art, texts) ->
                val p = pins.getOrNull(i)
                v.setViewVisibility(row, if (p == null) View.GONE else View.VISIBLE)
                if (p == null) return@forEachIndexed
                v.setTextViewText(texts.first, p.title)
                v.setOnClickPendingIntent(row, WidgetKit.tap(ctx, "open|${p.kind}|${p.id}"))
                v.setTextViewText(texts.second, p.subtitle ?: "")
                v.setViewVisibility(texts.second, if (p.subtitle == null) View.GONE else View.VISIBLE)
                // Round art only from a local file path; otherwise a calm empty disc.
                val bmp = if (p.art != null && p.art.startsWith("/")) WidgetKit.roundCover(p.art, 120) else null
                if (bmp != null) v.setImageViewBitmap(art, bmp) else v.setImageViewResource(art, R.drawable.widget_cover_empty)
            }
        }
        manager.updateAppWidget(id, v)
    }
}
