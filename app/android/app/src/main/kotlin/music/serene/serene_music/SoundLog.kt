package music.serene.serene_music

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.AudioPlaybackConfiguration
import android.media.audiofx.AudioEffect
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.provider.Settings

/** What Android can tell about the sound, for the log. */
object SoundLog {
    private var watching = false
    private var last = ""

    /** The names under which phones keep their own sound effects (each maker has its own). */
    private val effectSetting = Regex("dolby|atmos|sound_?alive|adapt_?sound|equali[sz]er|volume_?limit|loudness|volume_?normali", RegexOption.IGNORE_CASE)

    /** Another app starting or ending a sound can turn the music down. Android does not say which app. */
    fun watch(app: Context, main: Handler) {
        if (watching || Build.VERSION.SDK_INT < 26) return
        watching = true
        val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        am.registerAudioPlaybackCallback(object : AudioManager.AudioPlaybackCallback() {
            override fun onPlaybackConfigChanged(configs: MutableList<AudioPlaybackConfiguration>) {
                val now = playing(configs)
                if (now == last) return
                last = now
                PhoneLog.line("sounds on this phone now: ${now.ifEmpty { "none" }}", "audio")
            }
        }, main)
    }

    private fun playing(configs: List<AudioPlaybackConfiguration>) =
        configs.map { usage(it.audioAttributes.usage) }.sorted().joinToString(", ")

    private fun usage(u: Int) = when (u) {
        AudioAttributes.USAGE_MEDIA, AudioAttributes.USAGE_UNKNOWN -> "music or video"
        AudioAttributes.USAGE_GAME -> "game"
        AudioAttributes.USAGE_ALARM -> "alarm"
        AudioAttributes.USAGE_VOICE_COMMUNICATION, AudioAttributes.USAGE_VOICE_COMMUNICATION_SIGNALLING -> "call"
        AudioAttributes.USAGE_ASSISTANT -> "assistant"
        AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE -> "sat-nav voice"
        AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY -> "screen reader"
        AudioAttributes.USAGE_ASSISTANCE_SONIFICATION -> "touch sound"
        AudioAttributes.USAGE_NOTIFICATION, AudioAttributes.USAGE_NOTIFICATION_RINGTONE, AudioAttributes.USAGE_NOTIFICATION_EVENT -> "notification"
        else -> "other ($u)"
    }

    /** One line: where the sound goes, how loud, and which effects this phone has. */
    fun state(app: Context): String {
        val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val out = mutableListOf("goes to ${attempt { route(am) } ?: "unknown"}")
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        out += "phone volume ${am.getStreamVolume(AudioManager.STREAM_MUSIC)}/$max"
        if (Build.VERSION.SDK_INT >= 32) {
            attempt { if (am.spatializer.isEnabled) "on" else "off" }?.let { out += "spatial sound $it" }
        }
        attempt { AudioEffect.queryEffects()?.map { it.name }?.distinct()?.joinToString(", ") }?.let { out += "effects this phone has: $it" }
        val set = listOf(Settings.System.CONTENT_URI, Settings.Global.CONTENT_URI).flatMap { attempt { effectSettings(app, it) } ?: emptyList() }
        out += "effect settings: ${set.ifEmpty { listOf("none readable") }.joinToString(", ")}"
        return out.joinToString("; ")
    }

    private fun route(am: AudioManager): String {
        val music = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build()
        val to = if (Build.VERSION.SDK_INT >= 33) am.getAudioDevicesForAttributes(music) else am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
        val names = to.map { "${kind(it.type)} ${it.productName}" }.distinct().joinToString(" + ")
        return if (Build.VERSION.SDK_INT >= 33) names else "one of: $names"
    }

    private fun kind(t: Int) = when (t) {
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "phone speaker"
        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "earpiece"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "Bluetooth"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth call"
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET -> "wired headphones"
        AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE -> "USB"
        else -> "device type $t"
    }

    private fun effectSettings(app: Context, from: Uri): List<String> {
        val found = mutableListOf<String>()
        app.contentResolver.query(from, arrayOf("name", "value"), null, null, null)?.use { c ->
            while (c.moveToNext() && found.size < 20) {
                val name = c.getString(0) ?: continue
                if (effectSetting.containsMatchIn(name)) found += "$name=${(c.getString(1) ?: "").take(40)}"
            }
        }
        return found
    }

    private fun <T> attempt(run: () -> T): T? = try {
        run()
    } catch (_: Exception) {
        null
    }
}
