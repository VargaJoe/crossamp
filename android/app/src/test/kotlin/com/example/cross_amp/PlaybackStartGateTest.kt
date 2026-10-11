package com.example.cross_amp

import org.junit.Assert.*
import org.junit.Test

class PlaybackStartGateTest {
    @Test fun focusLossDuringStoppedStartRejectsItsCompletedPlayback() {
        val gate = PlaybackStartGate()
        gate.focusResult(true)
        val permit = gate.begin()
        // Loss arrives after Prepare but before the decoder's eventual Play.
        gate.invalidate()
        assertFalse(gate.finish(permit))
        assertFalse(gate.acceptsSnapshot("playing"))
        assertTrue(gate.acceptsSnapshot("paused"))
    }

    @Test fun preStartIdleSnapshotCannotRevokeThePendingFocus() {
        for (status in listOf("stopped", "paused")) {
            val gate = PlaybackStartGate()
            gate.focusResult(true)
            val permit = gate.begin()
            assertTrue(gate.acceptsSnapshot(status))
            assertFalse(gate.canReleaseForIdle())
            assertTrue(gate.finish(permit))
            assertTrue(gate.acceptsSnapshot("playing"))
        }
    }

    @Test fun oldCompletionCannotConsumeALaterExplicitPlayPermit() {
        val gate = PlaybackStartGate()
        gate.focusResult(true)
        val old = gate.begin()
        gate.invalidate()
        gate.focusResult(true)
        val current = gate.begin()
        assertFalse(gate.finish(old))
        assertTrue(gate.finish(current))
        assertFalse(gate.finish(current))
    }

    @Test fun aDestroyedServicesPermitCannotAuthorizeItsReplacement() {
        val old = PlaybackStartGate()
        old.focusResult(true)
        val oldPermit = old.begin()
        // Teardown must drain a native pause even though the last published
        // state is stopped/paused and this start has not reached Play yet.
        assertTrue(old.needsPause(playing = false))
        old.invalidate()
        val replacement = PlaybackStartGate()
        replacement.focusResult(true)
        val newPermit = replacement.begin()
        assertNotEquals(oldPermit, newPermit)
        assertFalse(replacement.finish(oldPermit))
        assertTrue(replacement.finish(newPermit))
    }

    @Test fun failedNextWithTheCurrentOwnerStillPlayingKeepsItsFocus() {
        val gate = PlaybackStartGate()
        gate.focusResult(true)
        val permit = gate.begin()
        assertTrue(gate.finish(permit))
        assertTrue(gate.hasFocus)
        assertTrue(gate.acceptsSnapshot("playing"))
    }

    @Test fun confirmedPauseCanSettleAnUnknownFailedOwner() {
        val gate = PlaybackStartGate()
        gate.focusResult(true)
        gate.begin()
        // Snapshot and pause both failed, so focus stays held until an idle
        // command really succeeds. cancelPlayback then permits idle release.
        assertFalse(gate.canReleaseForIdle())
        gate.cancel()
        assertTrue(gate.canReleaseForIdle())
        gate.invalidate()
        assertFalse(gate.acceptsSnapshot("playing"))
    }
}
