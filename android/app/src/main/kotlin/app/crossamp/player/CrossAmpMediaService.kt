// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

package app.crossamp.player

import android.app.*
import android.content.*
import android.media.*
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.*
import java.util.concurrent.Executors

/** One OS request, even when the foreground mic starts before Play or spans Pause.
 * The service and Activity release only their own interest. Main thread only. */
internal object AndroidAudioFocus {
    private var request: AudioFocusRequest? = null
    private var playback: ((Int) -> Unit)? = null
    private var microphone: (() -> Unit)? = null
    private var granted = false

    fun forPlayback(audio: AudioManager, onChange: (Int) -> Unit): Boolean {
        if (!acquire(audio)) return false
        playback = onChange
        return true
    }

    fun forMic(audio: AudioManager, onLoss: () -> Unit): Boolean {
        // A mic start must not steal focus while playback waits out a call.
        if (playback != null && !granted) return false
        if (!acquire(audio)) return false
        microphone = onLoss
        return true
    }

    private fun acquire(audio: AudioManager): Boolean {
        if (granted) return true
        val current = request ?: createRequest().also { request = it }
        granted = audio.requestAudioFocus(current) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        return granted
    }

    private fun createRequest(): AudioFocusRequest {
        lateinit var current: AudioFocusRequest
        current = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            // Music keeps its source clock while Android ducks notifications.
            .setWillPauseWhenDucked(false)
            .setOnAudioFocusChangeListener({ change ->
                if (request === current) {
                    if (change != AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK) {
                        granted = change == AudioManager.AUDIOFOCUS_GAIN
                    }
                    if (change < 0) microphone?.invoke()
                    playback?.invoke(change)
                }
            }, Handler(Looper.getMainLooper())).build()
        return current
    }

    fun releasePlayback(audio: AudioManager) { playback = null; releaseIfIdle(audio) }
    fun releaseMic(audio: AudioManager) { microphone = null; releaseIfIdle(audio) }

    private fun releaseIfIdle(audio: AudioManager) {
        if (playback != null || microphone != null) return
        val old = request ?: return
        request = null
        granted = false
        audio.abandonAudioFocusRequest(old)
    }
}

/** Main-thread state; a permit belongs to one start and one service lifetime. */
internal class PlaybackStartGate {
    companion object { private var nextPermit = 0L }
    private var pending: Long? = null
    var hasFocus = false
        private set
    val preparing get() = pending != null
    fun focusResult(granted: Boolean) { hasFocus = granted }
    fun begin(): Long {
        check(hasFocus)
        return (++nextPermit).also { pending = it }
    }
    fun accepts(permit: Long): Boolean = pending == permit && hasFocus
    fun finish(permit: Long): Boolean {
        val accepted = accepts(permit)
        if (pending == permit) pending = null
        return accepted
    }
    fun cancel() { pending = null }
    fun invalidate() { pending = null; hasFocus = false }
    fun acceptsSnapshot(status: String): Boolean = status != "playing" || hasFocus
    fun canReleaseForIdle(): Boolean = !preparing
    fun needsPause(playing: Boolean): Boolean = playing || preparing
}

/** Platform session only: decoding/mixing remains in the existing Rust owner. */
class CrossAmpMediaService : Service() {
    companion object {
        var instance: CrossAmpMediaService? = null
            private set
        private val waiting = mutableListOf<(Long?) -> Unit>()
        // The engine/owner survives Service recreation. Its pause lane must too:
        // the next prepare barrier drains even a destroyed service's old pause.
        private val worker = Executors.newSingleThreadExecutor()
        private const val CHANNEL = "crossamp_playback"
        private const val NOTIFICATION = 1
        fun hasActiveSession(): Boolean = instance?.session?.isActive == true
        fun expireSleepTimer(app: CrossAmpApplication) {
            val active = instance
            if (active != null) active.interrupt("stop", force = true)
            else {
                // Application/engine lifetime outlasts a paused/retired service.
                worker.execute { try { NativeAudio.pause() } catch (_: Exception) {} }
                app.mediaCommand("stop")
            }
        }
        fun prepare(context: Context, resumeTicket: Long? = null, complete: (Long?) -> Unit) {
            instance?.let {
                // System/headset Play can arrive while the paused Activity is
                // hidden. API35 focus requires foreground promotion first.
                it.preparePlayback(complete, resumeTicket)
                return
            }
            if (resumeTicket != null) { complete(null); return }
            waiting.add(complete)
            try { context.startForegroundService(Intent(context, CrossAmpMediaService::class.java)) }
            catch (e: Exception) { waiting.remove(complete); throw e }
        }
        fun update(context: Context, data: Map<*, *>) { instance?.updateState(data) }
    }
    private val app get() = application as CrossAmpApplication
    private lateinit var audio: AudioManager
    private lateinit var session: MediaSession
    private lateinit var wake: PowerManager.WakeLock
    private val main = Handler(Looper.getMainLooper())
    private val gate = PlaybackStartGate()
    private val focusRecovery = AudioFocusRecovery()
    private var playing = false
    private var title = "CrossAmp"
    private var subtitle: String? = null
    private var canSeek = false
    private var canNext = true
    private var canPrevious = true
    private var position = 0L
    private var playbackData: Map<String, Any?> = emptyMap()
    private val retire = Runnable { if (!playing) { stopForeground(STOP_FOREGROUND_REMOVE); stopSelf() } }
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) { interrupt() }
    }
    private val routes = object : AudioDeviceCallback() {
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
            if (removed.any { it.isSink }) interrupt()
        }
    }
    override fun onCreate() {
        super.onCreate()
        instance = this
        audio = app.getSystemService(AudioManager::class.java)
        wake = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "CrossAmp:playback")
        session = MediaSession(this, "CrossAmp")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() { app.mediaCommand("play") }
            override fun onPause() { app.mediaCommand("pause") }
            override fun onStop() { app.mediaCommand("stop") }
            override fun onSkipToNext() { if (canNext) app.mediaCommand("next") }
            override fun onSkipToPrevious() { if (canPrevious) app.mediaCommand("previous") }
            override fun onSeekTo(pos: Long) { if (canSeek) app.mediaCommand("seek", mapOf("ms" to pos.coerceAtLeast(0))) }
        }, main)
        session.setPlaybackToLocal(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
        session.isActive = true
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Music playback", NotificationManager.IMPORTANCE_LOW))
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), RECEIVER_NOT_EXPORTED)
        else @Suppress("DEPRECATION") registerReceiver(noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        audio.registerAudioDeviceCallback(routes, main)
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTIFICATION, notification())
        val callbacks = waiting.toList()
        waiting.clear()
        if (callbacks.isNotEmpty()) {
            callbacks.forEach { preparePlayback(it) }
        }
        intent?.getStringExtra("op")?.let { app.mediaCommand(it) }
        return START_NOT_STICKY
    }
    private fun focusChanged(change: Int) {
        if (instance !== this) return
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> {
                gate.focusResult(true)
                resumeAfterFocus(focusRecovery.gain())
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> pauseForFocus()
            AudioManager.AUDIOFOCUS_LOSS -> interrupt()
        }
    }
    fun acquireFocus(): Boolean {
        main.removeCallbacks(retire)
        if (!gate.hasFocus) gate.focusResult(AndroidAudioFocus.forPlayback(audio, ::focusChanged))
        return gate.hasFocus
    }
    fun releaseFocus() {
        focusRecovery.cancel()
        AndroidAudioFocus.releasePlayback(audio)
        gate.invalidate()
    }
    private fun preparePlayback(complete: (Long?) -> Unit, resumeTicket: Long? = null) {
        if (app.system.expireIfDue()) { complete(null); return }
        if (resumeTicket != null) {
            if (!focusRecovery.claim(resumeTicket)) { complete(null); return }
        } else focusRecovery.cancel() // An explicit start supersedes recovery.
        startForeground(NOTIFICATION, notification())
        if (!acquireFocus()) {
            releaseFocus()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            complete(null)
            return
        }
        val permit = gate.begin()
        // Native pause is synchronous on this lane. An earlier interrupt cannot
        // arrive after Dart starts the newly authorized native action.
        worker.execute {
            main.post { complete(if (instance === this && gate.accepts(permit)) permit else null) }
        }
    }
    fun finishPlayback(permit: Long, data: Map<*, *>): Boolean {
        app.system.expireIfDue()
        if (!gate.finish(permit)) return false
        updateState(data)
        return true
    }
    fun cancelPlayback(data: Map<*, *>) {
        // Called only after the serialized owner confirms Pause/Stop succeeded.
        gate.cancel()
        val ticket = (data["focusPauseTicket"] as? Number)?.toLong()
        if (ticket == null) focusRecovery.cancel()
        updateState(data.filterKeys { it != "focusPauseTicket" })
        if (ticket != null) resumeAfterFocus(focusRecovery.confirmPause(ticket))
    }
    fun cancelFocusRecovery() { focusRecovery.cancel() }
    private fun resumeAfterFocus(ticket: Long?) {
        if (ticket != null) app.mediaCommand("focusResume", mapOf("ticket" to ticket))
    }
    private fun pauseForFocus() {
        if (!gate.needsPause(playing) && !focusRecovery.waiting) { interrupt(); return }
        val ticket = focusRecovery.transientLoss()
        // Keep the request registered: abandoning it loses the eventual Gain.
        gate.invalidate()
        updateState(playbackData + mapOf("status" to "paused"))
        worker.execute { try { NativeAudio.pause() } catch (_: Exception) {} }
        app.mediaCommand("focusPause", mapOf("ticket" to ticket))
    }
    private fun interrupt(op: String = "pause", force: Boolean = false) {
        val mustPause = gate.needsPause(playing)
        releaseFocus()
        if (!mustPause && !force) return
        updateState(playbackData + mapOf("status" to "paused"))
        // Pause promptly even when Dart is busy importing or building a view.
        worker.execute {
            try { NativeAudio.pause() } catch (_: Exception) { /* Dart reports the owner state. */ }
        }
        // Queue behind the current Dart action now, before a later explicit Play.
        // Its invalid permit also rolls back any start that completes after loss.
        app.mediaCommand(op)
    }
    private fun updateState(data: Map<*, *>) {
        app.system.expireIfDue()
        val status = data["status"] as? String ?: "stopped"
        // A controller notification/poll can still carry a pre-interrupt snapshot.
        // Only prepare/finish may authorize a new playing state.
        if (!gate.acceptsSnapshot(status)) return
        if (status == "playing" && focusRecovery.waiting) return
        val snapshot = SystemPlayback.from(data)
        title = snapshot.title
        subtitle = snapshot.subtitle
        canSeek = snapshot.canSeek
        canNext = snapshot.canNext
        canPrevious = snapshot.canPrevious
        position = snapshot.positionMs
        playbackData = data.entries.associate { it.key.toString() to it.value }
        playing = status == "playing"
        if (playing || status == "paused") main.removeCallbacks(retire)
        val state = when (status) {
            "playing" -> PlaybackState.STATE_PLAYING
            "paused" -> PlaybackState.STATE_PAUSED
            else -> PlaybackState.STATE_STOPPED
        }
        var actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_STOP or PlaybackState.ACTION_PLAY_PAUSE
        if (canNext) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        if (canPrevious) actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        if (canSeek) actions = actions or PlaybackState.ACTION_SEEK_TO
        session.setPlaybackState(PlaybackState.Builder().setActions(actions)
            .setState(state, position, if (playing) 1f else 0f, SystemClock.elapsedRealtime()).build())
        val metadata = MediaMetadata.Builder().putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, title)
        subtitle?.let { metadata.putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, it) }
        snapshot.artist?.let { metadata.putString(MediaMetadata.METADATA_KEY_ARTIST, it) }
        snapshot.album?.let { metadata.putString(MediaMetadata.METADATA_KEY_ALBUM, it) }
        snapshot.mediaId?.let { metadata.putString(MediaMetadata.METADATA_KEY_MEDIA_ID, it) }
        snapshot.durationMs?.let { metadata.putLong(MediaMetadata.METADATA_KEY_DURATION, it) }
        session.setMetadata(metadata.build())
        if (playing) {
            if (!wake.isHeld) wake.acquire()
            startForeground(NOTIFICATION, notification())
        } else {
            if (wake.isHeld) wake.release()
            // A stopped/paused snapshot predating the pending start cannot revoke
            // its focus or demote its foreground service before finishPlayback.
            if (!gate.canReleaseForIdle()) return
            if (status == "paused" && focusRecovery.waiting) {
                // Retain the foreground service while a call owns focus. API35
                // can then authorize recovery even with the Activity hidden.
                getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification())
                return
            }
            releaseFocus()
            if (status == "paused") {
                getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification())
                stopForeground(STOP_FOREGROUND_DETACH)
            } else if (!main.hasCallbacks(retire)) { main.postDelayed(retire, 500) }
        }
    }
    private fun action(op: String): PendingIntent = PendingIntent.getForegroundService(this, op.hashCode(),
        Intent(this, CrossAmpMediaService::class.java).putExtra("op", op), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    private fun notification(): Notification {
        val launch = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder = Notification.Builder(this, CHANNEL).setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title).setContentText(subtitle ?: "CrossAmp").setContentIntent(launch).setOnlyAlertOnce(true)
            .setOngoing(playing).setVisibility(Notification.VISIBILITY_PUBLIC)
        var compactCount = 1
        if (canPrevious) {
            builder.addAction(Notification.Action.Builder(android.R.drawable.ic_media_previous, "Previous", action("previous")).build())
            compactCount++
        }
        builder.addAction(Notification.Action.Builder(if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
            if (playing) "Pause" else "Play", action(if (playing) "pause" else "play")).build())
        if (canNext) {
            builder.addAction(Notification.Action.Builder(android.R.drawable.ic_media_next, "Next", action("next")).build())
            compactCount++
        }
        builder.addAction(Notification.Action.Builder(android.R.drawable.ic_menu_close_clear_cancel, "Stop", action("stop")).build())
        return builder.setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken)
            .setShowActionsInCompactView(*IntArray(compactCount) { it })).build()
    }
    override fun onTaskRemoved(rootIntent: Intent?) { interrupt(); stopSelf() }
    override fun onDestroy() {
        main.removeCallbacks(retire)
        if (gate.needsPause(playing)) interrupt()
        instance = null
        releaseFocus()
        if (wake.isHeld) wake.release()
        audio.unregisterAudioDeviceCallback(routes)
        unregisterReceiver(noisy)
        session.release()
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null
}
