package music.serene.serene_music

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat

class AlarmReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_FIRE = "music.serene.alarm.FIRE"
        const val ACTION_STOP = "music.serene.alarm.STOP"
        const val CHANNEL_ID = "music.serene.alarm"
        const val NOTIFICATION_ID = 7302
        const val EXTRA_ALARM = "serene_alarm"

        /** When this alarm rang: the same alarm opened twice starts the music once. */
        const val EXTRA_AT = "serene_alarm_at"
        private const val LOUD_CHANNEL_ID = "music.serene.alarm.sound"

        private fun openIntent(context: Context, rangAt: Long) =
            Intent(context, SereneActivity::class.java)
                .putExtra(EXTRA_ALARM, true)
                .putExtra(EXTRA_AT, rangAt)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

        /**
         * Shows the alarm. [loud]: with the phone's own alarm sound, over and over until it
         * is stopped or opened, for when Serene can't play anything itself.
         */
        fun show(context: Context, label: String, rangAt: Long, loud: Boolean) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            val id = if (loud) LOUD_CHANNEL_ID else CHANNEL_ID
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val name = if (loud) "Wake-up alarm, phone's own sound" else "Wake-up alarm"
                val channel = NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH)
                channel.description = if (loud) "Rings when Serene can't play the alarm's music" else "Wake-up alarm for Serene"
                if (loud) {
                    channel.setSound(sound, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
                }
                nm.createNotificationChannel(channel)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val open = PendingIntent.getActivity(context, 1, openIntent(context, rangAt), flags)
            val stop = PendingIntent.getBroadcast(
                context, 2,
                Intent(context, AlarmReceiver::class.java).setAction(ACTION_STOP),
                flags,
            )
            val b = NotificationCompat.Builder(context, id)
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle(label)
                .setContentText(if (loud) "Serene can't play your music right now" else "Good morning")
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setContentIntent(open)
                .addAction(0, "Stop", stop)
                .setAutoCancel(true)
            if (loud) b.setSound(sound, AudioManager.STREAM_ALARM) else b.setFullScreenIntent(open, true)
            val notification = b.build()
            if (loud) notification.flags = notification.flags or Notification.FLAG_INSISTENT
            try {
                nm.cancel(NOTIFICATION_ID)
                nm.notify(NOTIFICATION_ID, notification)
            } catch (_: SecurityException) {
                // Notification permission denied; nothing more we can do.
            }
        }

        fun hide(context: Context) =
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(NOTIFICATION_ID)
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_STOP) {
            hide(context)
            // Stop means stop: also the music, or the start of it.
            SereneActivity.alarmWaiting = false
            NativeBridge.alarmStop()
            return
        }
        val label = SereneAlarm.next(context)?.second ?: "Serene alarm"
        val rangAt = System.currentTimeMillis()
        SereneAlarm.advance(context)

        // Not unlocked since the phone restarted: Android keeps Serene's music shut away.
        if (!SereneAlarm.unlocked(context)) {
            show(context, label, rangAt, loud = true)
            return
        }
        show(context, label, rangAt, loud = false)
        // Open the app straight away as well. When the app is already on
        // screen Android shows the full-screen intent only as a banner, so
        // without this the music would never start. Alarm-clock broadcasts
        // may start activities; if this one may not, the notification remains.
        try {
            context.startActivity(openIntent(context, rangAt))
        } catch (_: Exception) {
            // Background start refused: the full-screen notification opens it.
        }
    }
}
