package app.crossamp.player

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Test

class PcmNormalizerTest {
    private fun pcm16(samples: ShortArray): ByteBuffer = ByteBuffer.allocate(samples.size * 2)
        .order(ByteOrder.LITTLE_ENDIAN).apply { samples.forEach { putShort(it) }; flip() }

    private fun drain(queue: PcmQueue): FloatArray {
        val result = ArrayList<Float>()
        while (true) { val chunk = queue.poll() ?: break; result.addAll(chunk.toList()) }
        return result.toFloatArray()
    }

    @Test fun pcm16MonoBecomesNormalizedStereo() {
        val queue = PcmQueue()
        val converter = PcmNormalizer(48_000, 1, false, queue)
        assertTrue(converter.consume(pcm16(shortArrayOf(Short.MIN_VALUE, 0, Short.MAX_VALUE)), 0))
        assertTrue(converter.finish())
        assertArrayEquals(floatArrayOf(-1f, -1f, 0f, 0f, 32767f / 32768, 32767f / 32768), drain(queue), 0f)
    }

    @Test fun resamplingPhaseIsIdenticalAcrossArbitraryCodecBufferBoundaries() {
        for (rate in listOf(8_000, 44_100, 48_000, 96_000, 192_000)) {
            val input = ShortArray(2_749) { (sin(it / 10.0) * 30_000).toInt().toShort() }
            fun convert(chunkFrames: Int): FloatArray {
                val queue = PcmQueue()
                val converter = PcmNormalizer(rate, 1, false, queue)
                val result = ArrayList<Float>()
                var offset = 0
                while (offset < input.size) {
                    val end = minOf(offset + chunkFrames, input.size)
                    val buffer = pcm16(input.copyOfRange(offset, end))
                    while (!converter.consume(buffer, offset.toLong() * 1_000_000 / rate))
                        result.addAll(drain(queue).toList())
                    result.addAll(drain(queue).toList())
                    offset = end
                }
                assertTrue(converter.finish())
                result.addAll(drain(queue).toList())
                return result.toFloatArray()
            }
            val whole = convert(input.size)
            assertArrayEquals("rate=$rate", whole, convert(137), 0f)
            assertEquals(kotlin.math.ceil(input.size.toDouble() * 48_000 / rate).toInt() * 2, whole.size)
            assertTrue(whole.all { it.isFinite() && it in -1f..1f })
        }
    }

    @Test fun fullQueueDoesNotConsumeRejectedInputAndResumesWithoutLoss() {
        val queue = PcmQueue()
        val converter = PcmNormalizer(48_000, 1, false, queue)
        repeat(PcmQueue.MAX_CHUNKS) { assertTrue(queue.offer(FloatArray(PcmQueue.MAX_SAMPLES))) }
        val input = pcm16(ShortArray(4_097) { (it % 32768).toShort() })
        assertFalse(converter.consume(input, 0))
        assertEquals(0, input.position())
        drain(queue)
        assertTrue(converter.consume(input, 0))
        assertTrue(converter.finish())
        val result = drain(queue)
        assertEquals(4_097 * 2, result.size)
        for (i in 0 until 4_097) assertEquals(i / 32768f, result[i * 2], 0f)
    }

    @Test fun oversizedCodecBufferStopsAtCapacityThenRetriesTheSameBuffer() {
        val queue = PcmQueue()
        val converter = PcmNormalizer(48_000, 1, false, queue)
        val frames = PcmQueue.MAX_CHUNKS * PcmQueue.MAX_SAMPLES / 2 + 1024
        val input = pcm16(ShortArray(frames) { (it % 32768).toShort() })
        assertFalse(converter.consume(input, 123_000))
        assertEquals(PcmQueue.MAX_CHUNKS * PcmQueue.MAX_SAMPLES, input.position())
        val accepted = drain(queue)
        assertEquals(PcmQueue.MAX_CHUNKS * PcmQueue.MAX_SAMPLES, accepted.size)
        assertTrue(converter.consume(input, 123_000))
        assertEquals(1024 * 2, drain(queue).size)
        assertEquals(123_000L, converter.firstTimestampUs())
    }

    @Test fun closeClearsQueuedPcmAndPermanentlyRejectsTheOldGeneration() {
        val queue = PcmQueue()
        val converter = PcmNormalizer(44_100, 1, false, queue)
        assertTrue(converter.consume(pcm16(shortArrayOf(1, 2, 3)), 0))
        queue.close()
        assertNull(queue.poll())
        val later = pcm16(shortArrayOf(4, 5))
        assertFalse(converter.consume(later, 100))
        assertEquals(0, later.position())
        assertFalse(queue.offer(floatArrayOf(0f, 0f)))
        assertTrue(converter.finish())
    }

    @Test fun floatPcmAndSurroundDownmixNeverProduceNonFiniteOrClippingSamples() {
        val queue = PcmQueue()
        val converter = PcmNormalizer(48_000, 6, true, queue)
        val input = ByteBuffer.allocate(3 * 6 * 4).order(ByteOrder.LITTLE_ENDIAN)
        listOf(Float.NaN, Float.POSITIVE_INFINITY, -9f).forEach { value -> repeat(6) { input.putFloat(value) } }
        input.flip()
        assertTrue(converter.consume(input, 0))
        val result = drain(queue)
        assertTrue(result.all { it.isFinite() && it in -1f..1f })
        assertArrayEquals(floatArrayOf(0f, 0f, 0f, 0f, -1f, -1f), result, 0.00001f)
    }

    @Test fun prerollFramesBeforeRequestedPositionAreNeverEmittedIncludingOnRetry() {
        val queue = PcmQueue()
        val converter = PcmNormalizer(48_000, 1, false, queue, trimBeforeUs = 10_000)
        val input = pcm16(ShortArray(960) { it.toShort() })
        assertTrue(converter.consume(input, 0))
        val result = drain(queue)
        assertEquals(480 * 2, result.size)
        assertEquals(480f / 32768, result.first(), 0f)
        assertEquals(10_000L, converter.firstTimestampUs())
    }

    @Test fun incompleteFramesFailWithoutConsumingInput() {
        val queue = PcmQueue()
        val input = ByteBuffer.allocate(3)
        try {
            PcmNormalizer(48_000, 2, false, queue).consume(input, 0)
            fail("Expected incomplete frame rejection")
        } catch (_: IllegalArgumentException) { assertEquals(0, input.position()) }
    }

    @Test fun codecChannelMapIsAppliedBeforeDownmix() {
        val queue = PcmQueue()
        val converter = PcmNormalizer(48_000, 6, false, queue,
            outputChannels = intArrayOf(1, 0))
        assertTrue(converter.consume(pcm16(shortArrayOf(16384, -16384, 0, 0, 0, 0)), 0))
        assertArrayEquals(floatArrayOf(-.5f, .5f), drain(queue), 0f)
    }

    @Test fun queuedTimestampsFollowPolledAudioAcrossFormatChanges() {
        val queue = PcmQueue()
        assertTrue(queue.offer(FloatArray(96), 1_000_000))
        assertTrue(queue.offer(FloatArray(192), 1_001_000))
        assertNull(queue.positionUs())
        queue.poll()
        assertEquals(1_001_000L, queue.positionUs())
        queue.poll()
        assertEquals(1_003_000L, queue.positionUs())
        queue.clear()
        assertNull(queue.positionUs())
    }
}
