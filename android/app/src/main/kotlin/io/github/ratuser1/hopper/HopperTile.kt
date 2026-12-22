package io.github.ratuser1.hopper

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        runCatching {
            if (VpnProfile.read(context).boot && VpnService.prepare(context) == null) {
                HopperVpnService.connect(context)
            }
        }
    }
}

class HopperTile : TileService() {
    companion object {
        // A non-active tile can be updated while the panel is open. Android
        // calls onStartListening again with a fresh Tile on the next open.
        private var visible: HopperTile? = null

        fun refresh() {
            visible?.render()
        }
    }

    override fun onStartListening() {
        super.onStartListening()
        visible = this
        render()
    }

    override fun onStopListening() {
        if (visible === this) visible = null
        super.onStopListening()
    }

    override fun onDestroy() {
        if (visible === this) visible = null
        super.onDestroy()
    }

    private fun render() {
        val current = HopperVpnService.status
        qsTile?.apply {
            state = if (current == "off") Tile.STATE_INACTIVE else Tile.STATE_ACTIVE
            if (Build.VERSION.SDK_INT >= 29) {
                subtitle = when (current) {
                    "on" -> "Подключено"
                    "connecting" -> "Подключаемся…"
                    else -> "Отключено"
                }
            }
            updateTile()
        }
    }

    @Suppress("DEPRECATION")
    override fun onClick() {
        super.onClick()
        if (HopperVpnService.status != "off") {
            HopperVpnService.disconnect(this)
        } else if (VpnService.prepare(this) == null &&
            runCatching { VpnProfile.read(this).chain() }.isSuccess) {
            HopperVpnService.connect(this)
        } else {
            val open = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            } else {
                startActivityAndCollapse(open)
            }
        }
    }
}
