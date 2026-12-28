package music.serene.serene_music

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.media.AudioManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import java.io.File

/**
 * Installs Serene's own update without Android's install screen, which Android 12
 * and newer allow an app to do for itself. Either now ("Restart to update"), or
 * later by [UpdateJob], once Serene is hidden and nothing plays.
 */
object UpdateInstaller {
    private const val PREFS = "serene_update_install"
    private const val JOB_ID = 7321
    private const val MINUTE = 60_000L
    private const val CHANNEL_ID = "music.serene.updated"
    private const val NOTIFICATION_ID = 7312
    const val RESULT = "music.serene.UPDATE_RESULT"

    /** Serene's screen is showing (SereneActivity). */
    @Volatile
    var visible = false

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun jobs(c: Context) = c.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler

    fun canQuietly(c: Context) = Build.VERSION.SDK_INT >= 31 && c.packageManager.canRequestPackageInstalls()

    /** Only a file Dart downloaded and checked, in cache/updates. */
    private fun allowed(c: Context, path: String?): File? {
        if (path.isNullOrEmpty()) return null
        val folder = File(c.cacheDir, "updates").canonicalFile
        val file = File(path).canonicalFile
        return if (file.isFile && file.parentFile == folder) file else null
    }

    /** Installs [path]. Android ends Serene as it does so. Call off the main thread. */
    fun now(c: Context, path: String?, asked: Boolean): Boolean {
        val file = allowed(c, path) ?: return false
        if (!canQuietly(c)) return false
        jobs(c).cancel(JOB_ID)
        prefs(c).edit().putString("path", file.path).putBoolean("asked", asked).commit()
        val installer = c.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(c.packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { s ->
                s.openWrite("serene", 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out, 1 shl 16) }
                    s.fsync(out)
                }
                val answer = Intent(c, UpdateReceiver::class.java).setAction(RESULT)
                // Android writes its answer into the intent, so it has to be changeable.
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                PhoneLog.line("installing the update${if (asked) "" else " while Serene is not used"}")
                s.commit(PendingIntent.getBroadcast(c, 0, answer, flags).intentSender)
            }
        } catch (e: Exception) {
            try {
                installer.abandonSession(id)
            } catch (_: Exception) {
            }
            throw e
        }
        return true
    }

    /** Installs [path] when Serene has been hidden and quiet; [wait] minutes from now at the earliest. */
    fun later(c: Context, path: String?, wait: Long = 10): Boolean {
        val file = allowed(c, path) ?: return false
        if (!canQuietly(c)) return false
        prefs(c).edit().putString("path", file.path).commit()
        jobs(c).schedule(
            JobInfo.Builder(JOB_ID, ComponentName(c, UpdateJob::class.java))
                .setMinimumLatency(wait * MINUTE)
                .setPersisted(true)
                .build()
        )
        return true
    }

    fun never(c: Context) = jobs(c).cancel(JOB_ID)

    /** The job's turn: install, or look again in half an hour. */
    fun tryLater(c: Context) {
        val path = prefs(c).getString("path", null)
        val music = (c.getSystemService(Context.AUDIO_SERVICE) as AudioManager).isMusicActive
        if (visible || music || SongDownloadService.isRunning) later(c, path, 30) else now(c, path, false)
    }

    fun onResult(c: Context, i: Intent) {
        val status = i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_SUCCESS) return
        val ask = prefs(c).getBoolean("asked", false) && visible
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            // This phone wants the person to agree after all.
            PhoneLog.line("Android asks before it installs the update")
            @Suppress("DEPRECATION")
            val confirm = i.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            if (ask && confirm != null) {
                c.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } else {
                try {
                    c.packageManager.packageInstaller.abandonSession(i.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1))
                } catch (_: Exception) {
                }
            }
            return
        }
        PhoneLog.line("the update was not installed: status $status ${i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: ""}")
        // The usual install screen says more than Serene could.
        if (ask && status != PackageInstaller.STATUS_FAILURE_ABORTED) allowed(c, prefs(c).getString("path", null))?.let { showInstaller(c, it) }
    }

    private fun showInstaller(c: Context, file: File) {
        try {
            c.startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(FileProvider.getUriForFile(c, "${c.packageName}.updates", file), "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (_: Exception) {
        }
    }

    /** The new version is in. Android doesn't let it open by itself, so after "Restart to update" a notification does. */
    fun replaced(c: Context) {
        val asked = prefs(c).getBoolean("asked", false)
        prefs(c).edit().clear().apply()
        File(c.cacheDir, "updates").listFiles()?.forEach { it.delete() }
        if (!asked) return
        val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL_ID, "Serene was updated", NotificationManager.IMPORTANCE_HIGH))
        }
        val n: Notification = NotificationCompat.Builder(c, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Serene is updated")
            .setContentText("Tap to open it again")
            .setContentIntent(WidgetKit.openApp(c))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .build()
        try {
            nm.notify(NOTIFICATION_ID, n)
        } catch (_: Exception) {
        }
    }
}

/** Android's answer to an install. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == UpdateInstaller.RESULT) UpdateInstaller.onResult(context.applicationContext, intent)
    }
}

/** Installs an update that is ready, once Serene isn't being used. */
class UpdateJob : JobService() {
    override fun onStartJob(p: JobParameters): Boolean {
        Thread {
            try {
                UpdateInstaller.tryLater(applicationContext)
            } catch (e: Exception) {
                PhoneLog.line("the update could not be installed later: ${e.javaClass.simpleName}")
            }
            jobFinished(p, false)
        }.start()
        return true
    }

    override fun onStopJob(p: JobParameters) = false
}
