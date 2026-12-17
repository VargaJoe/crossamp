// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

import android.app.Activity
import android.content.Intent
import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRouter
import android.media.MediaRouter2
import android.media.MediaRoute2Info
import android.media.RouteDiscoveryPreference
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel

/** System UI and timing only. Rust remains the sole playback/output owner. */
class AndroidSystemControls(private val app: CrossAmpApplication) {
    private val main = Handler(Looper.getMainLooper())
    private val deadline = SleepDeadline()
    private var routeObserver: Any? = null
    private val tick = object : Runnable {
        override fun run() { expireIfDue(); schedule() }
    }

    fun bind(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "initialize" -> result.success(mapOf(
                        "platform" to "android", "canChooseOutput" to true,
                        "supportsSleepTimer" to true,
                        "outputMode" to if (Build.VERSION.SDK_INT >= 34) "systemPicker" else "systemSettings"
                    ) + sleepState())
                    "outputs" -> result.success(outputs())
                    "chooseOutput" -> result.success(chooseOutput())
                    "setSleepTimer" -> {
                        val duration = call.argument<Number>("durationMs")?.toLong()
                            ?: throw IllegalArgumentException("Missing sleep duration")
                        result.success(setSleepTimer(duration))
                    }
                    "cancelSleepTimer" -> { cancelSleepTimer(); result.success(sleepState()) }
                    "sleepState" -> result.success(sleepState())
                    "dispose" -> {
                        cancelSleepTimer()
                        if (Build.VERSION.SDK_INT >= 30) (routeObserver as? SystemRoutes)?.close()
                        routeObserver = null
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("android_system", e.message, null) }
        }
    }

    fun sleepState(): Map<String, Any?> {
        expireIfDue()
        return mapOf("deadlineEpochMs" to deadline.deadlineEpochMs,
            "remainingMs" to deadline.remaining(SystemClock.elapsedRealtime()))
    }

    fun cancelSleepTimer() { deadline.cancel(); main.removeCallbacks(tick) }

    fun setSleepTimer(durationMs: Long): Map<String, Any?> {
        deadline.set(durationMs, SystemClock.elapsedRealtime(), System.currentTimeMillis())
        schedule()
        return sleepState()
    }

    /** Also checked at prepare/finish, before accepting any asynchronous start. */
    fun expireIfDue(): Boolean {
        if (!deadline.consumeIfDue(SystemClock.elapsedRealtime())) return false
        main.removeCallbacks(tick)
        CrossAmpMediaService.expireSleepTimer(app)
        return true
    }

    private fun schedule() {
        main.removeCallbacks(tick)
        deadline.remaining(SystemClock.elapsedRealtime())?.let { main.postDelayed(tick, it.coerceAtMost(1000)) }
    }

    fun outputs(): Map<String, Any?> {
        val devices = mutableListOf<Map<String, Any?>>()
        // These labels describe Android's system media route, not a forced or
        // verified CPAL/AudioTrack endpoint. Never infer selection from connection.
        val selected = try {
            if (Build.VERSION.SDK_INT >= 30) {
                systemRoutes().router.systemController.selectedRoutes.map {
                    mapOf("id" to "android-route:${it.id}", "name" to it.name.toString(),
                        "selected" to true, "informational" to true)
                }
            } else {
                @Suppress("DEPRECATION")
                val route = app.getSystemService(MediaRouter::class.java).getSelectedRoute(MediaRouter.ROUTE_TYPE_LIVE_AUDIO)
                listOf(mapOf("id" to "android-system-route", "name" to route.name.toString(),
                    "selected" to true, "informational" to true))
            }
        } catch (_: RuntimeException) { emptyList() }
        devices.addAll(selected)
        app.getSystemService(AudioManager::class.java).getDevices(AudioManager.GET_DEVICES_OUTPUTS).forEach {
            devices.add(mapOf("id" to "android-device:${it.id}", "name" to deviceName(it),
                "selected" to false, "informational" to true))
        }
        return mapOf("devices" to devices, "selectedId" to selected.firstOrNull()?.get("id"),
            "selectedName" to selected.mapNotNull { it["name"] }.joinToString(", ").ifBlank { null },
            "canChooseOutput" to true, "selectionMode" to "system",
            "outputMode" to if (Build.VERSION.SDK_INT >= 34) "systemPicker" else "systemSettings",
            "description" to "Android controls media routing. Connected devices are informational; the system route is not a verified CrossAmp output endpoint.")
    }

    fun chooseOutput(): Map<String, Any> {
        val host: Activity = app.activity?.takeIf { it.hasWindowFocus() }
            ?: return mapOf("opened" to false, "mode" to "unavailable", "message" to "Open CrossAmp to choose an Android output.")
        if (Build.VERSION.SDK_INT >= 34 && CrossAmpMediaService.hasActiveSession()) {
            try {
                // The MediaSession.Token overload was added in API 36.1. On
                // 34/35 the active local MediaSession supplies system context.
                systemRoutes()
                if (MediaRouter2.getInstance(host).showSystemOutputSwitcher()) {
                    return mapOf("opened" to true, "mode" to "systemPicker",
                        "message" to "Android output switcher opened. Android controls the media route.")
                }
            } catch (_: RuntimeException) { /* Device may not provide the picker. */ }
        }
        for (action in listOf(Settings.ACTION_BLUETOOTH_SETTINGS, Settings.Panel.ACTION_VOLUME, Settings.ACTION_SOUND_SETTINGS)) {
            try {
                host.startActivity(Intent(action))
                return mapOf("opened" to true, "mode" to "systemSettings",
                    "message" to "Android device settings opened. Manage or connect an output there; CrossAmp does not force a per-app route.")
            } catch (_: RuntimeException) { /* Try another supported system UI. */ }
        }
        return mapOf("opened" to false, "mode" to "unavailable", "message" to "Android did not provide output or sound settings.")
    }

    private fun deviceName(device: AudioDeviceInfo): String {
        val type = when (device.type) {
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Speaker"
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "Earpiece"
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "Wired headphones"
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth audio"
            AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_ACCESSORY, AudioDeviceInfo.TYPE_USB_HEADSET -> "USB audio"
            AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC -> "HDMI audio"
            else -> "Audio device"
        }
        return device.productName?.toString()?.takeIf { it.isNotBlank() && it != "speaker" }?.let { "$it ($type)" } ?: type
    }

    private fun systemRoutes(): SystemRoutes = (routeObserver as? SystemRoutes)
        ?: SystemRoutes(app).also { routeObserver = it }

    /** Passive observation keeps cached selected-route labels fresh, without an active scan. */
    private class SystemRoutes(context: Context) {
        val router = MediaRouter2.getInstance(context)
        private val callback = object : MediaRouter2.RouteCallback() {}
        init {
            router.registerRouteCallback(context.mainExecutor, callback,
                RouteDiscoveryPreference.Builder(listOf(MediaRoute2Info.FEATURE_LIVE_AUDIO), false).build())
        }
        fun close() { router.unregisterRouteCallback(callback) }
    }
}
