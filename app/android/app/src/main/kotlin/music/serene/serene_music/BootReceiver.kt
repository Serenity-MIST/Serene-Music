package music.serene.serene_music

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_LOCKED_BOOT_COMPLETED, Intent.ACTION_BOOT_COMPLETED -> SereneAlarm.reschedule(context)
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                SereneAlarm.reschedule(context)
                try {
                    UpdateInstaller.replaced(context)
                } catch (_: Exception) {
                    // The phone is still locked since it started: nothing to say.
                }
            }
            // The clock or the time zone changed: 7:00 is another moment now.
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> SereneAlarm.retime(context)
        }
    }
}
