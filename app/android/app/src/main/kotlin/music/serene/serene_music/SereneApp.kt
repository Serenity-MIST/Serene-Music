package music.serene.serene_music

import android.app.Application

/// Starts what must work even when Android starts Serene without its screen
/// (a car's play button).
class SereneApp : Application() {
    override fun onCreate() {
        super.onCreate()
        try {
            PhoneLog.start(this)
        } catch (_: Throwable) {
            // The log is an extra.
        }
        try {
            WidgetKit.nothingPlays(this)
        } catch (_: Throwable) {
            // The widget is an extra.
        }
    }
}
