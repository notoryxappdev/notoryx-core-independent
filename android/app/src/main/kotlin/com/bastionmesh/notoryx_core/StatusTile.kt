package com.bastionmesh.notoryx_core

import android.annotation.SuppressLint
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * Quick settings tile: lit while a radio is connected. A tap opens the app
 * and does nothing else. Shows what the widget was last told, which leaves
 * out names and counts while the app lock is on.
 */
class StatusTile : TileService() {
    // Called each time the tiles come into view.
    override fun onStartListening() {
        super.onStartListening()
        val tile = qsTile ?: return
        val prefs = StatusWidget.prefs(this)
        val running = StatusWidget.running
        val connected = running && prefs.getBoolean("connected", false)
        val name = if (connected) prefs.getString("name", "") else ""
        val state = if (running) {
            listOf(prefs.getString("state", ""), prefs.getString("counts", ""))
                .filter { !it.isNullOrEmpty() }
                .joinToString(" · ")
        } else {
            StatusWidget.closedText(this)
        }
        val label = if (name.isNullOrEmpty()) applicationInfo.loadLabel(packageManager) else name
        tile.state = if (connected) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = label
        tile.contentDescription = "$label, $state"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) tile.subtitle = state
        tile.updateTile()
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun { openApp() } else openApp()
    }

    // Before Android 14 there is only the older call.
    @SuppressLint("StartActivityAndCollapseDeprecated")
    @Suppress("DEPRECATION")
    private fun openApp() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(StatusWidget.launch(this, null, 0))
        } else {
            startActivityAndCollapse(StatusWidget.launchIntent(this, null))
        }
    }
}
