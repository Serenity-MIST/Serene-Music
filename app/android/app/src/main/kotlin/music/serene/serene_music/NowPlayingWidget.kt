package music.serene.serene_music

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.os.Bundle
import android.view.KeyEvent
import android.widget.RemoteViews

/** Now playing widget: 2x1 (cover, play/pause, next) up to 4x2 (adds title, artist, previous). */
class NowPlayingWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) draw(context, manager, id)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, newOptions: Bundle) {
        draw(context, manager, id)
    }

    private fun draw(ctx: Context, manager: AppWidgetManager, id: Int) {
        val opts = manager.getAppWidgetOptions(id)
        val w = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
        val h = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0)
        val large = w >= 220 && h >= 100
        val v = RemoteViews(ctx.packageName, if (large) R.layout.widget_now_large else R.layout.widget_now_small)

        val title = WidgetKit.str(ctx, "np_title")
        val playing = WidgetKit.bool(ctx, "np_playing")
        val tint = WidgetKit.int(ctx, "np_tint", WidgetKit.FALLBACK_TINT)
        val accent = WidgetKit.int(ctx, "np_accent", WidgetKit.FALLBACK_ACCENT)

        v.setInt(R.id.w_bg, "setColorFilter", tint)
        v.setInt(R.id.w_play_bg, "setColorFilter", accent)
        val cover = WidgetKit.roundCover(WidgetKit.str(ctx, "np_cover"), if (large) 360 else 200)
        if (cover != null) v.setImageViewBitmap(R.id.w_cover, cover) else v.setImageViewResource(R.id.w_cover, R.drawable.widget_cover_empty)
        v.setImageViewResource(R.id.w_play, if (playing) R.drawable.ic_w_pause else R.drawable.ic_w_play)
        v.setContentDescription(R.id.w_play, if (playing) "Pause" else "Play")
        v.setOnClickPendingIntent(R.id.w_play, WidgetKit.mediaPending(ctx, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
        v.setOnClickPendingIntent(R.id.w_next, WidgetKit.mediaPending(ctx, KeyEvent.KEYCODE_MEDIA_NEXT))
        v.setOnClickPendingIntent(R.id.w_root, WidgetKit.openApp(ctx))
        if (large) {
            v.setTextViewText(R.id.w_title, title ?: "Nothing playing")
            v.setTextViewText(R.id.w_artist, WidgetKit.str(ctx, "np_artist") ?: "")
            v.setOnClickPendingIntent(R.id.w_prev, WidgetKit.mediaPending(ctx, KeyEvent.KEYCODE_MEDIA_PREVIOUS))
        }
        manager.updateAppWidget(id, v)
    }
}
