// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.ArrayDeque
import kotlin.math.ceil

/** A bounded pull queue. Closing it is synchronous and permanently rejects later producers. */
internal class PcmQueue {
    private data class Chunk(val samples: FloatArray, val timestampUs: Long?)
    private val chunks = ArrayDeque<Chunk>()
    private var closed = false
    private var consumedTimestampUs: Long? = null
    var consumedFrames: Long = 0
        private set

    @Synchronized fun offer(chunk: FloatArray, timestampUs: Long? = null): Boolean {
        require(chunk.isNotEmpty() && chunk.size <= MAX_SAMPLES && chunk.size % 2 == 0)
        if (closed || chunks.size == MAX_CHUNKS) return false
        chunks.addLast(Chunk(chunk, timestampUs))
        return true
    }

    @Synchronized fun poll(): FloatArray? {
        if (closed) return null
        val chunk = chunks.pollFirst() ?: return null
        consumedFrames += chunk.samples.size / 2
        consumedTimestampUs = chunk.timestampUs?.plus(chunk.samples.size.toLong() / 2 * 1_000_000 / OUTPUT_RATE)
        return chunk.samples
    }

    @Synchronized fun hasRoom(): Boolean = !closed && chunks.size < MAX_CHUNKS
    @Synchronized fun isEmpty(): Boolean = chunks.isEmpty()
    @Synchronized fun isClosed(): Boolean = closed
    @Synchronized fun framesRead(): Long = consumedFrames
    @Synchronized fun positionUs(): Long? = consumedTimestampUs
    @Synchronized fun clear() { chunks.clear(); consumedFrames = 0; consumedTimestampUs = null }
    @Synchronized fun close() { closed = true; clear() }

    companion object {
        const val MAX_CHUNKS = 16
        const val MAX_SAMPLES = 4096
        const val OUTPUT_RATE = 48_000
    }
}

/**
 * Streaming PCM16/float -> 48 kHz stereo. Resampling phase survives codec buffer boundaries.
 * Backpressure stops before reading a source frame whose output cannot fit in the queue.
 * All methods except queue.poll/close are called on ExoPlayer's playback thread.
 */
internal class PcmNormalizer(
    val sampleRate: Int,
    val channelCount: Int,
    private val floatPcm: Boolean,
    private val queue: PcmQueue,
    private val trimBeforeUs: Long = 0,
    private val outputChannels: IntArray? = null,
) {
    init {
        require(sampleRate in 8_000..192_000)
        require(channelCount in 1..8)
        require(outputChannels == null || (outputChannels.size in 1..8 &&
            outputChannels.all { it in 0 until channelCount }))
    }

    private val frameBytes = channelCount * if (floatPcm) 4 else 2
    private var inputFrames = 0L
    private var outputFrames = 0L
    private var previousLeft = 0f
    private var previousRight = 0f
    private var activeBuffer: ByteBuffer? = null
    private var initialBufferPosition = 0
    private var firstTimestampUs: Long? = null
    private val channels = FloatArray(channelCount)
    private val mappedChannels = outputChannels?.let { FloatArray(it.size) }

    fun firstTimestampUs(): Long? = firstTimestampUs

    /** True only when the buffer has been completely accepted. */
    fun consume(buffer: ByteBuffer, presentationTimeUs: Long): Boolean {
        if (queue.isClosed()) return false
        require(buffer.remaining() % frameBytes == 0) { "Incomplete decoded PCM frame" }
        if (activeBuffer !== buffer) {
            activeBuffer = buffer
            initialBufferPosition = buffer.position()
        }
        buffer.order(ByteOrder.LITTLE_ENDIAN)
        var chunk = FloatArray(PcmQueue.MAX_SAMPLES)
        var used = 0
        var chunkStartFrame = outputFrames

        fun flushChunk() {
            if (used > 0) {
                // There is one producer. A consumer can only create more capacity.
                queue.offer(if (used == chunk.size) chunk else chunk.copyOf(used),
                    firstTimestampUs?.plus(chunkStartFrame * 1_000_000 / PcmQueue.OUTPUT_RATE))
                chunk = FloatArray(PcmQueue.MAX_SAMPLES)
                used = 0
                chunkStartFrame = outputFrames
            }
        }

        while (buffer.hasRemaining()) {
            if (queue.isClosed()) return false
            val bufferFrame = (buffer.position() - initialBufferPosition) / frameBytes
            val frameTimeUs = presentationTimeUs + bufferFrame.toLong() * 1_000_000 / sampleRate
            if (frameTimeUs < trimBeforeUs) {
                buffer.position(buffer.position() + frameBytes)
                continue
            }
            val totalOutputThroughFrame = inputFrames * PcmQueue.OUTPUT_RATE / sampleRate + 1
            val samplesNeeded = ((totalOutputThroughFrame - outputFrames) * 2).toInt()
            if (used + samplesNeeded > chunk.size) flushChunk()
            if (!queue.hasRoom()) {
                // The rejected frame and the resampling phase are untouched.
                return false
            }
            if (firstTimestampUs == null) firstTimestampUs = frameTimeUs
            for (i in channels.indices) {
                val sample = if (floatPcm) buffer.float else buffer.short / 32768f
                channels[i] = if (sample.isFinite()) sample.coerceIn(-1f, 1f) else 0f
            }
            val mixedChannels = mappedChannels?.also { mapped ->
                outputChannels!!.forEachIndexed { i, source -> mapped[i] = channels[source] }
            } ?: channels
            val (left, right) = downmix(mixedChannels)
            while (outputFrames < totalOutputThroughFrame) {
                val fraction = if (inputFrames == 0L) 1f else
                    (outputFrames * sampleRate - (inputFrames - 1) * PcmQueue.OUTPUT_RATE)
                        .toFloat() / PcmQueue.OUTPUT_RATE
                chunk[used++] = previousLeft + (left - previousLeft) * fraction
                chunk[used++] = previousRight + (right - previousRight) * fraction
                outputFrames++
            }
            previousLeft = left
            previousRight = right
            inputFrames++
        }
        flushChunk()
        activeBuffer = null
        return true
    }

    /** Extends the last sample only to the exact input duration, never a whole extra frame. */
    fun finish(): Boolean {
        if (queue.isClosed()) return true
        val targetFrames = ceil(inputFrames.toDouble() * PcmQueue.OUTPUT_RATE / sampleRate).toLong()
        val remaining = (targetFrames - outputFrames).toInt()
        if (remaining == 0) return true
        if (!queue.hasRoom()) return false
        val tail = FloatArray(remaining * 2)
        for (i in 0 until remaining) {
            tail[i * 2] = previousLeft
            tail[i * 2 + 1] = previousRight
        }
        if (!queue.offer(tail, firstTimestampUs?.plus(outputFrames * 1_000_000 / PcmQueue.OUTPUT_RATE)))
            return queue.isClosed()
        outputFrames = targetFrames
        return true
    }

    private fun downmix(c: FloatArray): Pair<Float, Float> {
        if (c.size == 1) return c[0] to c[0]
        if (c.size == 2) return c[0] to c[1]
        var left = c[0]
        var right = c[1]
        var leftWeight = 1f
        var rightWeight = 1f
        fun add(index: Int, l: Float, r: Float) {
            left += c[index] * l; right += c[index] * r
            leftWeight += l; rightWeight += r
        }
        // Android's interleaved channel order: FL FR [FC LFE] [BL BR] [SL SR].
        when (c.size) {
            3 -> add(2, .7071f, .7071f)
            4 -> { add(2, .7071f, 0f); add(3, 0f, .7071f) }
            5 -> { add(2, .7071f, .7071f); add(3, .7071f, 0f); add(4, 0f, .7071f) }
            else -> {
                add(2, .7071f, .7071f); add(3, .5f, .5f)
                if (c.size == 7) {
                    add(4, .5f, .5f); add(5, .7071f, 0f); add(6, 0f, .7071f)
                } else {
                    for (i in 4 until c.size) add(i, if (i % 2 == 0) .7071f else 0f,
                        if (i % 2 == 1) .7071f else 0f)
                }
            }
        }
        return (left / leftWeight).coerceIn(-1f, 1f) to (right / rightWeight).coerceIn(-1f, 1f)
    }
}
