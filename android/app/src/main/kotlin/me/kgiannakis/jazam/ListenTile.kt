package me.kgiannakis.jazam

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** The Jazam tile in Quick Settings. A tap opens the app listening to the room. */
class ListenTile : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        // A tap starts something. The tile has no on or off to show.
        qsTile?.run {
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun { open() } else open()
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun open() {
        val listen = Intent(this, MainActivity::class.java)
            .setAction(MainActivity.LISTEN)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // From Android 14 on, the Intent form throws.
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, listen, flags))
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(listen)
        }
    }
}
