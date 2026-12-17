// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

/** Process-local deadline. Wall-clock changes cannot postpone its expiry. */
internal class SleepDeadline {
    private var deadlineElapsedMs: Long? = null
    var deadlineEpochMs: Long? = null
        private set

    fun set(durationMs: Long, elapsedMs: Long, epochMs: Long) {
        require(durationMs > 0) { "Sleep duration must be positive" }
        val monotonic = Math.addExact(elapsedMs, durationMs)
        val display = Math.addExact(epochMs, durationMs)
        deadlineElapsedMs = monotonic
        deadlineEpochMs = display
    }

    fun remaining(elapsedMs: Long): Long? = deadlineElapsedMs?.let { (it - elapsedMs).coerceAtLeast(0) }

    /** Clears before dispatch so reentrant state updates can never expire twice. */
    fun consumeIfDue(elapsedMs: Long): Boolean {
        if (remaining(elapsedMs) != 0L) return false
        cancel()
        return true
    }

    fun cancel() { deadlineElapsedMs = null; deadlineEpochMs = null }
}
