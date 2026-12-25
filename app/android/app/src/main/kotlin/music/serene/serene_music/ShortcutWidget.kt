package music.serene.serene_music

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.widget.RemoteViews

/** Shows the last played playlist, album or mix with its cover; a tap plays it again. */
class ShortcutWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) {
            val v = RemoteViews(context.packageName, R.layout.widget_shortcut)
            val tint = WidgetKit.int(context, "np_tint", WidgetKit.FALLBACK_TINT)
            v.setInt(R.id.w_bg, "setColorFilter", tint)
            val cover = WidgetKit.roundCover(WidgetKit.str(context, "ctx_cover"), 300)
            if (cover != null) v.setImageViewBitmap(R.id.w_cover, cover) else v.setImageViewResource(R.id.w_cover, R.drawable.widget_cover_empty)
            val name = WidgetKit.str(context, "ctx_title")
            v.setTextViewText(R.id.w_title, name ?: "Play something first")
            v.setOnClickPendingIntent(
                R.id.w_root,
                if (name == null) WidgetKit.openApp(context)
                else WidgetKit.tap(context, "play|${WidgetKit.str(context, "ctx_kind") ?: ""}|${WidgetKit.str(context, "ctx_id") ?: ""}"),
            )
            manager.updateAppWidget(id, v)
        }
    }
}
