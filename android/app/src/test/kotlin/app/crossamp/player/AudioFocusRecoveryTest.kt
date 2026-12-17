package app.crossamp.player

import org.junit.Assert.*
import org.junit.Test

class AudioFocusRecoveryTest {
    @Test fun gainWaitsForConfirmedPauseAndResumesOnlyOnce() {
        val state = AudioFocusRecovery()
        val ticket = state.transientLoss()
        assertNull(state.gain())
        assertEquals(ticket, state.confirmPause(ticket))
        assertNull(state.gain())
        assertNull(state.confirmPause(ticket))
        assertTrue(state.claim(ticket))
        assertFalse(state.claim(ticket))
        assertFalse(state.waiting)
    }
    @Test fun confirmedPauseWaitsForGain() {
        val state = AudioFocusRecovery()
        val ticket = state.transientLoss()
        assertNull(state.confirmPause(ticket))
        assertEquals(ticket, state.gain())
        assertTrue(state.claim(ticket))
    }
    @Test fun userTransportCancelsQueuedResume() {
        val state = AudioFocusRecovery()
        val ticket = state.transientLoss()
        state.confirmPause(ticket)
        assertEquals(ticket, state.gain())
        state.cancel()
        assertFalse(state.claim(ticket))
        assertNull(state.gain())
    }
    @Test fun userPauseBeforeGainCannotAutoResume() {
        val state = AudioFocusRecovery()
        val ticket = state.transientLoss()
        state.cancel()
        assertNull(state.confirmPause(ticket))
        assertNull(state.gain())
        assertFalse(state.claim(ticket))
    }
    @Test fun renewedLossInvalidatesAlreadyDispatchedResume() {
        val state = AudioFocusRecovery()
        val old = state.transientLoss()
        state.confirmPause(old)
        assertEquals(old, state.gain())
        val current = state.transientLoss()
        assertFalse(state.claim(old))
        assertNull(state.confirmPause(old))
        assertNull(state.gain())
        assertEquals(current, state.confirmPause(current))
        assertTrue(state.claim(current))
    }
    @Test fun replacementServiceRejectsOldTicket() {
        val old = AudioFocusRecovery()
        val ticket = old.transientLoss()
        old.confirmPause(ticket)
        old.gain()
        old.cancel()
        val replacement = AudioFocusRecovery()
        val current = replacement.transientLoss()
        assertNotEquals(ticket, current)
        replacement.confirmPause(current)
        replacement.gain()
        assertFalse(replacement.claim(ticket))
        assertTrue(replacement.claim(current))
    }
}
