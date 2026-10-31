package app.crossamp.streamproof

import android.os.Bundle
import android.os.SystemClock
import android.test.InstrumentationTestCase
import androidx.media3.common.util.UnstableApi
import app.crossamp.player.AndroidRemoteDecoder
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.abs
import org.json.JSONObject

/** Runs the actual product Media3 / platform MediaCodec adapter without Flutter or JNI. */
@UnstableApi
@Suppress("DEPRECATION")
class DecoderProofTest : InstrumentationTestCase() {
    private val base get() = "http://10.0.2.2:${System.getProperty("proof.port", "18795")}"
    private var decoder: AndroidRemoteDecoder? = null
    private val metrics = mutableListOf<String>()

    override fun tearDown() {
        decoder?.close()
        decoder = null
        val b = Bundle()
        b.putString("stream", "PROOF ${name}: ${metrics.joinToString("; ")}\n")
        instrumentation.sendStatus(0, b)
        super.tearDown()
    }

    private fun start(path: String, position: Long = 0, live: Boolean = false): AndroidRemoteDecoder {
        decoder?.close()
        return AndroidRemoteDecoder.start(instrumentation.targetContext,
            if (path.contains("://")) path else "$base$path", position, live).also { decoder = it }
    }

    private fun pcm(d: AndroidRemoteDecoder, minimum: Int = 16384, timeoutMs: Long = 12000): FloatArray {
        val values = ArrayList<Float>()
        val end = SystemClock.elapsedRealtime() + timeoutMs
        while (values.size < minimum && SystemClock.elapsedRealtime() < end) {
            val chunk = d.pollPcm()
            if (chunk != null) {
                assertTrue("PCM chunk bound: ${chunk.size}", chunk.size in 2..4096 && chunk.size % 2 == 0)
                assertTrue("PCM finite", chunk.all { it.isFinite() })
                values.addAll(chunk.toList())
            } else {
                if (d.status() != 0) break
                SystemClock.sleep(5)
            }
        }
        assertTrue("Decoded at least $minimum samples; got ${values.size}, status=${d.status()}", values.size >= minimum)
        assertTrue("PCM contains audio", values.any { abs(it) > 0.001f })
        metrics += "samples=${values.size},duration=${d.durationMs()},source=${d.sampleRate()}Hz/${d.channels()}ch"
        return values.toFloatArray()
    }

    private fun awaitTerminal(d: AndroidRemoteDecoder, timeoutMs: Long = 12000): Int {
        val end = SystemClock.elapsedRealtime() + timeoutMs
        while (d.status() == 0 && SystemClock.elapsedRealtime() < end) {
            d.pollPcm()
            SystemClock.sleep(5)
        }
        return d.status()
    }

    private fun frequency(samples: FloatArray): Double {
        var rises = 0
        for (i in 2 until samples.size step 2) if (samples[i - 2] <= 0f && samples[i] > 0f) rises++
        return rises * 48000.0 / (samples.size / 2)
    }

    fun test01Mp3FiniteAndEof() {
        val d = start("/tone.mp3")
        pcm(d)
        assertTrue("Finite MP3 duration", d.durationMs() in 5900..6500)
        assertTrue(d.sampleRate() > 0 && d.channels() > 0)
        assertEquals("Finite source reaches EOF", 1, awaitTerminal(d))
    }

    fun test02AacAdtsAndMonoResampling() {
        pcm(start("/tone.aac"))
        val d = start("/mono441.m4a")
        val samples = pcm(d, 32768)
        assertEquals(44100, d.sampleRate())
        assertEquals(1, d.channels())
        val hz = frequency(samples)
        assertTrue("44.1 kHz input becomes 48 kHz PCM: $hz", hz in 425.0..455.0)
        assertTrue("Mono becomes equal stereo channels", samples.indices.filter { it % 2 == 0 }
            .all { abs(samples[it] - samples[it + 1]) < 0.00001f })
        metrics += "mono441to48000HzStereo=$hz"
    }
    fun test03AacM4a() { pcm(start("/tone.m4a")) }
    fun test04FiniteHls() { pcm(start("/index.m3u8")) }

    fun test05FiniteSeekUsesRequestedAudio() {
        val samples = pcm(start("/seek.m4a", 3000), 32768)
        val hz = frequency(samples)
        metrics += "seekFrequency=$hz"
        assertTrue("Seek starts in the 880 Hz section, got $hz", hz in 850.0..910.0)
        assertTrue(decoder!!.durationMs() in 5900..6500)
        val hls = start("/seek.m3u8", 3000)
        val hlsHz = frequency(pcm(hls, 32768))
        metrics += "hlsSeekFrequency=$hlsHz"
        assertTrue("HLS seek starts in the 880 Hz section, got $hlsHz", hlsHz in 850.0..910.0)
        assertTrue("Finite HLS reports duration", hls.durationMs() in 5900..6500)
    }

    fun test06LiveHlsReloadsAndHasNoDuration() {
        fun requests() = JSONObject(URL("$base/stats").readText()).optInt("/live.m3u8")
        val before = requests()
        val d = start("/live.m3u8", live = true)
        pcm(d)
        val end = SystemClock.elapsedRealtime() + 6000
        while (requests() - before < 2 && SystemClock.elapsedRealtime() < end) {
            d.pollPcm()
            SystemClock.sleep(20)
        }
        val reloads = requests() - before
        metrics += "playlistRequests=$reloads"
        assertTrue("Live playlist reload", reloads >= 2)
        assertEquals(0L, d.durationMs())
        assertEquals(0, d.status())
    }

    fun test07IcyStatusLineAndTitle() {
        val d = start("/icy", live = true)
        pcm(d)
        val end = SystemClock.elapsedRealtime() + 5000
        while (d.title() == null && SystemClock.elapsedRealtime() < end) { d.pollPcm(); SystemClock.sleep(10) }
        assertEquals("Fixture Radio", d.title())
        assertEquals(0L, d.durationMs())
        metrics += "title=${d.title()}"
    }

    fun test08QueueBoundAndImmediateStop() {
        val d = start("/radio", live = true)
        pcm(d)
        SystemClock.sleep(1200)
        val queueField = d.javaClass.getDeclaredField("queue").apply { isAccessible = true }
        val queue = queueField.get(d)
        val chunksField = queue.javaClass.declaredFields.first { java.util.Collection::class.java.isAssignableFrom(it.type) || java.util.Queue::class.java.isAssignableFrom(it.type) }
            .apply { isAccessible = true }
        val chunks = chunksField.get(queue) as Collection<*>
        val buffered = synchronized(queue) { chunks.size }
        metrics += "queuedChunks=$buffered"
        assertTrue("Queue stays bounded", buffered in 1..16)
        val began = SystemClock.elapsedRealtime()
        d.close()
        val elapsed = SystemClock.elapsedRealtime() - began
        metrics += "closeMs=$elapsed"
        assertTrue("Close nonblocking", elapsed < 100)
        assertNull(d.pollPcm())
        SystemClock.sleep(300)
        assertNull("No late callback PCM", d.pollPcm())
        assertEquals(1, d.status())
    }

    fun test09StallCancellationAndRestart() {
        val d = start("/stall", live = true)
        SystemClock.sleep(300)
        val began = SystemClock.elapsedRealtime()
        d.close()
        val elapsed = SystemClock.elapsedRealtime() - began
        assertTrue("Stall close nonblocking: $elapsed", elapsed < 100)
        assertNull(d.pollPcm())
        pcm(start("/tone.mp3"))
        SystemClock.sleep(500)
        assertNull(d.pollPcm())
        assertEquals(1, d.status())
        metrics += "stallCloseMs=$elapsed,restart=decoded"
    }

    fun test10FailureIsRecoverable() {
        val d = start("/missing")
        assertEquals("404 terminal error", 2, awaitTerminal(d))
        pcm(start("/tone.mp3"))
        metrics += "404=error,restart=decoded"
    }

    fun test11TlsTrustedAndUntrusted() {
        val port = URL(base).port
        pcm(start("https://10.0.2.2:${port + 1}/tone.mp3"))
        val bad = start("https://10.0.2.2:${port + 2}/tone.mp3")
        assertEquals("Untrusted TLS rejected", 2, awaitTerminal(bad))
        assertNull(bad.pollPcm())
        metrics += "trusted=decoded,untrusted=rejected"
    }

    fun test12TlsRedirectAndNestedHls() {
        pcm(start("/upgrade"))
        pcm(start("/nested.m3u8"))
        assertEquals(2, awaitTerminal(start("/untrusted-nested.m3u8")))
        assertEquals(2, awaitTerminal(start("/forbidden.m3u8")))
        metrics += "HTTPtoHTTPS=decoded,HTTPSsegment=decoded,untrustedSegment=rejected,fileSegment=rejected"
    }

    fun test13WorkersExitAfterStops() {
        repeat(3) { val d = start("/stall", live = true); SystemClock.sleep(100); d.close() }
        val end = SystemClock.elapsedRealtime() + 11000
        fun workers() = Thread.getAllStackTraces().keys.filter { it.isAlive && it.name == "CrossAmpRemoteDecoder" }
        while (workers().isNotEmpty() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50)
        metrics += "remainingWorkers=${workers().size}"
        assertEquals("No surviving decoder workers", 0, workers().size)
    }
}
