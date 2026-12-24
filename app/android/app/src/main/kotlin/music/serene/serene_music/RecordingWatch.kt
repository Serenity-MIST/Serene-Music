package music.serene.serene_music

import android.content.Context
import android.media.AudioManager
import android.media.AudioRecordingConfiguration
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/// Tells Dart when another app records (a voice note). Android sends this to
/// any app without a permission; it does not say which app it is. Serene never
/// records, so every recording is another app's.
object RecordingWatch {
    // Not a person recording: "Hey Google" listening, casting the phone's own sound.
    private val ignored = setOf(
        1999, // HOTWORD (hidden)
        16, // Not in Android's list: a phone feature opens it for 0.3 s each time music starts (Samsung, 24 Dec log).
        MediaRecorder.AudioSource.REMOTE_SUBMIX,
    )
    private var active = false

    fun start(context: Context) {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val handler = Handler(Looper.getMainLooper())
        try {
            am.registerAudioRecordingCallback(object : AudioManager.AudioRecordingCallback() {
                override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>?) {
                    onChange(configs ?: emptyList())
                }
            }, handler)
        } catch (_: Exception) {
            // Without it Serene plays on as before.
        }
    }

    private fun onChange(configs: List<AudioRecordingConfiguration>) {
        val sources = configs
            .filter { Build.VERSION.SDK_INT < 29 || !it.isClientSilenced }
            .map { it.clientAudioSource }
            .filter { it !in ignored }
        val now = sources.isNotEmpty()
        if (now == active) return
        active = now
        // The engine that plays music (the screen may be closed); none = not playing.
        val engine = FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId()) ?: return
        MethodChannel(engine.dartExecutor.binaryMessenger, "music.serene/recording")
            .invokeMethod("recording", mapOf("active" to now, "sources" to sources.joinToString()))
    }
}
