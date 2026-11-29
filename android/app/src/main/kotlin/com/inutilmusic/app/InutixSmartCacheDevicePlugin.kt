package com.inutilmusic.app

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Lightweight native bridge exposing real Android connectivity metering
 * (`ConnectivityManager.isActiveNetworkMetered`), battery/charging state,
 * power-save mode, and available internal storage bytes for Inutix Smart Cache.
 */
class InutixSmartCacheDevicePlugin(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL_NAME)

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDeviceState" -> {
                try {
                    result.success(readDeviceState())
                } catch (e: Exception) {
                    result.error("smart_cache_device_error", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun readDeviceState(): Map<String, Any> {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        var transport = "offline"
        var isMetered = true

        if (cm != null) {
            isMetered = cm.isActiveNetworkMetered
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val network = cm.activeNetwork
                val caps = if (network != null) cm.getNetworkCapabilities(network) else null
                transport = when {
                    caps == null -> "offline"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                    else -> "unknown"
                }
                if (caps != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    // Explicit unmetered capability check complements isActiveNetworkMetered
                    isMetered = isMetered || !caps.hasCapability(
                        NetworkCapabilities.NET_CAPABILITY_NOT_METERED,
                    )
                }
            } else {
                @Suppress("DEPRECATION")
                val info = cm.activeNetworkInfo
                @Suppress("DEPRECATION")
                transport = when {
                    info == null || !info.isConnected -> "offline"
                    info.type == ConnectivityManager.TYPE_MOBILE -> "mobile"
                    info.type == ConnectivityManager.TYPE_WIFI -> "wifi"
                    info.type == ConnectivityManager.TYPE_ETHERNET -> "ethernet"
                    else -> "unknown"
                }
            }
        }

        val batteryIntent = context.registerReceiver(
            null,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED),
        )
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val batteryPct = if (level >= 0 && scale > 0) (level * 100) / scale else 100
        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val plugged = batteryIntent?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        val isCharging = plugged != 0 ||
            status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL

        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val isPowerSaveMode = pm?.isPowerSaveMode == true

        val freeBytes = try {
            StatFs(context.filesDir.absolutePath).availableBytes
        } catch (_: Exception) {
            0L
        }

        return mapOf(
            "transport" to transport,
            "isMetered" to isMetered,
            "batteryPct" to batteryPct,
            "isCharging" to isCharging,
            "isPowerSaveMode" to isPowerSaveMode,
            "freeBytes" to freeBytes,
        )
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }

    companion object {
        const val CHANNEL_NAME = "inutil_music/smart_cache_device"
    }
}
