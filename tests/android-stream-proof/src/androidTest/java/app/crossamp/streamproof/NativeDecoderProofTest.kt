package app.crossamp.streamproof

import android.os.Bundle
import android.test.InstrumentationTestCase
import app.crossamp.player.NativeAudio
import kotlin.math.abs

/** Opt-in actual Rust -> JNI -> product Media3 -> platform codec -> Rust PCM path. */
@Suppress("DEPRECATION")
class NativeDecoderProofTest : InstrumentationTestCase() {
    private val base get() = "http://10.0.2.2:${System.getProperty("proof.port", "18795")}"

    override fun setUp() {
        super.setUp()
        NativeAudio.initialize(instrumentation.targetContext)
    }

    private fun decode(path: String, live: Boolean = false, positionMs: Long = 0): FloatArray {
        val samples = NativeProof.decode("$base$path", live, positionMs, 96000)
        assertTrue("Rust returns bounded decoded PCM: ${samples.size}", samples.size in 16384..96000)
        assertTrue("Stereo frame alignment", samples.size % 2 == 0)
        assertTrue("Finite PCM", samples.all { it.isFinite() })
        assertTrue("Audible PCM", samples.any { abs(it) > 0.001f })
        val info = Bundle()
        info.putString("stream", "NATIVE PROOF $name: $path positionMs=$positionMs samples=${samples.size}\n")
        instrumentation.sendStatus(0, info)
        return samples
    }

    fun test01RustFiniteMp3Decode() { decode("/tone.mp3") }
    fun test02RustLiveIcyDecode() { decode("/icy", live = true) }

    fun test03RustFiniteSeekM4aAndHls() {
        for (path in listOf("/seek.m4a", "/seek.m3u8")) {
            val samples = decode(path, positionMs = 3000)
            var rises = 0
            for (i in 2 until samples.size step 2) if (samples[i - 2] <= 0f && samples[i] > 0f) rises++
            val hz = rises * 48000.0 / (samples.size / 2)
            assertTrue("Rust seek returns 880Hz audio for $path, got $hz", hz in 850.0..910.0)
        }
    }
}
