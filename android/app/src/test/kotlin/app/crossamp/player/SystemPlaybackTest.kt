package app.crossamp.player

import org.junit.Assert.*
import org.junit.Test

class SystemPlaybackTest {
    @Test fun liveSourceNeverAdvertisesSeekOrDuration() {
        for (extra in listOf(mapOf("isLive" to true), mapOf("canSeek" to false))) {
            val snapshot = SystemPlayback.from(mapOf("durationMs" to 10000, "positionMs" to 15000) + extra)
            assertFalse(snapshot.canSeek)
            assertNull(snapshot.durationMs)
            assertEquals(15000L, snapshot.positionMs)
        }
    }

    @Test fun finiteOwnerDurationControlsSeekAndClampsPosition() {
        val snapshot = SystemPlayback.from(mapOf("durationMs" to 10000, "positionMs" to 15000,
            "canNext" to false, "canPrevious" to false))
        assertTrue(snapshot.canSeek)
        assertEquals(10000L, snapshot.positionMs)
        assertEquals(10000L, snapshot.durationMs)
        assertFalse(snapshot.canNext)
        assertFalse(snapshot.canPrevious)
        for (duration in listOf(0, -1)) {
            val unknown = SystemPlayback.from(mapOf("durationMs" to duration, "positionMs" to -100))
            assertFalse(unknown.canSeek)
            assertNull(unknown.durationMs)
            assertEquals(0L, unknown.positionMs)
        }
    }

    @Test fun streamMetadataRetainsStationAsSubtitle() {
        val snapshot = SystemPlayback.from(mapOf("title" to "Station", "streamTitle" to "Artist - Song", "path" to "https://example.test/live"))
        assertEquals("Artist - Song", snapshot.title)
        assertEquals("Station", snapshot.subtitle)
        assertEquals("https://example.test/live", snapshot.mediaId)
        assertEquals("CrossAmp", SystemPlayback.from(emptyMap<String, Any>()).title)
    }
}
