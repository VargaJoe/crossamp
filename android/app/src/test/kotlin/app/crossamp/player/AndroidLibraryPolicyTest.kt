package app.crossamp.player

import org.junit.Assert.*
import org.junit.Test

class AndroidLibraryPolicyTest {
    @Test fun opaqueProviderNamesUseOnlyPlayableMimeTypes() {
        assertEquals("mp3", AndroidLibraryPolicy.audioExtension("opaque", "audio/mpeg"))
        assertEquals("flac", AndroidLibraryPolicy.audioExtension("TRACK.FLAC", "application/octet-stream"))
        assertNull(AndroidLibraryPolicy.audioExtension("cover.jpg", "image/jpeg"))
        assertNull(AndroidLibraryPolicy.audioExtension("recording.aac", "audio/aac"))
        assertNull(AndroidLibraryPolicy.audioExtension("unknown", "audio/*"))
    }

    @Test fun queueCopiesSeparateDocumentIdentityAndVersionWithoutProviderPaths() {
        val source = "content://provider/tree/root/document/root%2Fa.mp3"
        val first = AndroidLibraryPolicy.copyKey(source, 120, 10)
        assertTrue(first.matches(Regex("[a-f0-9]{64}")))
        assertEquals(first, AndroidLibraryPolicy.copyKey(source, 120, 10))
        assertNotEquals(first, AndroidLibraryPolicy.copyKey(source, 121, 10))
        assertNotEquals(first, AndroidLibraryPolicy.copyKey(source, 120, 11))
        assertNotEquals(first, AndroidLibraryPolicy.copyKey(source + "/../b", 120, 10))
    }
}
