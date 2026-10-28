package app.crossamp.player

import org.junit.Assert.*
import org.junit.Test

class RemoteTitleTest {
    @Test fun metadataTitleStripsControlsAndDirectionFormatting() {
        assertEquals("Artist Song", AndroidRemoteDecoder.sanitizeTitle("  Artist\u0000 Song\n\u202e  "))
        assertNull(AndroidRemoteDecoder.sanitizeTitle("\n\u0000\u202e"))
    }

    @Test fun titleBoundCannotSplitUnicodeSurrogatePairs() {
        val result = AndroidRemoteDecoder.sanitizeTitle("x".repeat(511) + "\uD83C\uDFB5")!!
        assertEquals(511, result.length)
        assertFalse(result.any { it.isSurrogate() })
        assertEquals("Song \uD83C\uDFB5", AndroidRemoteDecoder.sanitizeTitle("Song \uD83C\uDFB5"))
        assertEquals("x", AndroidRemoteDecoder.sanitizeTitle("\uD800x\uDC00"))
    }
}
