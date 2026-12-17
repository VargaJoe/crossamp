// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

/** One transient loss may resume once, after both focus and confirmed Pause.
 * User transport, permanent loss, noisy routes and teardown revoke the ticket. */
internal class AudioFocusRecovery {
    companion object { private var nextTicket = 0L }
    private var ticket: Long? = null
    private var paused = false
    private var focused = false
    private var dispatched = false
    val waiting get() = ticket != null

    fun transientLoss(): Long {
        val current = ++nextTicket
        ticket = current
        paused = false
        focused = false
        dispatched = false
        return current
    }
    fun gain(): Long? { focused = true; return ready() }
    fun confirmPause(value: Long): Long? {
        if (ticket != value) return null
        paused = true
        return ready()
    }
    private fun ready(): Long? {
        if (!paused || !focused || dispatched) return null
        return ticket?.also { dispatched = true }
    }
    fun claim(value: Long): Boolean {
        if (ticket != value || !paused || !focused || !dispatched) return false
        cancel()
        return true
    }
    fun cancel() { ticket = null; paused = false; focused = false; dispatched = false }
}
