package music.serene.serene_music

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.view.KeyEvent

/**
 * Shared helpers for the home-screen widgets and the quick settings tile.
 * Flutter writes the data with the home_widget plugin into the
 * "HomeWidgetPreferences" file; this reads it. Buttons send media-button
 * broadcasts to audio_service's MediaButtonReceiver, so no Flutter engine has
 * to be running for a tap to work.
 */
object WidgetKit {
    private const val PREFS = "HomeWidgetPreferences"
    private const val MEDIA_RECEIVER = "com.ryanheise.audioservice.MediaButtonReceiver"

    // Fallbacks: SereneColors.tint-ish dark teal and amber.
    const val FALLBACK_TINT = 0xFF0A3540.toInt()
    const val FALLBACK_ACCENT = 0xFFE8A94A.toInt()

    fun str(ctx: Context, key: String): String? =
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).all[key] as? String

    fun bool(ctx: Context, key: String): Boolean =
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).all[key] as? Boolean ?: false

    fun int(ctx: Context, key: String, def: Int): Int =
        (ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).all[key] as? Number)?.toInt() ?: def

    /**
     * The key for the play button: a tap by a person starts Serene also while another app plays.
     * audio_service uses "mute" for the notification's own Play, which a car or headset never sends.
     */
    fun playKey(playing: Boolean): Int =
        if (playing) KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE else KeyEvent.KEYCODE_MUTE

    /** A broadcast that presses a media key on the player. */
    fun mediaPending(ctx: Context, keyCode: Int): PendingIntent =
        PendingIntent.getBroadcast(ctx, keyCode, mediaIntent(ctx, keyCode), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun mediaIntent(ctx: Context, keyCode: Int): Intent =
        Intent(Intent.ACTION_MEDIA_BUTTON)
            .setComponent(ComponentName(ctx.packageName, MEDIA_RECEIVER))
            .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))

    /**
     * Opens Serene's screen. It names the screen itself, not the launcher entry: that one
     * changes with the app icon (AppIcon.kt), and a widget keeps its intent for a long time.
     */
    private fun open(ctx: Context): Intent =
        Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setClass(ctx, SereneActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    /** Opens the app. */
    fun openApp(ctx: Context): PendingIntent {
        return PendingIntent.getActivity(ctx, 0, open(ctx), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /** quick_actions hands this extra to Dart (quick_shortcuts.dart), like an app-icon shortcut. */
    const val TAP = "some unique action key"

    /** Opens the app and does [action]: "open|kind|id" or "play|kind|id". */
    fun tap(ctx: Context, action: String): PendingIntent {
        val i = open(ctx).putExtra(TAP, action)
        return PendingIntent.getActivity(ctx, action.hashCode(), i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /** Serene was closed by Android while it played: nothing plays when it starts again. */
    fun nothingPlays(ctx: Context) {
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.all["np_playing"] != true) return
        prefs.edit().putBoolean("np_playing", false).apply()
        val manager = AppWidgetManager.getInstance(ctx) ?: return
        val ids = manager.getAppWidgetIds(ComponentName(ctx, NowPlayingWidget::class.java))
        if (ids.isNotEmpty()) NowPlayingWidget().onUpdate(ctx, manager, ids)
    }

    /** The cover file as a round bitmap of about [px] pixels, or null. */
    fun roundCover(path: String?, px: Int): Bitmap? {
        if (path.isNullOrEmpty()) return null
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0) return null
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= px) sample *= 2
            val src = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
            val side = minOf(src.width, src.height)
            val out = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
            val c = Canvas(out)
            val p = Paint(Paint.ANTI_ALIAS_FLAG)
            c.drawCircle(px / 2f, px / 2f, px / 2f, p)
            p.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
            val sx = (src.width - side) / 2
            val sy = (src.height - side) / 2
            c.drawBitmap(src, android.graphics.Rect(sx, sy, sx + side, sy + side), android.graphics.Rect(0, 0, px, px), p)
            src.recycle()
            out
        } catch (_: Throwable) {
            null
        }
    }
}
