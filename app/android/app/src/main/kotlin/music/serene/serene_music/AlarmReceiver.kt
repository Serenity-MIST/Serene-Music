package music.serene.serene_music

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

class AlarmReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_FIRE = "music.serene.alarm.FIRE"
        const val ACTION_STOP = "music.serene.alarm.STOP"
        const val CHANNEL_ID = "music.serene.alarm"
        const val NOTIFICATION_ID = 7302
        const val EXTRA_ALARM = "serene_alarm"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (intent.action == ACTION_STOP) {
            nm.cancel(NOTIFICATION_ID)
            return
        }
        val label = SereneAlarm.next(context)?.second ?: "Serene alarm"
        SereneAlarm.clear(context)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "Wake-up alarm", NotificationManager.IMPORTANCE_HIGH)
            channel.description = "Wake-up alarm for Serene"
            nm.createNotificationChannel(channel)
        }

        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(
            context, 1,
            Intent(context, MainActivity::class.java)
                .putExtra(EXTRA_ALARM, true)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            flags,
        )
        val stop = PendingIntent.getBroadcast(
            context, 2,
            Intent(context, AlarmReceiver::class.java).setAction(ACTION_STOP),
            flags,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(label)
            .setContentText("Good morning")
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(open)
            .setFullScreenIntent(open, true)
            .addAction(0, "Stop", stop)
            .setAutoCancel(true)
            .build()
        try {
            nm.notify(NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // Notification permission denied; nothing more we can do.
        }
        // Open the app straight away as well. When the app is already on
        // screen Android shows the full-screen intent only as a banner, so
        // without this the music would never start. Alarm-clock broadcasts
        // may start activities; if this one may not, the notification remains.
        try {
            context.startActivity(
                Intent(context, MainActivity::class.java)
                    .putExtra(EXTRA_ALARM, true)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            )
        } catch (_: Exception) {
            // Background start refused: the full-screen notification opens it.
        }
    }
}
