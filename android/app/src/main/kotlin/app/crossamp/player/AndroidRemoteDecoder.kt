// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import androidx.annotation.Keep
import androidx.media3.common.AudioAttributes
import androidx.media3.common.AuxEffectInfo
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.Metadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.RenderersFactory
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.metadata.MetadataRenderer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.extractor.metadata.icy.IcyInfo
import androidx.media3.exoplayer.DecoderReuseEvaluation
import java.io.IOException
import java.nio.ByteBuffer
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

/**
 * MediaCodec is only a decoder here. Rust owns the sole audio output, focus and media session.
 * JNI methods are nonblocking; each decoder owns its worker, queue and cancellation generation.
 */
@Keep
@UnstableApi
class AndroidRemoteDecoder private constructor(
    private val context: Context,
    private val url: String,
    private val requestedPositionMs: Long,
    private val live: Boolean,
) {
    private val queue = PcmQueue()
    private val cancelled = AtomicBoolean(false)
    private val released = AtomicBoolean(false)
    private val thread = HandlerThread("CrossAmpRemoteDecoder").apply { start() }
    private val handler = Handler(thread.looper)
    private var player: ExoPlayer? = null // worker thread only
    @Volatile private var terminalStatus = 0
    @Volatile private var sourceDurationMs = 0L
    @Volatile private var sourceSampleRate = 0
    @Volatile private var sourceChannels = 0
    @Volatile private var sourceBitrateKbps = 0
    @Volatile private var icyTitle: String? = null
    private val sink = PullAudioSink(queue, requestedPositionMs * 1000)

    init { handler.post { prepare() } }

    fun pollPcm(): FloatArray? = queue.poll()
    fun durationMs(): Long = sourceDurationMs
    fun sampleRate(): Int = sourceSampleRate
    fun channels(): Int = sourceChannels
    fun bitrateKbps(): Int = sourceBitrateKbps
    fun title(): String? = icyTitle
    /** 0 = preparing/active, 1 = drained EOF/cancelled, 2 = terminal failure. */
    fun status(): Int = terminalStatus

    /** No JNI caller waits for a codec, network operation or player release. */
    fun close() {
        if (!cancelled.compareAndSet(false, true)) return
        queue.close()
        if (terminalStatus == 0) terminalStatus = 1
        handler.post { releasePlayer() }
    }

    private fun fail() {
        if (cancelled.get()) return
        terminalStatus = 2
        cancelled.set(true)
        queue.close()
        handler.post { releasePlayer() }
    }

    private fun releasePlayer() {
        if (!released.compareAndSet(false, true)) return
        try { player?.release() } finally {
            player = null
            thread.quitSafely()
        }
    }

    private fun prepare() {
        if (cancelled.get()) { releasePlayer(); return }
        try {
            val uri = Uri.parse(url)
            requireHttpUri(uri)
            require(requestedPositionMs in 0..Long.MAX_VALUE / 1000)
            require(!live || requestedPositionMs == 0L)
            // The manual redirect path is bounded to 20 hops in pinned Media3 1.8.0 and
            // rejects every scheme other than http/https. TLS keeps platform verification.
            val httpFactory = DefaultHttpDataSource.Factory()
                .setUserAgent("CrossAmp/0.1")
                .setConnectTimeoutMs(8_000)
                .setReadTimeoutMs(8_000)
                .setAllowCrossProtocolRedirects(true)
                .setDefaultRequestProperties(mapOf("Icy-MetaData" to "1"))
            val dataSources = DataSource.Factory {
                HttpOnlyDataSource(httpFactory.createDataSource(), cancelled)
            }
            val mimeType = inferMimeType(uri, dataSources)
            if (cancelled.get()) { releasePlayer(); return }
            val loadErrors = object : DefaultLoadErrorHandlingPolicy(0) {
                override fun getRetryDelayMsFor(info: LoadErrorHandlingPolicy.LoadErrorInfo): Long =
                    C.TIME_UNSET
                override fun getFallbackSelectionFor(
                    options: LoadErrorHandlingPolicy.FallbackOptions,
                    info: LoadErrorHandlingPolicy.LoadErrorInfo,
                ): LoadErrorHandlingPolicy.FallbackSelection? = null
            }
            val sources = DefaultMediaSourceFactory(dataSources).setLoadErrorHandlingPolicy(loadErrors)
            val renderers = RenderersFactory { eventHandler, _, audioEvents, _, metadataOutput ->
                // No DefaultRenderersFactory: this array cannot instantiate a video renderer
                // or DefaultAudioSink. MetadataRenderer only reads timed ICY/ID3 metadata.
                arrayOf<Renderer>(
                    object : MediaCodecAudioRenderer(
                        context, MediaCodecSelector.DEFAULT, eventHandler, audioEvents, sink,
                    ) {
                        override fun onPositionReset(positionUs: Long, joining: Boolean) {
                            super.onPositionReset(positionUs, joining)
                            sink.rendererReset(positionUs - streamOffsetUs)
                        }
                    },
                    MetadataRenderer(metadataOutput, eventHandler.looper),
                )
            }
            val loadControl = DefaultLoadControl.Builder()
                .setBufferDurationsMs(2_000, 4_000, 250, 500)
                .setTargetBufferBytes(1024 * 1024)
                .setPrioritizeTimeOverSizeThresholds(false)
                .setBackBuffer(0, false)
                .build()
            val decoder = ExoPlayer.Builder(context, renderers)
                .setLooper(thread.looper)
                .setMediaSourceFactory(sources)
                .setLoadControl(loadControl)
                .setSeekParameters(SeekParameters.EXACT)
                .setHandleAudioBecomingNoisy(false)
                .build()
            player = decoder
            decoder.setAudioAttributes(AudioAttributes.DEFAULT, false)
            decoder.addAnalyticsListener(object : AnalyticsListener {
                override fun onAudioInputFormatChanged(eventTime: AnalyticsListener.EventTime,
                    format: Format, decoderReuseEvaluation: DecoderReuseEvaluation?) {
                    if (!cancelled.get()) updateSourceFormat(format)
                }
            })
            decoder.addListener(object : Player.Listener {
                override fun onPlayerError(error: PlaybackException) = fail()
                override fun onPlaybackStateChanged(state: Int) {
                    if (cancelled.get()) return
                    if (state == Player.STATE_ENDED) terminalStatus = 1
                    if (state == Player.STATE_READY && !decoder.currentTracks.groups.any {
                            it.type == C.TRACK_TYPE_AUDIO && it.isSelected
                        }) fail()
                }

                override fun onTimelineChanged(timeline: Timeline, reason: Int) {
                    if (cancelled.get() || timeline.isEmpty) return
                    val window = timeline.getWindow(0, Timeline.Window())
                    if (window.isPlaceholder) return
                    val finiteSeekable = !live && !window.isLive && !window.isDynamic &&
                        window.isSeekable && window.durationMs != C.TIME_UNSET && window.durationMs > 0
                    sourceDurationMs = if (finiteSeekable) window.durationMs else 0L
                    if (requestedPositionMs > 0 && (!finiteSeekable || requestedPositionMs >= window.durationMs)) {
                        fail()
                    } else {
                        sink.authorizeTimeline()
                        decoder.playWhenReady = true
                    }
                }

                override fun onTracksChanged(tracks: Tracks) {
                    if (cancelled.get()) return
                    for (group in tracks.groups) {
                        if (group.type != C.TRACK_TYPE_AUDIO) continue
                        for (i in 0 until group.length) if (group.isTrackSelected(i)) {
                            val format = group.getTrackFormat(i)
                            updateSourceFormat(format)
                        }
                    }
                }

                override fun onMetadata(metadata: Metadata) {
                    if (cancelled.get()) return
                    for (i in 0 until metadata.length()) {
                        val entry = metadata[i]
                        if (entry is IcyInfo) icyTitle = sanitizeTitle(entry.title)
                    }
                }
            })
            // The pending initial seek is resolved against the actual source timeline. The
            // sink stays blocked until the timeline is seekable AND the renderer resets there.
            val item = androidx.media3.common.MediaItem.Builder().setUri(uri).apply {
                if (mimeType != null) setMimeType(mimeType)
            }.build()
            decoder.setMediaItem(item, requestedPositionMs)
            decoder.prepare()
        } catch (_: Exception) {
            fail()
        }
    }

    private fun updateSourceFormat(format: Format) {
        if (format.sampleRate > 0) sourceSampleRate = format.sampleRate
        if (format.channelCount > 0) sourceChannels = format.channelCount
        val bitrate = if (format.averageBitrate > 0) format.averageBitrate else format.peakBitrate
        sourceBitrateKbps = if (bitrate > 0) bitrate / 1000 else 0
    }

    private fun inferMimeType(uri: Uri, factory: DataSource.Factory): String? {
        val path = uri.path.orEmpty().lowercase(Locale.ROOT)
        if (path.endsWith(".m3u8")) return MimeTypes.APPLICATION_M3U8
        if (listOf(".mp3", ".aac", ".m4a", ".mp4", ".ogg", ".opus", ".flac", ".wav")
                .any { path.endsWith(it) }) return null
        // HEAD avoids downloading a stream merely to choose HLS for extensionless endpoints.
        // Servers without HEAD support fall back to the progressive extractor sniffers.
        val probe = factory.createDataSource()
        return try {
            probe.open(DataSpec.Builder().setUri(uri).setHttpMethod(DataSpec.HTTP_METHOD_HEAD).build())
            val type = probe.responseHeaders.entries.firstOrNull {
                it.key.equals("Content-Type", ignoreCase = true)
            }?.value?.firstOrNull()?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)
            if (type == "application/vnd.apple.mpegurl" || type == "application/x-mpegurl" ||
                type == "audio/mpegurl" || type == "audio/x-mpegurl") MimeTypes.APPLICATION_M3U8
            else null
        } catch (_: IOException) {
            null
        } finally {
            try { probe.close() } catch (_: IOException) { }
        }
    }

    private class HttpOnlyDataSource(
        private val delegate: DataSource,
        private val cancelled: AtomicBoolean,
    ) : DataSource {
        override fun open(dataSpec: DataSpec): Long {
            if (cancelled.get()) throw IOException("Decoder cancelled")
            requireHttpUri(dataSpec.uri)
            return delegate.open(dataSpec)
        }
        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (cancelled.get()) throw IOException("Decoder cancelled")
            return delegate.read(buffer, offset, length)
        }
        override fun close() = delegate.close()
        override fun getUri(): Uri? = delegate.uri
        override fun getResponseHeaders(): Map<String, List<String>> = delegate.responseHeaders
        override fun addTransferListener(listener: TransferListener) = delegate.addTransferListener(listener)
    }

    private class PullAudioSink(private val queue: PcmQueue, private val seekUs: Long) : AudioSink {
        private var format: Format? = null
        private var normalizer: PcmNormalizer? = null
        private var channelMap: IntArray? = null
        private var ended = false
        @Volatile private var timelineAuthorized = false
        @Volatile private var resetAtTarget = seekUs == 0L
        private var streamOffsetUs = 0L

        fun authorizeTimeline() { timelineAuthorized = true }
        fun rendererReset(positionUs: Long) { resetAtTarget = positionUs >= seekUs }
        override fun setListener(listener: AudioSink.Listener) { }
        override fun supportsFormat(format: Format): Boolean =
            format.sampleMimeType == MimeTypes.AUDIO_RAW &&
                (format.pcmEncoding == C.ENCODING_PCM_16BIT || format.pcmEncoding == C.ENCODING_PCM_FLOAT)
        override fun getFormatSupport(format: Format): Int = if (supportsFormat(format))
            AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY else AudioSink.SINK_FORMAT_UNSUPPORTED
        override fun configure(inputFormat: Format, specifiedBufferSize: Int, outputChannels: IntArray?) {
            if (!supportsFormat(inputFormat)) throw AudioSink.ConfigurationException("Unsupported PCM", inputFormat)
            try {
                format = inputFormat
                channelMap = outputChannels?.clone()
                resetNormalizer()
            } catch (error: IllegalArgumentException) {
                throw AudioSink.ConfigurationException(error, inputFormat)
            }
        }
        private fun resetNormalizer() {
            normalizer = format?.let { PcmNormalizer(it.sampleRate, it.channelCount,
                it.pcmEncoding == C.ENCODING_PCM_FLOAT, queue, seekUs, channelMap) }
            ended = false
        }
        override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
            if (queue.isClosed() || !timelineAuthorized || !resetAtTarget) return false
            return try {
                normalizer?.consume(buffer, presentationTimeUs - streamOffsetUs) ?: false
            } catch (_: IllegalArgumentException) {
                throw AudioSink.WriteException(-1, requireNotNull(format), false)
            }
        }
        override fun getCurrentPositionUs(sourceEnded: Boolean): Long =
            (queue.positionUs() ?: normalizer?.firstTimestampUs())?.plus(streamOffsetUs)
                ?: AudioSink.CURRENT_POSITION_NOT_SET
        override fun setOutputStreamOffsetUs(outputStreamOffsetUs: Long) { streamOffsetUs = outputStreamOffsetUs }
        override fun playToEndOfStream() { ended = normalizer?.finish() ?: true }
        override fun isEnded(): Boolean = ended && queue.isEmpty()
        override fun hasPendingData(): Boolean = !queue.isEmpty()
        override fun flush() { queue.clear(); resetNormalizer() }
        override fun reset() = flush()
        override fun play() { }
        override fun pause() { }
        override fun handleDiscontinuity() { }
        override fun setPlaybackParameters(playbackParameters: PlaybackParameters) { }
        override fun getPlaybackParameters(): PlaybackParameters = PlaybackParameters.DEFAULT
        override fun setSkipSilenceEnabled(skipSilenceEnabled: Boolean) { }
        override fun getSkipSilenceEnabled(): Boolean = false
        override fun setAudioAttributes(audioAttributes: AudioAttributes) { }
        override fun getAudioAttributes(): AudioAttributes? = null
        override fun setAudioSessionId(audioSessionId: Int) { }
        override fun setAuxEffectInfo(auxEffectInfo: AuxEffectInfo) { }
        override fun getAudioTrackBufferSizeUs(): Long = C.TIME_UNSET
        override fun enableTunnelingV21() { }
        override fun disableTunneling() { }
        override fun setVolume(volume: Float) { }
    }

    companion object {
        @JvmStatic fun start(context: Context, url: String, positionMs: Long, live: Boolean): AndroidRemoteDecoder =
            AndroidRemoteDecoder(context.applicationContext, url, positionMs, live)

        internal fun sanitizeTitle(title: String?): String? {
            if (title == null) return null
            val result = StringBuilder()
            val codePoints = title.codePoints().iterator()
            while (codePoints.hasNext()) {
                val point = codePoints.nextInt()
                if (Character.isISOControl(point) || Character.getType(point) == Character.FORMAT.toInt() ||
                    point in 0xD800..0xDFFF) continue
                if (result.length + Character.charCount(point) > 512) break
                result.appendCodePoint(point)
            }
            return result.toString().trim().takeIf { it.isNotEmpty() }
        }

        private fun requireHttpUri(uri: Uri) {
            val scheme = uri.scheme?.lowercase(Locale.ROOT)
            if ((scheme != "http" && scheme != "https") || uri.host.isNullOrBlank())
                throw IOException("Remote media requires an HTTP(S) URL")
        }
    }
}
