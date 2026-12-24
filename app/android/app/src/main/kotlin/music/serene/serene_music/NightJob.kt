package music.serene.serene_music

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar

/**
 * Serene's night work (save tomorrow's songs, repair playlists). Android calls
 * this every few hours while the phone charges on Wi-Fi; it does the work once
 * a night. It starts Serene without a screen, the same way a car's play button
 * does, and asks Dart to do the work.
 */
class NightJob : JobService() {
    companion object {
        private const val JOB_ID = 7320
        private const val PREFS = "serene_night"
        private const val HOUR = 60L * 60 * 1000
        private const val START_LIMIT = 2L * 60 * 1000
        private val main = Handler(Looper.getMainLooper())
        private var current: NightJob? = null

        fun schedule(c: Context, on: Boolean) {
            val js = c.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
            if (!on) {
                js.cancel(JOB_ID)
                return
            }
            // Scheduling again would start its clock again, so it might never run.
            if (js.allPendingJobs.any { it.id == JOB_ID }) return
            js.schedule(
                JobInfo.Builder(JOB_ID, ComponentName(c, NightJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
                    .setRequiresCharging(true)
                    .setPeriodic(2 * HOUR)
                    .setPersisted(true)
                    .build()
            )
        }

        /** Dart is up and can take work. */
        fun dartReady() {
            current?.ask()
        }

        /** Dart took the work: it may now take as long as Android allows. */
        fun dartWorking() {
            current?.let { main.removeCallbacks(it.giveUp) }
        }
    }

    private var params: JobParameters? = null
    private var asked = false
    private val giveUp = Runnable { end() }

    override fun onStartJob(p: JobParameters): Boolean {
        val hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val since = System.currentTimeMillis() - prefs.getLong("last", 0L)
        if (hour in 7..21 || since in 0 until 16 * HOUR) return false
        params = p
        current = this
        return try {
            val engine = AudioServicePlugin.getFlutterEngine(applicationContext)
            NativeBridge.attach(this, engine)
            main.postDelayed(giveUp, START_LIMIT)
            ask() // already open; otherwise Dart says when it is ready
            true
        } catch (_: Exception) {
            current = null
            false
        }
    }

    private fun ask() {
        if (asked || params == null) return
        asked = true
        NativeBridge.toDart("runNightly", null, object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (result == true) {
                    applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                        .putLong("last", System.currentTimeMillis()).apply()
                }
                end()
            }

            override fun error(code: String, message: String?, details: Any?) = end()

            // Dart is still starting: it calls dartReady when it can take this.
            override fun notImplemented() {
                asked = false
            }
        })
    }

    private fun end() {
        main.removeCallbacks(giveUp)
        val p = params ?: return
        params = null
        if (current === this) current = null
        jobFinished(p, false)
    }

    /** The charger or the Wi-Fi went away: tell Dart and let go. The next night tries again. */
    override fun onStopJob(p: JobParameters): Boolean {
        main.removeCallbacks(giveUp)
        params = null
        if (current === this) current = null
        NativeBridge.toDart("stopNightly", null, null)
        return false
    }
}
