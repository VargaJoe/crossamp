package app.crossamp.player

import org.junit.Assert.*
import org.junit.Test

class SleepDeadlineTest {
    @Test fun monotonicExpiryIsOneShotAndClearsDisplayDeadline() {
        val timer = SleepDeadline()
        timer.set(500, 1000, 100_000)
        assertEquals(100_500L, timer.deadlineEpochMs)
        assertEquals(1L, timer.remaining(1499))
        assertFalse(timer.consumeIfDue(1499))
        assertTrue(timer.consumeIfDue(1500))
        assertNull(timer.deadlineEpochMs)
        assertNull(timer.remaining(9999))
        assertFalse(timer.consumeIfDue(9999))
    }

    @Test fun cancelAndReplaceCannotDeliverTheOldExpiry() {
        val timer = SleepDeadline()
        timer.set(500, 1000, 100_000)
        timer.set(2000, 1200, 99_000) // Wall clock moved backward; monotonic duration stays 2000.
        assertFalse(timer.consumeIfDue(1500))
        assertEquals(101_000L, timer.deadlineEpochMs)
        assertEquals(1700L, timer.remaining(1500))
        timer.cancel()
        assertFalse(timer.consumeIfDue(5000))
    }

    @Test fun invalidOrOverflowDurationDoesNotReplaceAValidTimer() {
        val timer = SleepDeadline()
        timer.set(50, 100, 1000)
        for (bad in listOf(0L, -1L, Long.MAX_VALUE)) {
            try { timer.set(bad, 100, 1000); fail("Expected rejection") }
            catch (_: IllegalArgumentException) {}
            catch (_: ArithmeticException) {}
            assertEquals(1050L, timer.deadlineEpochMs)
            assertEquals(50L, timer.remaining(100))
        }
    }
}
