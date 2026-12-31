// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

package app.crossamp.player

import android.Manifest.permission.RECORD_AUDIO
import android.app.Activity
import android.content.*
import android.content.pm.PackageManager
import android.media.*
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/** Foreground-only capture. Permission replies never open a mic behind another Activity. */
internal class AndroidMicrophone(private val app: CrossAmpApplication) {
    private companion object {
        const val PERMISSION = 8717
        const val RATE = 48000
        const val BYTES = 480 * 2 // 10 ms mono PCM16
    }

    private val audio = app.getSystemService(AudioManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val reader = Executors.newSingleThreadExecutor()
    private var foreground: Activity? = null
    private var prompt: Activity? = null
    private var current: Session? = null

    private fun inputs() = audio.getDevices(AudioManager.GET_DEVICES_INPUTS).filter {
        when (it.type) {
            AudioDeviceInfo.TYPE_BUILTIN_MIC, AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_ACCESSORY -> true
            else -> false
        }
    }

    private fun key(device: AudioDeviceInfo) = "${device.type}:${device.id}"

    fun devices() = inputs().map { device ->
        val kind = when (device.type) {
            AudioDeviceInfo.TYPE_BUILTIN_MIC -> "Built-in"
            AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Headset"
            else -> "USB"
        }
        mapOf("id" to key(device), "name" to "$kind · ${device.productName} (#${device.id})")
    }

    fun resume(host: Activity) {
        foreground = host
        val session = current ?: return
        if (session.host === host && prompt == null && !session.opening) open(session)
    }

    fun pause(host: Activity) {
        if (foreground === host) foreground = null
        // Android may pause the requesting Activity to display the permission dialog.
        current?.takeIf { it.host === host && it.opening }?.finish("background")
    }

    fun background(host: Activity) {
        current?.takeIf { it.host === host }?.finish("background")
    }

    fun detach(host: Activity) {
        background(host)
        if (prompt === host) prompt = null
        if (foreground === host) foreground = null
    }

    fun start(id: String, token: Long, result: MethodChannel.Result) {
        val host = checkNotNull(foreground) { "Open CrossAmp to enable the microphone" }
        check(current == null && prompt == null) { "Microphone already requested" }
        require(inputs().any { key(it) == id }) { "Selected input unavailable" }
        val session = Session(host, id, token, result)
        current = session
        if (permitted()) return open(session)
        prompt = host
        try {
            host.requestPermissions(arrayOf(RECORD_AUDIO), PERMISSION)
        } catch (_: Exception) {
            prompt = null
            session.finish("permission")
        }
    }

    fun permission(host: Activity, code: Int, permissions: Array<out String>, results: IntArray): Boolean {
        if (code != PERMISSION) return false
        if (prompt !== host) return true
        prompt = null
        val session = current ?: return true // Stopped while permission UI was open.
        if (permissions.singleOrNull() != RECORD_AUDIO ||
            results.singleOrNull() != PackageManager.PERMISSION_GRANTED || !permitted()) {
            session.finish("permission")
        } else if (foreground === host) open(session)
        return true
    }

    private fun permitted() = app.checkSelfPermission(RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun open(session: Session) {
        session.opening = true
        try {
            if (!permitted()) return session.finish("permission")
            val device = inputs().singleOrNull { key(it) == session.id } ?: return session.finish("route")
            if (!AndroidAudioFocus.forMic(audio) { session.finish("focus") }) return session.finish("focus")
            session.watchRoutes()
            main.postDelayed(session.timeout, 5000)
            reader.execute { session.capture(device) }
        } catch (_: Exception) {
            session.finish("input")
        }
    }

    fun stop() { current?.finish(null) }

    private inner class Session(
        val host: Activity,
        val id: String,
        val token: Long,
        var pending: MethodChannel.Result?,
    ) {
        var opening = false
        val timeout = Runnable { finish("input") }
        private val gate = MicGate()
        private var recorder: AudioRecord? = null // Guarded by gate.
        private val noisy = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = finish("route")
        }
        private val routes = object : AudioDeviceCallback() {
            private val initial = audio.getDevices(AudioManager.GET_DEVICES_ALL).map { it.id }.toSet()
            override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
                // Registration also reports the existing devices.
                if (added.any { it.id !in initial }) finish("route")
            }
            override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
                if (removed.isNotEmpty()) finish("route")
            }
        }
        private val recording = object : AudioManager.AudioRecordingCallback() {
            override fun onRecordingConfigChanged(configs: List<AudioRecordingConfiguration>) {
                if (!permitted() || configs.any { it.isClientSilenced }) finish("permission")
            }
        }

        fun watchRoutes() {
            val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
            if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED)
            else @Suppress("DEPRECATION") app.registerReceiver(noisy, filter)
            audio.registerAudioDeviceCallback(routes, main)
        }

        // Main thread. Closing the gate serializes Stop with native delivery, not a blocking read.
        fun finish(reason: String?) {
            if (current !== this) return
            current = null
            main.removeCallbacks(timeout)
            gate.close {
                if (opening && reason != null) NativeAudio.micClosed(token)
                runCatching { recorder?.stop() }
            }
            if (opening) {
                runCatching { app.unregisterReceiver(noisy) }
                runCatching { audio.unregisterAudioDeviceCallback(routes) }
                runCatching { AndroidAudioFocus.releaseMic(audio) }
            }
            val start = pending
            pending = null
            if (start != null) {
                start.error("mic_${reason ?: "closed"}", "Microphone unavailable (${reason ?: "closed"})", null)
            } else if (reason != null) {
                app.mediaCommand("micInterrupted", mapOf("token" to token, "reason" to reason))
            }
        }

        private fun started() {
            // The reader can fail after posting the first buffer but before
            // the main thread handles it. Let finish report that start error.
            if (current !== this || gate.closed) return
            main.removeCallbacks(timeout)
            pending?.success(true)
            pending = null
        }

        fun capture(device: AudioDeviceInfo) {
            if (gate.closed) return
            var failure = "input"
            var record: AudioRecord? = null
            try {
                val minimum = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                check(minimum > 0)
                record = AudioRecord.Builder().setAudioSource(MediaRecorder.AudioSource.MIC)
                    .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                    .setBufferSizeInBytes(maxOf(minimum, BYTES * 4)).build()
                check(record.state == AudioRecord.STATE_INITIALIZED)
                if (!record.setPreferredDevice(device)) {
                    failure = "route"
                    return
                }
                record.registerAudioRecordingCallback(app.mainExecutor, recording)
                record.addOnRoutingChangedListener({ source ->
                    if (current === this && source.routedDevice?.id != device.id) finish("route")
                }, main)
                val buffer = ByteBuffer.allocateDirect(BYTES)
                if (!gate.runIfOpen {
                    recorder = record
                    record.startRecording()
                    record.recordingState == AudioRecord.RECORDSTATE_RECORDING
                }) return
                var first = true
                while (!gate.closed) {
                    val count = record.read(buffer, BYTES, AudioRecord.READ_BLOCKING)
                    if (count <= 0 || count % 2 != 0 || gate.closed) break
                    // A preferred device is a hint. Reject fallback before forwarding any PCM.
                    if (record.routedDevice?.id != device.id) { failure = "route"; break }
                    if (!permitted() || (first && record.activeRecordingConfiguration?.isClientSilenced == true)) {
                        failure = "permission"
                        break
                    }
                    if (!gate.runIfOpen { NativeAudio.micInput(token, buffer, count) }) {
                        failure = "closed"
                        break
                    }
                    if (first) {
                        first = false
                        main.post { started() }
                    }
                }
            } catch (_: SecurityException) {
                failure = "permission"
            } catch (_: Exception) {
                failure = "input"
            } finally {
                // A failed reader can beat the main thread. Notify the native owner once,
                // without waiting for the UI or AudioRecord.release() to complete.
                gate.close {
                    recorder = null
                    NativeAudio.micClosed(token)
                }
                runCatching { record?.unregisterAudioRecordingCallback(recording) }
                runCatching { record?.release() }
                main.post { finish(failure) }
            }
        }
    }
}

/** A reader may wake after Stop. Only the brief publication and start share this lock. */
internal class MicGate {
    @Volatile var closed = false
        private set
    inline fun runIfOpen(action: () -> Boolean): Boolean = synchronized(this) { !closed && action() }
    @Synchronized fun close(stop: () -> Unit) {
        if (closed) return
        closed = true
        stop()
    }
}
