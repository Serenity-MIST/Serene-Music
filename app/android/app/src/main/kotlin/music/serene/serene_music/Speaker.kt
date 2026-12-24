package music.serene.serene_music

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.MethodChannel

/** Speaks one line at a time with the phone's own voice. Answers true when it was all said. */
object Speaker {
    private val main = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var ready = false
    private var waiting: String? = null
    private var pending: MethodChannel.Result? = null
    private var count = 0

    fun speak(c: Context, text: String, result: MethodChannel.Result) {
        finish(false) // a new line replaces the old one
        if (text.isBlank()) {
            result.success(false)
            return
        }
        pending = result
        if (ready) {
            say(text)
            return
        }
        waiting = text
        if (tts != null) return // still starting
        tts = TextToSpeech(c) { status -> main.post { onReady(status == TextToSpeech.SUCCESS) } }
    }

    fun stop() {
        waiting = null
        tts?.stop()
        finish(false)
    }

    private fun onReady(ok: Boolean) {
        ready = ok
        if (!ok) {
            tts?.shutdown()
            tts = null // tried again next time
            waiting = null
            finish(false)
            return
        }
        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}
            override fun onDone(id: String?) = done(id, true)

            @Deprecated("Deprecated in Java")
            override fun onError(id: String?) = done(id, false)
            override fun onStop(id: String?, interrupted: Boolean) = done(id, false)
        })
        waiting?.let { say(it) }
        waiting = null
    }

    private fun say(text: String) {
        count++
        val r = tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "$count")
        if (r != TextToSpeech.SUCCESS) finish(false)
    }

    // The callbacks come on another thread.
    private fun done(id: String?, ok: Boolean) {
        main.post { if (id == "$count") finish(ok) }
    }

    private fun finish(ok: Boolean) {
        val r = pending
        pending = null
        r?.success(ok)
    }
}
