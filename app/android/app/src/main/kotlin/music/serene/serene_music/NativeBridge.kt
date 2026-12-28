package music.serene.serene_music

import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.database.ContentObserver
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * The channel for everything that must also work with no screen (a car or the
 * night job started Serene). It hangs off the engine that plays music, not off
 * SereneActivity. Only voice typing needs the screen.
 */
object NativeBridge {
    private const val CHANNEL = "music.serene/native"
    private val main = Handler(Looper.getMainLooper())
    private var engine: WeakReference<FlutterEngine>? = null
    private var channel: MethodChannel? = null

    /** The open screen, for voice typing. */
    var screen: WeakReference<SereneActivity>? = null

    /** Safe to call again for the same engine. Main thread only. */
    fun attach(context: Context, to: FlutterEngine) {
        if (engine?.get() === to && channel != null) return
        val app = context.applicationContext
        engine = WeakReference(to)
        PhoneLog.watch(context, to)
        channel = MethodChannel(to.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler { call, result -> onCall(app, call, result) }
        }
        watchVolume(app)
        SoundLog.watch(app, main)
    }

    private var watchingVolume = false
    private var lastVolume = -1

    /** The volume keys: Dart tells the person's other devices. */
    private fun watchVolume(app: Context) {
        if (watchingVolume) return
        watchingVolume = true
        val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        lastVolume = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        app.contentResolver.registerContentObserver(Settings.System.CONTENT_URI, true, object : ContentObserver(main) {
            override fun onChange(selfChange: Boolean) {
                val now = am.getStreamVolume(AudioManager.STREAM_MUSIC)
                if (now == lastVolume) return
                lastVolume = now
                channel?.invokeMethod("mediaVolumeChanged", null)
            }
        })
    }

    /** The engine that plays music, if it runs. */
    fun attachToRunning(context: Context) {
        val e = FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId()) ?: return
        attach(context, e)
    }

    fun toDart(method: String, args: Any?, result: MethodChannel.Result?) {
        val c = channel
        if (c == null) result?.notImplemented() else c.invokeMethod(method, args, result)
    }

    /** Tells Dart that Stop was tapped on the alarm (alarm.dart listens on this channel). */
    fun alarmStop() {
        val e = FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId()) ?: return
        MethodChannel(e.dartExecutor.binaryMessenger, "music.serene/alarm").invokeMethod("alarmStop", null)
    }

    /** Runs slow work off the main thread and answers on it (a Result must be used there). */
    fun background(result: MethodChannel.Result, work: () -> Any?) {
        Thread {
            try {
                val v = work()
                main.post { result.success(v) }
            } catch (e: Exception) {
                // Only the kind of error: a message could hold a path or a link.
                main.post { result.error("failed", e.javaClass.simpleName, null) }
            }
        }.start()
    }

    private fun onCall(app: Context, call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "updateShow" -> result.success(UpdateDownloadService.show(app, call.argument<Int>("percent") ?: 0))
                "updateStop" -> {
                    UpdateDownloadService.stop(app)
                    result.success(null)
                }
                "updateCanQuietly" -> result.success(UpdateInstaller.canQuietly(app))
                "updateNow" -> background(result) { UpdateInstaller.now(app, call.argument<String>("path"), true) }
                "updateLater" -> background(result) { UpdateInstaller.later(app, call.argument<String>("path")) }
                "updateNever" -> {
                    UpdateInstaller.never(app)
                    result.success(null)
                }
                "songSavingShow" -> result.success(SongDownloadService.show(app, call.argument<Int>("left") ?: 0))
                "songSavingStop" -> {
                    SongDownloadService.stop(app)
                    result.success(null)
                }
                "appIcon" -> result.success(AppIcon.current(app))
                "setAppIcon" -> background(result) {
                    AppIcon.set(app, call.argument<String>("id") ?: "")
                    null
                }
                "canPinShortcut" -> result.success(AppIcon.canPin(app))
                "pinShortcut" -> background(result) {
                    AppIcon.pin(
                        app, call.argument<String>("id")!!, call.argument<String>("label")!!, call.argument<ByteArray>("picture")!!,
                    )
                }
                "aiDeviceKey" -> background(result) { DeviceKey.get(app) }
                "speak" -> Speaker.speak(app, call.argument<String>("text") ?: "", result)
                "stopSpeaking" -> {
                    Speaker.stop()
                    result.success(null)
                }
                "listenOnce" -> {
                    val s = screen?.get()
                    if (s == null) result.success(null) else s.listenOnce(result)
                }
                "eqSession" -> result.success(SereneEqualizer.session(app))
                "eqInfo" -> result.success(SereneEqualizer.info(app))
                "eqApply" -> result.success(
                    SereneEqualizer.apply(app, call.argument<Boolean>("enabled") ?: false, call.argument<List<Double>>("gains") ?: emptyList())
                )
                "mediaVolume" -> {
                    val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                    result.success(am.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max)
                }
                "soundState" -> background(result) { SoundLog.state(app) }
                "setMediaVolume" -> {
                    val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val v = (call.argument<Double>("volume") ?: 0.0).coerceIn(0.0, 1.0)
                    am.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(v * max).toInt(), 0)
                    result.success(null)
                }
                "nightSchedule" -> {
                    NightJob.schedule(app, call.argument<Boolean>("on") ?: false)
                    result.success(null)
                }
                "alarmRing" -> {
                    AlarmReceiver.show(app, "Serene alarm", System.currentTimeMillis(), loud = true)
                    result.success(null)
                }
                "alarmHide" -> {
                    AlarmReceiver.hide(app)
                    result.success(null)
                }
                "nightReady" -> {
                    result.success(null)
                    NightJob.dartReady()
                }
                "nightWorking" -> {
                    NightJob.dartWorking()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("failed", e.javaClass.simpleName, null)
        }
    }
}

/**
 * Dart pokes this (through the home_widget plugin, which can reach any receiver
 * of the app) when the channel has no Android side yet: a start with no screen.
 */
class NativeBridgeStarter : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == AppWidgetManager.ACTION_APPWIDGET_UPDATE) NativeBridge.attachToRunning(context)
    }
}
