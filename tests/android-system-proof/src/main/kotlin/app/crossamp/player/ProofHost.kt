package app.crossamp.player

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.widget.TextView
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import io.flutter.plugin.common.MethodChannel

/** Transport/owner stand-ins only; all Android system backend code is production. */
class CrossAmpApplication : Application() {
    lateinit var system: AndroidSystemControls
    var activity: MainActivity? = null
    val channel = MethodChannel()
    val commands = CopyOnWriteArrayList<Pair<String, Map<String, Any>>>()
    override fun onCreate() { super.onCreate(); system = AndroidSystemControls(this); system.bind(channel) }
    fun mediaCommand(op: String, arguments: Map<String, Any> = emptyMap()) { commands.add(op to arguments) }
}

class MainActivity : Activity() {
    override fun onCreate(state: Bundle?) { super.onCreate(state); setContentView(TextView(this).apply { text = "CrossAmp isolated system proof" }) }
    override fun onResume() { super.onResume(); (application as CrossAmpApplication).activity = this }
    override fun onDestroy() {
        val app = application as CrossAmpApplication
        if (app.activity === this) app.activity = null
        super.onDestroy()
    }
}

object NativeAudio {
    val pauses = AtomicInteger()
    @JvmStatic fun pause() { pauses.incrementAndGet() }
}
