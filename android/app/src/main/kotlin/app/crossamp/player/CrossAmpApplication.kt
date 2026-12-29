// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

package app.crossamp.player

import android.app.Application
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** Activity recreation and the media service share this engine and Rust owner. */
class CrossAmpApplication : Application() {
    lateinit var engine: FlutterEngine
        private set
    lateinit var channel: MethodChannel
        private set
    lateinit var visualization: AndroidVisualizationBackend
        private set
    lateinit var system: AndroidSystemControls
        private set
    var activity: MainActivity? = null
    val files by lazy { AndroidFileAccess(this) }
    val library by lazy { AndroidLibraryAccess(this) { activity } }
    internal val microphone by lazy { AndroidMicrophone(this) }
    private val trust by lazy { DeviceTrust(this) }
    internal val takes by lazy { AndroidTakeExport(this) }

    override fun onCreate() {
        super.onCreate()
        NativeAudio.initialize(this)
        engine = FlutterEngine(this)
        visualization = AndroidVisualizationBackend(engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "crossamp/android")
        library.bind(MethodChannel(engine.dartExecutor.binaryMessenger, "crossamp/library"))
        system = AndroidSystemControls(this)
        system.bind(MethodChannel(engine.dartExecutor.binaryMessenger, "crossamp/system"))
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "readTrust" -> result.success(trust.read())
                    "writeTrust" -> { trust.write(call.arguments as String?); result.success(null) }
                    "scanInvitation" -> checkNotNull(activity).scanInvitation(result)
                    "discoveryLock" -> {
                        val host = activity
                        if (call.arguments == true) checkNotNull(host).discoveryLock(true)
                        else host?.discoveryLock(false)
                        result.success(null)
                    }
                    "initialize" -> result.success(null)
                    "micDevices" -> result.success(microphone.devices())
                    "micStart" -> microphone.start(
                        requireNotNull(call.argument<String>("id")),
                        requireNotNull(call.argument<Number>("token")).toLong(),
                        result,
                    )
                    "micStop" -> { microphone.stop(); result.success(null) }
                    "micExport" -> takes.choose(
                        checkNotNull(activity) { "Open CrossAmp to export a take" },
                        requireNotNull(call.argument<String>("path")),
                        requireNotNull(call.argument<String>("name")),
                        result,
                    )
                    "pick" -> {
                        val host = activity ?: throw IllegalStateException("Open CrossAmp to choose files")
                        files.pick(host, call.argument<String>("kind") ?: "audio", result)
                    }
                    "preparePlayback" -> {
                        val resumeTicket = call.argument<Number>("focusResumeTicket")?.toLong()
                        val service = CrossAmpMediaService.instance
                        if (service == null && activity == null) {
                            if (resumeTicket != null) { result.success(null); return@setMethodCallHandler }
                            throw IllegalStateException("Open CrossAmp before starting playback")
                        }
                        CrossAmpMediaService.prepare(this, resumeTicket) { permit ->
                            if (permit != null) result.success(permit)
                            else if (resumeTicket != null) result.success(null)
                            else result.error("audio_focus", "Android did not grant audio focus", null)
                        }
                    }
                    "finishPlayback" -> {
                        val permit = call.argument<Number>("permit")?.toLong()
                            ?: throw IllegalArgumentException("Missing playback permit")
                        val playback = call.argument<Map<*, *>>("playback")
                            ?: throw IllegalArgumentException("Missing owner snapshot")
                        result.success(CrossAmpMediaService.instance?.finishPlayback(permit, playback) ?: false)
                    }
                    "cancelPlayback" -> {
                        CrossAmpMediaService.instance?.cancelPlayback(call.arguments as Map<*, *>)
                        result.success(null)
                    }
                    "cancelFocusRecovery" -> { CrossAmpMediaService.instance?.cancelFocusRecovery(); result.success(null) }
                    "playback" -> {
                        CrossAmpMediaService.update(this, call.arguments as Map<*, *>)
                        result.success(null)
                    }
                    "releaseFocus" -> { CrossAmpMediaService.instance?.releaseFocus(); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("android", e.message, null) }
        }
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    fun mediaCommand(op: String, arguments: Map<String, Any> = emptyMap()) {
        channel.invokeMethod("mediaCommand", mapOf("op" to op, "args" to arguments))
    }
}
