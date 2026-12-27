package music.serene.serene_music

import android.app.ActivityManager
import android.content.Context
import android.net.ConnectivityManager
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager

/** The state the phone is in, for the log: what makes Android slow an app down or close it. */
object PhoneState {
    fun text(c: Context): String {
        val out = mutableListOf<String>()
        fun add(what: () -> String?) {
            try {
                what()?.let(out::add)
            } catch (_: Exception) {
                // One thing this phone doesn't say.
            }
        }
        val battery = c.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val power = c.getSystemService(Context.POWER_SERVICE) as PowerManager
        add { "battery ${battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)}%${if (battery.isCharging) ", charging" else ""}" }
        add { "battery saver ${if (power.isPowerSaveMode) "ON" else "off"}" }
        add { "Android may slow Serene down to save battery: ${if (power.isIgnoringBatteryOptimizations(c.packageName)) "no" else "yes"}" }
        add {
            if (Build.VERSION.SDK_INT < 29) null
            else "heat: " + when (power.currentThermalStatus) {
                PowerManager.THERMAL_STATUS_NONE -> "fine"
                PowerManager.THERMAL_STATUS_LIGHT -> "warm"
                PowerManager.THERMAL_STATUS_MODERATE -> "hot"
                else -> "too hot"
            }
        }
        add {
            val m = ActivityManager.MemoryInfo()
            (c.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(m)
            "memory ${m.availMem shr 20} of ${m.totalMem shr 20} MB free${if (m.lowMemory) " (LOW)" else ""}"
        }
        add { "storage ${c.filesDir.usableSpace shr 20} MB free" }
        add {
            val net = c.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            "data saver ${if (net.restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED) "ON" else "off"}, " +
                "network ${if (net.isActiveNetworkMetered) "counts data" else "is free"}"
        }
        return out.joinToString("; ")
    }
}
