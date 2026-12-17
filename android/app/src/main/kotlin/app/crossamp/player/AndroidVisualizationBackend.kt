// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicInteger

/**
 * One Flutter texture, EGL context and render owner. Flutter never executes JNI
 * GPU/audio reads on its platform thread. Hidden/background textures have no
 * scheduled render work and disable the Rust visualization PCM producer lane.
 */
class AndroidVisualizationBackend(engine: FlutterEngine) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "crossamp/visualizations")
    private val textures: TextureRegistry = engine.renderer
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("CrossAmp-projectM").apply { start() }
    private val owner = Handler(thread.looper)
    private var session: Session? = null
    private var foreground = true
    private var disposed = false
    private var sequence = 0L
    @Volatile private var snapshot: Map<String, Any?> = closedState()

    private inner class Session(val entry: TextureRegistry.SurfaceTextureEntry) {
        val surface = Surface(entry.surfaceTexture())
        val queued = AtomicInteger(0)
        var handle = 0L // Render owner only.
        var fps = 30 // Render owner only.
        var frameAwaitingConsumption = false // Render owner only.
        var lastFrameStarted = 0L // Render owner only.
        @Volatile var closing = false
        init {
            entry.setOnFrameConsumedListener {
                owner.post {
                    if (!closing) {
                        frameAwaitingConsumption = false
                        schedule(this, lastFrameStarted)
                    }
                }
            }
        }
        val render = object : Runnable {
            override fun run() {
                if (closing || handle == 0L || frameAwaitingConsumption) return
                val started = SystemClock.uptimeMillis()
                lastFrameStarted = started
                frameAwaitingConsumption = true
                safely(this@Session) {
                    AndroidVisualizationNative.frame(handle)
                    publish(this@Session)
                    schedule(this@Session, started)
                }
            }
        }
    }

    init { channel.setMethodCallHandler(this) }

    private fun closedState(error: String = ""): Map<String, Any?> = mapOf(
        "running" to false, "ready" to false, "visible" to false,
        "embedded" to true, "textureId" to null, "error" to error,
        "frames" to 0L, "pcmFrames" to 0L, "hash" to 0L,
        "rms" to 0.0, "audioActive" to false, "commands" to 0L
    )

    private fun decode(json: String): Map<String, Any?> {
        val objectValue = JSONObject(json)
        return objectValue.keys().asSequence().associateWith { key ->
            objectValue.get(key).let { if (it == JSONObject.NULL) null else it }
        }
    }

    private fun publish(current: Session): Map<String, Any?> {
        val state = decode(AndroidVisualizationNative.state(current.handle)) +
            mapOf("textureId" to current.entry.id())
        if (!current.closing) snapshot = state
        return state
    }

    private fun schedule(current: Session, started: Long = SystemClock.uptimeMillis()) {
        owner.removeCallbacks(current.render)
        // At most one queued buffer. An absent/hidden Flutter Texture cannot
        // strand this owner inside a later eglSwapBuffers waiting on a consumer.
        if (!current.closing && !current.frameAwaitingConsumption &&
            snapshot["running"] == true && snapshot["visible"] == true) {
            owner.postAtTime(current.render, (started + 1000L / current.fps)
                .coerceAtLeast(SystemClock.uptimeMillis() + 1L))
        }
    }

    private fun safely(current: Session, action: () -> Unit) {
        try { action() } catch (failure: Throwable) {
            if (!current.closing) snapshot = closedState(
                "Android projectM backend: ${failure.message ?: failure.javaClass.simpleName}")
            // Surface/JNI failures stop the producer immediately on the owner.
            owner.removeCallbacks(current.render)
            if (current.handle != 0L) {
                try { AndroidVisualizationNative.foreground(current.handle, false) } catch (_: Throwable) { }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.error("visualization_disposed", "Android visualization backend was disposed.", null)
            return
        }
        when (call.method) {
            "open" -> open(result)
            "close" -> close(result)
            "state" -> result.success(snapshot)
            "texture" -> result.success(session?.entry?.id())
            "command" -> command(call, result)
            else -> result.notImplemented()
        }
    }

    private fun open(result: MethodChannel.Result) {
        session?.let { result.success(mapOf("textureId" to it.entry.id())); return }
        val entry = textures.createSurfaceTexture()
        entry.surfaceTexture().setDefaultBufferSize(800, 600)
        val current = Session(entry)
        session = current
        val startingForeground = foreground
        owner.post {
            val state = try {
                current.handle = AndroidVisualizationNative.create(current.surface)
                if (current.handle == 0L) throw IllegalStateException("Native renderer allocation failed")
                AndroidVisualizationNative.foreground(current.handle, startingForeground)
                publish(current)
            } catch (failure: Throwable) {
                closedState("Android projectM backend: ${failure.message ?: failure.javaClass.simpleName}")
            }
            if (!current.closing) snapshot = state
            main.post {
                if (state["running"] != true) {
                    result.error("visualization_start", state["error"]?.toString(), state)
                    if (session === current) close(null)
                } else result.success(mapOf("textureId" to current.entry.id()))
            }
        }
    }

    private fun command(call: MethodCall, result: MethodChannel.Result) {
        val current = session
        if (current == null || current.closing) {
            result.error("visualization_closed", "Open the Android visualization first.", null)
            return
        }
        val op = call.argument<Number>("op")?.toInt() ?: 0
        if (op !in setOf(1, 2, 3, 4, 5, 7)) {
            result.error("visualization_command", "Unsupported Android visualization command: $op", null)
            return
        }
        if (current.queued.incrementAndGet() > 32) {
            current.queued.decrementAndGet()
            result.error("visualization_busy", "The visualization command queue is full.", null)
            return
        }
        sequence = (sequence + 1) and 0xffffffffL
        val accepted = sequence
        val a = call.argument<Number>("a")?.toInt() ?: 0
        val b = call.argument<Number>("b")?.toInt() ?: 0
        val path = call.argument<String>("path") ?: ""
        owner.post {
            try {
                if (!current.closing && current.handle != 0L) safely(current) {
                    AndroidVisualizationNative.command(current.handle, accepted, op, a, b, path)
                    if (op == 5) current.fps = a.coerceIn(15, 60)
                    publish(current)
                    schedule(current)
                }
            } finally { current.queued.decrementAndGet() }
        }
        result.success(accepted)
    }

    /** Called from Activity onStart/onStop; UI visibility uses command op 4. */
    fun setForeground(value: Boolean) {
        foreground = value
        val current = session ?: return
        owner.post {
            if (!current.closing && current.handle != 0L) safely(current) {
                AndroidVisualizationNative.foreground(current.handle, value)
                publish(current)
                schedule(current)
            }
        }
    }

    private fun close(result: MethodChannel.Result?) {
        val current = session
        if (current == null) { result?.success(null); return }
        session = null
        current.closing = true
        owner.removeCallbacks(current.render)
        val previous = snapshot
        snapshot = previous + mapOf("running" to false, "ready" to false,
            "visible" to false, "audioActive" to false, "rms" to 0.0, "textureId" to null)
        owner.post {
            var failure: Throwable? = null
            try {
                if (current.handle != 0L) AndroidVisualizationNative.destroy(current.handle)
            } catch (error: Throwable) { failure = error }
            current.handle = 0L
            val closeFailure = failure
            main.post {
                current.entry.setOnFrameConsumedListener(null)
                current.surface.release()
                current.entry.release()
                if (closeFailure == null) result?.success(null)
                else result?.error("visualization_close", closeFailure.message, null)
            }
        }
    }

    /** Tear down only when this Flutter engine is destroyed, after JNI closes. */
    fun dispose() {
        if (disposed) return
        disposed = true
        channel.setMethodCallHandler(null)
        close(null)
        owner.post { thread.quitSafely() }
    }
}
