package music.serene.serene_music

import android.graphics.drawable.Icon
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.view.KeyEvent

/** Quick settings tile: label is the song, active while playing, tap toggles play. No Flutter engine needed. */
class PlayTileService : TileService() {
    override fun onStartListening() = refresh()

    override fun onClick() {
        sendBroadcast(WidgetKit.mediaIntent(this, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
        // Show the flip at once; the real state follows when the player reports back.
        val t = qsTile ?: return
        val now = t.state != Tile.STATE_ACTIVE
        t.state = if (now) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.icon = Icon.createWithResource(this, if (now) R.drawable.ic_w_pause else R.drawable.ic_w_play)
        t.updateTile()
    }

    private fun refresh() {
        val t = qsTile ?: return
        val playing = WidgetKit.bool(this, "np_playing")
        t.label = WidgetKit.str(this, "np_title") ?: "Serene"
        t.state = if (playing) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.icon = Icon.createWithResource(this, if (playing) R.drawable.ic_w_pause else R.drawable.ic_w_play)
        t.updateTile()
    }
}
