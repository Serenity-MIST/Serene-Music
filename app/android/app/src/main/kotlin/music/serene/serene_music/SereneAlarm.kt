package music.serene.serene_music

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/** Stores one wake-up alarm and registers it with AlarmManager.setAlarmClock. */
object SereneAlarm {
    private const val PREFS = "serene_alarm"
    private const val KEY_AT = "at_ms"
    private const val KEY_LABEL = "label"
    private const val REQUEST_CODE = 7301

    fun canScheduleExact(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return am.canScheduleExactAlarms()
    }

    private fun firePending(context: Context): PendingIntent =
        PendingIntent.getBroadcast(
            context, REQUEST_CODE,
            Intent(context, AlarmReceiver::class.java).setAction(AlarmReceiver.ACTION_FIRE),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    private fun showPending(context: Context): PendingIntent =
        PendingIntent.getActivity(
            context, REQUEST_CODE,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    /** Registers the alarm with the system without touching storage. */
    private fun register(context: Context, atMs: Long) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.setAlarmClock(AlarmManager.AlarmClockInfo(atMs, showPending(context)), firePending(context))
    }

    fun schedule(context: Context, atMs: Long, label: String) {
        register(context, atMs)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putLong(KEY_AT, atMs).putString(KEY_LABEL, label).apply()
    }

    fun cancel(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(firePending(context))
        clear(context)
    }

    fun clear(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply()
    }

    fun next(context: Context): Pair<Long, String>? {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.contains(KEY_AT)) return null
        return prefs.getLong(KEY_AT, 0L) to (prefs.getString(KEY_LABEL, null) ?: "Serene alarm")
    }

    /** Called after boot or app update: re-registers a stored alarm that is still in the future. */
    fun reschedule(context: Context) {
        val stored = next(context) ?: return
        if (stored.first > System.currentTimeMillis() && canScheduleExact(context)) {
            register(context, stored.first)
        } else {
            clear(context)
        }
    }
}
