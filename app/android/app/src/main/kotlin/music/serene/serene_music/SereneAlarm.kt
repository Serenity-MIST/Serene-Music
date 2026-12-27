package music.serene.serene_music

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.UserManager
import java.util.Calendar

/**
 * Stores one wake-up alarm and registers it with AlarmManager.setAlarmClock. An alarm with
 * [KEY_DAYS] rings again on the next of those days without the app being opened.
 */
object SereneAlarm {
    private const val PREFS = "serene_alarm"
    private const val KEY_AT = "at_ms"
    private const val KEY_LABEL = "label"
    private const val KEY_MINUTES = "minutes"

    /** "1,3,5": 1 = Monday ... 7 = Sunday. Empty: rings once. */
    private const val KEY_DAYS = "days"
    private const val REQUEST_CODE = 7301

    /** Readable before the phone is unlocked after a restart, so the alarm still rings then. */
    private fun prefs(context: Context): SharedPreferences {
        val safe = context.createDeviceProtectedStorageContext()
        if (unlocked(context) && !safe.getSharedPreferences(PREFS, Context.MODE_PRIVATE).contains(KEY_AT)) {
            // Alarms set before 1.1.2.
            safe.moveSharedPreferencesFrom(context, PREFS)
        }
        return safe.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    }

    fun unlocked(context: Context): Boolean =
        (context.getSystemService(Context.USER_SERVICE) as? UserManager)?.isUserUnlocked ?: true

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
            Intent(context, SereneActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    /** Registers the alarm with the system without touching storage. */
    private fun register(context: Context, atMs: Long) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.setAlarmClock(AlarmManager.AlarmClockInfo(atMs, showPending(context)), firePending(context))
    }

    fun schedule(context: Context, atMs: Long, label: String, minutes: Int? = null, days: List<Int> = emptyList()) {
        register(context, atMs)
        prefs(context).edit()
            .putLong(KEY_AT, atMs)
            .putString(KEY_LABEL, label)
            .putInt(KEY_MINUTES, minutes ?: -1)
            .putString(KEY_DAYS, days.joinToString(","))
            .apply()
    }

    fun cancel(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(firePending(context))
        clear(context)
    }

    private fun clear(context: Context) {
        prefs(context).edit().clear().apply()
    }

    fun next(context: Context): Pair<Long, String>? {
        val prefs = prefs(context)
        if (!prefs.contains(KEY_AT)) return null
        return prefs.getLong(KEY_AT, 0L) to (prefs.getString(KEY_LABEL, null) ?: "Serene alarm")
    }

    /** The alarm just rang, or its time passed: set the next chosen day, or forget it. */
    fun advance(context: Context) {
        val prefs = prefs(context)
        val minutes = prefs.getInt(KEY_MINUTES, -1)
        val days = (prefs.getString(KEY_DAYS, null) ?: "").split(',').mapNotNull { it.toIntOrNull() }.toSet()
        val at = nextRing(System.currentTimeMillis(), minutes, days)
        if (at == null || !canScheduleExact(context)) {
            clear(context)
            return
        }
        register(context, at)
        prefs.edit().putLong(KEY_AT, at).apply()
    }

    /** The first [minutes] after midnight on one of [days] that is later than [now]. */
    private fun nextRing(now: Long, minutes: Int, days: Set<Int>): Long? {
        if (minutes < 0 || days.isEmpty()) return null
        for (d in 0..7) {
            val c = Calendar.getInstance()
            c.timeInMillis = now
            c.add(Calendar.DAY_OF_YEAR, d)
            c.set(Calendar.HOUR_OF_DAY, minutes / 60)
            c.set(Calendar.MINUTE, minutes % 60)
            c.set(Calendar.SECOND, 0)
            c.set(Calendar.MILLISECOND, 0)
            // Calendar counts from Sunday = 1; here Monday = 1.
            val day = (c.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
            if (c.timeInMillis > now && day in days) return c.timeInMillis
        }
        return null
    }

    /** Works out the next ring again; an alarm that rings once keeps its moment. */
    fun retime(context: Context) {
        if (prefs(context).getString(KEY_DAYS, null).isNullOrEmpty()) reschedule(context) else advance(context)
    }

    /** After a restart or an app update: registers a stored alarm again. */
    fun reschedule(context: Context) {
        val stored = next(context) ?: return
        if (stored.first > System.currentTimeMillis() && canScheduleExact(context)) {
            register(context, stored.first)
        } else {
            advance(context)
        }
    }
}
