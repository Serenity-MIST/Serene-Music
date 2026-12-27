package music.serene.serene_music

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
 * Android cuts a hidden app's network after about 5 seconds unless it has a
 * foreground service. Dart starts this while songs are being saved, so they
 * keep coming when Serene is hidden and nothing plays.
 */
class SongDownloadService : Service() {
    companion object {
        private const val CHANNEL_ID = "music.serene.saving"
        private const val NOTIFICATION_ID = 7310
        private const val EXTRA_LEFT = "left"
        private var running = false
        val isRunning get() = running
        private var stopAsked = false

        /** Starts it, or only changes the number. False when Android refused (the app is hidden). */
        fun show(c: Context, left: Int): Boolean {
            if (left <= 0) {
                stop(c)
                return true
            }
            if (running) {
                (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(NOTIFICATION_ID, notification(c, left))
                return true
            }
            stopAsked = false
            val i = Intent(c, SongDownloadService::class.java).putExtra(EXTRA_LEFT, left)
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
            if (running) c.stopService(Intent(c, SongDownloadService::class.java))
            running = false // the next song must start it again, not only change the number
        }

        private fun notification(c: Context, left: Int): Notification {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(CHANNEL_ID, "Saving songs", NotificationManager.IMPORTANCE_LOW)
                channel.setShowBadge(false)
                (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(channel)
            }
            return NotificationCompat.Builder(c, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Saving songs: $left left")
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
        val n = notification(this, intent?.getIntExtra(EXTRA_LEFT, 1) ?: 1)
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
