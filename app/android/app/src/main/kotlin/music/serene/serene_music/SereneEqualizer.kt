package music.serene.serene_music

import android.content.Context
import android.media.AudioManager
import android.media.audiofx.Equalizer

/** Android's equaliser on the audio session that Serene's player is told to use. */
object SereneEqualizer {
    private var session = 0
    private var eq: Equalizer? = null

    /** The one session id of this run, or 0 when Android has none to give. */
    fun session(c: Context): Int {
        if (session == 0) {
            val id = (c.getSystemService(Context.AUDIO_SERVICE) as AudioManager).generateAudioSessionId()
            if (id > 0) session = id
        }
        return session
    }

    private fun open(c: Context): Equalizer? {
        eq?.let { return it }
        val id = session(c)
        if (id == 0) return null
        return try {
            Equalizer(0, id).also { eq = it }
        } catch (_: Throwable) {
            null // this phone has no equaliser
        }
    }

    fun info(c: Context): Map<String, Any>? {
        val inUse = eq != null
        val e = open(c) ?: return null
        return try {
            val range = e.bandLevelRange
            mapOf(
                "bandsHz" to (0 until e.numberOfBands).map { e.getCenterFreq(it.toShort()) / 1000 },
                "minDb" to range[0] / 100.0,
                "maxDb" to range[1] / 100.0,
            )
        } catch (_: Exception) {
            null
        } finally {
            if (!inUse) apply(c, false, emptyList()) // only asked what it offers
        }
    }

    /** [gains] in dB, one per band. False when it could not be set. */
    fun apply(c: Context, enabled: Boolean, gains: List<Double>): Boolean {
        if (!enabled) {
            eq?.release()
            eq = null
            return true
        }
        val e = open(c) ?: return false
        return try {
            val range = e.bandLevelRange
            for (i in 0 until e.numberOfBands) {
                val level = ((gains.getOrNull(i) ?: 0.0) * 100).toInt().coerceIn(range[0].toInt(), range[1].toInt())
                e.setBandLevel(i.toShort(), level.toShort())
            }
            e.enabled = true
            true
        } catch (_: Exception) {
            eq?.release()
            eq = null // another app took it: a fresh one next time
            false
        }
    }
}
