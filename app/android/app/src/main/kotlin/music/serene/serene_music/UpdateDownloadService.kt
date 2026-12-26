package music.serene.serene_music

import android.app.DownloadManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Keeps the app's own update coming while Serene is hidden: Android cuts a
 * hidden app's network after about 5 seconds unless it has a foreground
 * service. Dart downloads the file; this only shows how far it is.
 */
class UpdateDownloadService : Service() {
    companion object {
        private const val CHANNEL_ID = "music.serene.update"
        private const val NOTIFICATION_ID = 7311
        private const val EXTRA_PERCENT = "percent"
        private const val OLD_PREFS = "serene_update_download"
        private var running = false
        private var stopAsked = false

        /** Starts it, or only changes the number. False when Android refused (the app is hidden). */
        fun show(c: Context, percent: Int): Boolean {
            if (running) {
                (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(NOTIFICATION_ID, notification(c, percent))
                return true
            }
            forgetOld(c)
            stopAsked = false
            val i = Intent(c, UpdateDownloadService::class.java).putExtra(EXTRA_PERCENT, percent)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) c.startForegroundService(i) else c.startService(i)
                true
            } catch (_: Exception) {
                false // Android 12+: not allowed from the background
            }
        }

        fun stop(c: Context) {
            // Asked for but not up yet: it must come to the foreground first (or Android
            // reports a fault), then it sees this and stops itself.
            stopAsked = true
            if (running) c.stopService(Intent(c, UpdateDownloadService::class.java))
            running = false
        }

        /** Up to 1.1.2-beta.3 Android's DownloadManager did this: drop one it still holds. */
        private fun forgetOld(c: Context) {
            try {
                val prefs = c.getSharedPreferences(OLD_PREFS, Context.MODE_PRIVATE)
                val id = prefs.getLong("id", -1L)
                if (id < 0) return
                (c.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager).remove(id)
                prefs.edit().clear().apply()
            } catch (_: Exception) {
            }
        }

        private fun notification(c: Context, percent: Int): Notification {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(CHANNEL_ID, "Serene update", NotificationManager.IMPORTANCE_LOW)
                channel.setShowBadge(false)
                (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(channel)
            }
            return NotificationCompat.Builder(c, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Downloading the Serene update: $percent%")
                .setContentIntent(WidgetKit.openApp(c))
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = notification(this, intent?.getIntExtra(EXTRA_PERCENT, 0) ?: 0)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, n)
            }
            running = true
            if (stopAsked) stopSelf()
        } catch (_: Exception) {
            stopSelf() // refused, or the day's 6 hours are used up
        }
        return START_NOT_STICKY
    }

    // Android 14, then Android 15 and newer (6 hours a day): stop, or Android crashes the app.
    override fun onTimeout(startId: Int) = end()

    override fun onTimeout(startId: Int, fgsType: Int) = end()

    private fun end() {
        running = false
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }
}
