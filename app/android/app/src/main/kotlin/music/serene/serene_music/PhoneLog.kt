package music.serene.serene_music

import android.app.Activity
import android.app.Application
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.Configuration
import android.os.Bundle
import android.os.Process
import io.flutter.embedding.engine.FlutterEngine
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * What only Android's side can see, in `logs/phone-log.txt`: the process starting, the screen
 * and the Dart side coming and going (Dart can't log its own end), and crashes in Kotlin code.
 * Each line is on disk before the call returns, so nothing is lost when the app dies next.
 * "Share logs" puts it between the app's own lines.
 */
object PhoneLog {
    private const val NAME = "phone-log.txt"
    private const val MAX = 1024 * 1024L
    private var file: File? = null
    private var day = ""

    fun start(app: Application) {
        file = File(File(app.getExternalFilesDir(null) ?: app.filesDir, "logs"), NAME)
        line("process ${Process.myPid()} started")
        val before = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, e ->
            line("crash in Android code on thread ${thread.name}\n${e.stackTraceToString().take(8000)}", "phone-error")
            before?.uncaughtException(thread, e)
        }
        app.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityCreated(a: Activity, state: Bundle?) =
                line("screen ${a.javaClass.simpleName} opened${if (state != null) " (Android had closed it)" else ""}")
            override fun onActivityDestroyed(a: Activity) =
                line("screen ${a.javaClass.simpleName} closed ${if (a.isFinishing) "for good" else "by Android"}")
            override fun onActivityStarted(a: Activity) = Unit
            override fun onActivityResumed(a: Activity) = Unit
            override fun onActivityPaused(a: Activity) = Unit
            override fun onActivityStopped(a: Activity) = Unit
            override fun onActivitySaveInstanceState(a: Activity, out: Bundle) = Unit
        })
        app.registerComponentCallbacks(object : ComponentCallbacks2 {
            override fun onTrimMemory(level: Int) {
                @Suppress("DEPRECATION")
                if (level != ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) line("Android asks for memory back (level $level)")
            }
            override fun onConfigurationChanged(c: Configuration) = Unit
            @Deprecated("Deprecated in Java")
            override fun onLowMemory() = Unit
        })
    }

    /** Says when the Dart side ends while the process may live on. */
    fun watch(context: Context, engine: FlutterEngine) {
        val by = context.javaClass.simpleName
        val id = Integer.toHexString(System.identityHashCode(engine))
        line("Dart side $id in use by $by, process ${Process.myPid()}")
        engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
            override fun onPreEngineRestart() = line("Dart side $id restarts")
            override fun onEngineWillDestroy() = line("Dart side $id is closed, process ${Process.myPid()} goes on")
        })
    }

    @Synchronized
    fun line(text: String, tag: String = "phone") {
        try {
            val f = file ?: return
            val now = Date()
            val today = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(now)
            val time = SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(now)
            f.parentFile?.mkdirs()
            if (f.length() > MAX) {
                val old = File(f.path + ".1")
                old.delete()
                f.renameTo(old)
                day = ""
            }
            val first = if (today == day) "" else "$time [day] $today\n"
            f.appendText("$first$time [$tag] ${text.trimEnd().replace("\n", "\n    ")}\n")
            day = today
        } catch (_: Exception) {
            // The log is an extra.
        }
    }
}
