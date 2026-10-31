package app.crossamp.systemproof

import android.content.Intent
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.SystemClock
import android.os.Build
import android.test.ActivityInstrumentationTestCase2
import android.util.Log
import android.view.KeyEvent
import app.crossamp.player.CrossAmpApplication
import app.crossamp.player.CrossAmpMediaService
import app.crossamp.player.MainActivity
import app.crossamp.player.NativeAudio
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@Suppress("DEPRECATION")
class SystemControlsProofTest : ActivityInstrumentationTestCase2<MainActivity>("app.crossamp.systemproof", MainActivity::class.java) {
    private lateinit var app: CrossAmpApplication
    private val finite get() = mapOf("title" to "Fixture song", "path" to "fixture.wav", "status" to "playing",
        "positionMs" to 1200L, "durationMs" to 20000L, "canSeek" to true)
    override fun setUp() {
        super.setUp()
        app = activity.application as CrossAmpApplication
        await("foreground Activity") { activity.hasWindowFocus() }
        ui { app.system.cancelSleepTimer() }
        ui { app.stopService(Intent(app, CrossAmpMediaService::class.java)) }
        await("old service destroyed") { CrossAmpMediaService.instance == null }
        app.commands.clear()
        NativeAudio.pauses.set(0)
    }
    override fun tearDown() {
        ui { app.system.cancelSleepTimer(); app.stopService(Intent(app, CrossAmpMediaService::class.java)) }
        super.tearDown()
    }
    private fun ui(block: () -> Unit) = instrumentation.runOnMainSync(block)
    private fun await(label: String, check: () -> Boolean) {
        val end = SystemClock.elapsedRealtime() + 10000
        while (!check() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(20)
        assertTrue(label, check())
    }
    private fun prepare(): Pair<CrossAmpMediaService, Long> {
        var permit: Long? = null
        val done = CountDownLatch(1)
        ui { CrossAmpMediaService.prepare(app) { permit = it; done.countDown() } }
        assertTrue("prepare callback", done.await(5, TimeUnit.SECONDS))
        assertNotNull("focus permit", permit)
        return CrossAmpMediaService.instance!! to permit!!
    }
    private fun playing(data: Map<String, Any> = finite): CrossAmpMediaService {
        val (service, permit) = prepare()
        ui { assertTrue("owner start accepted", service.finishPlayback(permit, data)) }
        return service
    }
    private fun controller(service: CrossAmpMediaService): MediaController {
        val field = CrossAmpMediaService::class.java.getDeclaredField("session").apply { isAccessible = true }
        return MediaController(app, (field.get(service) as MediaSession).sessionToken)
    }
    private fun call(method: String, arguments: Any? = null): Any? {
        var value: Any? = null
        var error: String? = null
        ui { app.channel.dispatch(MethodCall(method, arguments), object : MethodChannel.Result {
            override fun success(result: Any?) { value = result }
            override fun error(code: String, message: String?, details: Any?) { error = "$code:$message" }
            override fun notImplemented() { error = "not implemented" }
        }) }
        check(error == null) { error!! }
        return value
    }

    fun test01FiniteMetadataAndControllerActions() {
        val controls = controller(playing(finite + mapOf("canNext" to false, "canPrevious" to false)))
        assertEquals("Fixture song", controls.metadata!!.getString(MediaMetadata.METADATA_KEY_TITLE))
        assertEquals(20000L, controls.metadata!!.getLong(MediaMetadata.METADATA_KEY_DURATION))
        assertTrue(controls.playbackState!!.actions and PlaybackState.ACTION_SEEK_TO != 0L)
        assertEquals(0L, controls.playbackState!!.actions and PlaybackState.ACTION_SKIP_TO_NEXT)
        controls.transportControls.seekTo(5000)
        await("seek forwarded") { app.commands.any { it.first == "seek" && it.second["ms"] == 5000L } }
        app.commands.clear()
        controls.transportControls.skipToNext()
        controls.transportControls.skipToPrevious()
        SystemClock.sleep(100)
        assertTrue("unavailable skips ignored", app.commands.isEmpty())
    }

    fun test02LiveMetadataRejectsSeekEvenFromDirectController() {
        val controls = controller(playing(finite + mapOf("title" to "Fixture station", "streamTitle" to "Artist - Song",
            "isLive" to true, "canSeek" to false)))
        assertEquals("Artist - Song", controls.metadata!!.getString(MediaMetadata.METADATA_KEY_TITLE))
        assertEquals("Fixture station", controls.metadata!!.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE))
        assertFalse(controls.metadata!!.containsKey(MediaMetadata.METADATA_KEY_DURATION))
        assertEquals(0L, controls.playbackState!!.actions and PlaybackState.ACTION_SEEK_TO)
        controls.transportControls.seekTo(1000)
        SystemClock.sleep(100)
        assertTrue("live seek ignored", app.commands.isEmpty())
    }

    fun test03TimerExpiresWithActivityBackgrounded() {
        val service = playing()
        NativeAudio.pauses.set(0)
        val controls = controller(service)
        val host = activity
        ui { host.moveTaskToBack(true) }
        await("Activity is hidden") { !host.hasWindowFocus() }
        call("setSleepTimer", mapOf("durationMs" to 250L))
        await("timer dispatches stop") { app.commands.any { it.first == "stop" } }
        await("native pause fallback") { NativeAudio.pauses.get() > 0 }
        assertEquals(PlaybackState.STATE_PAUSED, controls.playbackState!!.state)
        assertNull((call("sleepState") as Map<*, *>)["deadlineEpochMs"])
        ui { CrossAmpMediaService.update(app, finite) }
        assertEquals("stale playing snapshot rejected", PlaybackState.STATE_PAUSED, controls.playbackState!!.state)
        SystemClock.sleep(300)
        assertEquals("one stop", 1, app.commands.count { it.first == "stop" })
        Log.i("CrossAmpSystemProof", "backgroundTimer=expired,nativePause=true,stalePlaying=rejected")
    }

    fun test04TimerCancelAndReplace() {
        val controls = controller(playing())
        call("setSleepTimer", mapOf("durationMs" to 120L))
        call("cancelSleepTimer")
        SystemClock.sleep(200)
        assertTrue(app.commands.isEmpty())
        assertEquals(PlaybackState.STATE_PLAYING, controls.playbackState!!.state)
        call("setSleepTimer", mapOf("durationMs" to 100L))
        call("setSleepTimer", mapOf("durationMs" to 400L))
        SystemClock.sleep(200)
        assertTrue("old timer invalidated", app.commands.isEmpty())
        await("replacement expires") { app.commands.any { it.first == "stop" } }
        assertNull((call("sleepState") as Map<*, *>)["deadlineEpochMs"])
    }

    fun test05ExpiryInvalidatesAnAsynchronousPrepare() {
        val (service, oldPermit) = prepare()
        call("setSleepTimer", mapOf("durationMs" to 100L))
        await("expiry") { app.commands.any { it.first == "stop" } }
        ui { assertFalse("late owner start rejected", service.finishPlayback(oldPermit, finite)) }
        val (same, newPermit) = prepare()
        assertSame(service, same)
        ui { assertTrue("later explicit play allowed", service.finishPlayback(newPermit, finite)) }
        assertEquals(PlaybackState.STATE_PLAYING, controller(service).playbackState!!.state)
    }

    fun test06DeadlineSurvivesServiceRecreation() {
        playing()
        val before = call("setSleepTimer", mapOf("durationMs" to 5000L)) as Map<*, *>
        ui { app.stopService(Intent(app, CrossAmpMediaService::class.java)) }
        await("destroyed") { CrossAmpMediaService.instance == null }
        assertEquals(before["deadlineEpochMs"], (call("sleepState") as Map<*, *>)["deadlineEpochMs"])
        app.commands.clear()
        val (service, permit) = prepare()
        await("recreated-service expiry") { app.commands.any { it.first == "stop" } }
        ui { assertFalse(service.finishPlayback(permit, finite)) }
        Log.i("CrossAmpSystemProof", "serviceRecreation=deadlinePreserved,pendingStart=invalidated")
    }

    // Launch external system UI last; navigation within Settings differs by OS.
    // The runner stops its owned emulator after this proof, dismissing that UI.
    fun test10ActualSystemOutputUiAndInformationalInventory() {
        playing()
        val outputs = call("outputs") as Map<*, *>
        val devices = outputs["devices"] as List<*>
        assertFalse("system outputs present", devices.isEmpty())
        assertTrue(devices.all { (it as Map<*, *>)["informational"] == true })
        assertEquals("system", outputs["selectionMode"])
        val result = call("chooseOutput") as Map<*, *>
        assertEquals("actual OS UI opened: $result", true, result["opened"])
        assertTrue(result["mode"] in listOf("systemPicker", "systemSettings"))
        if (Build.VERSION.SDK_INT >= 34) assertEquals("modern system output picker", "systemPicker", result["mode"])
        Log.i("CrossAmpSystemProof", "outputUi=${result["mode"]},deviceLabels=${devices.size},routingClaim=informational")
        val host = activity
        await("output UI took focus") { !host.hasWindowFocus() }
    }

    fun test08HeadsetAndLockscreenTransportUseExistingCommandLane() {
        val controls = controller(playing())
        controls.dispatchMediaButtonEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
        controls.dispatchMediaButtonEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
        await("media key pause") { app.commands.any { it.first == "pause" } }
        controls.transportControls.play()
        controls.transportControls.skipToNext()
        controls.transportControls.skipToPrevious()
        controls.transportControls.stop()
        await("system commands forwarded") { setOf("play", "next", "previous", "stop").all { op -> app.commands.any { it.first == op } } }
        Log.i("CrossAmpSystemProof", "mediaSession=headsetPause,play,next,previous,stop")
    }

    fun test09DisposeCancelsTimerAndChannelCanBeReused() {
        playing()
        call("setSleepTimer", mapOf("durationMs" to 100L))
        call("dispose")
        assertNull((call("sleepState") as Map<*, *>)["deadlineEpochMs"])
        SystemClock.sleep(150)
        assertTrue("disposed timer cannot stop playback", app.commands.isEmpty())
        assertEquals(true, (call("initialize") as Map<*, *>)["supportsSleepTimer"])
        call("setSleepTimer", mapOf("durationMs" to 100L))
        await("reopened timer expires") { app.commands.any { it.first == "stop" } }
    }
}
