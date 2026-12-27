package music.serene.serene_music

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.os.Build
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * Serene's picture on the phone. Each choice is an `activity-alias` in the manifest that opens
 * [SereneActivity]; Android itself remembers which one is on, so nothing is kept here.
 */
object AppIcon {
    /** The alias with today's icon. It has the old activity's name: launchers remember it. */
    private const val DEFAULT = "serene"
    private val aliases = mapOf(DEFAULT to "MainActivity", "hutao" to "IconHuTao", "furina" to "IconFurina")

    private fun component(app: Context, alias: String) =
        ComponentName(app.packageName, "${SereneActivity::class.java.`package`!!.name}.$alias")

    /** The id of the icon that is on. */
    fun current(app: Context): String = aliases.entries.firstOrNull { (id, alias) ->
        id != DEFAULT && app.packageManager.getComponentEnabledSetting(component(app, alias)) ==
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED
    }?.key ?: DEFAULT

    /** Turns [id] on and the others off. Serene goes on running, and so does the music. */
    fun set(app: Context, id: String) {
        val chosen = requireNotNull(aliases[id])
        val on = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        val off = PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val pm = app.packageManager
        // The new one first: there must never be a moment with no icon at all.
        val steps = listOf(chosen to on) + aliases.values.filter { it != chosen }.map { it to off }
        if (Build.VERSION.SDK_INT >= 33) {
            pm.setComponentEnabledSettings(steps.map { (alias, state) ->
                PackageManager.ComponentEnabledSetting(component(app, alias), state, PackageManager.DONT_KILL_APP)
            })
        } else {
            for ((alias, state) in steps) {
                pm.setComponentEnabledSetting(component(app, alias), state, PackageManager.DONT_KILL_APP)
            }
        }
    }

    /** True when this phone's home screen lets apps add a shortcut. */
    fun canPin(app: Context): Boolean = ShortcutManagerCompat.isRequestPinShortcutSupported(app)

    /**
     * Asks the home screen to add a shortcut that opens Serene with [picture] (any image file).
     * True only means that the question was asked; [ShortcutAddedReceiver] hears when it was added.
     */
    fun pin(app: Context, id: String, label: String, picture: ByteArray): Boolean {
        val icon = adaptive(app, picture) ?: return false
        val open = Intent(Intent.ACTION_MAIN)
            .setClass(app, SereneActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val info = ShortcutInfoCompat.Builder(app, "icon:$id")
            .setShortLabel(label)
            .setIcon(IconCompat.createWithAdaptiveBitmap(icon))
            .setIntent(open)
            .build()
        val added = PendingIntent.getBroadcast(
            app, id.hashCode(),
            Intent(app, ShortcutAddedReceiver::class.java).putExtra(ShortcutAddedReceiver.ID, id),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return ShortcutManagerCompat.requestPinShortcut(app, info, added.intentSender)
    }

    /**
     * The picture in the middle 72 of 108 dp (a quarter of its size free on each side), which is
     * what a launcher's round or square cut-out shows. Its edge colours run on to the outside.
     */
    private fun adaptive(app: Context, picture: ByteArray): Bitmap? {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(picture, 0, picture.size, size)
        val whole = Math.round(108 * app.resources.displayMetrics.density)
        val inside = whole * 72f / 108f
        // A huge photo is read smaller.
        var sample = 1
        while (minOf(size.outWidth, size.outHeight) / (sample * 2) >= inside) sample *= 2
        val image = BitmapFactory.decodeByteArray(
            picture, 0, picture.size, BitmapFactory.Options().apply { inSampleSize = sample },
        ) ?: return null
        // The middle square of a picture that isn't square.
        val scale = inside / minOf(image.width, image.height)
        val fit = Matrix().apply {
            setScale(scale, scale)
            postTranslate((whole - image.width * scale) / 2, (whole - image.height * scale) / 2)
        }
        val out = Bitmap.createBitmap(whole, whole, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(Color.rgb(0x0B, 0x0D, 0x10)) // Serene's ground, behind a see-through picture
        canvas.drawPaint(Paint(Paint.FILTER_BITMAP_FLAG).apply {
            shader = BitmapShader(image, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply { setLocalMatrix(fit) }
        })
        return out
    }
}

/** The home screen says that the shortcut is really there. */
class ShortcutAddedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        NativeBridge.toDart("shortcutAdded", intent.getStringExtra(ID), null)
    }

    companion object {
        const val ID = "id"
    }
}
