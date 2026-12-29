package app.crossamp.player

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class AndroidMicrophoneTest {
    @get:Rule val folder = TemporaryFolder()
    private val id = "1790000000000-0123456789abcdef"

    @Test fun delayedReaderCannotPublishAfterStopOrRestart() {
        val old = MicGate()
        val wake = CountDownLatch(1)
        var delivered = false
        val reader = thread {
            wake.await(2, TimeUnit.SECONDS)
            old.runIfOpen { delivered = true; true }
        }
        var stops = 0
        old.close { stops++ }
        old.close { stops++ }
        val next = MicGate()
        wake.countDown()
        reader.join(2000)
        assertFalse(reader.isAlive)
        assertFalse(delivered)
        assertEquals(1, stops)
        assertTrue(next.runIfOpen { true })
        assertFalse(next.runIfOpen { false })
    }

    @Test fun stopBeforeInitializationPreventsHardwareStart() {
        val gate = MicGate()
        gate.close {}
        assertFalse(gate.runIfOpen { error("Opened after cancellation") })
    }

    @Test fun onlyFinalWavsInTheExactTakeDirectoryCanBeExported() {
        val roots = listOf(folder.newFolder("files"), folder.newFolder("app_flutter"))
        for (root in roots) {
            val take = File(root, "karaoke/takes/$id")
            assertTrue(take.mkdirs())
            for (name in listOf("dry.wav", "mix.wav")) {
                val file = File(take, name)
                assertTrue(file.createNewFile())
                assertEquals(file, TakeExportPolicy.source(roots, file.path))
            }
            for (name in listOf("dry.wav.part", "notes.wav", "take.json")) {
                val file = File(take, name)
                assertTrue(file.createNewFile())
                assertThrows(IllegalArgumentException::class.java) { TakeExportPolicy.source(roots, file.path) }
            }
            val traversal = File(take, "../$id/dry.wav")
            assertTrue(traversal.isFile)
            assertThrows(IllegalArgumentException::class.java) { TakeExportPolicy.source(roots, traversal.path) }
            val malformed = File(root, "karaoke/takes/not-a-take/dry.wav")
            assertTrue(malformed.parentFile!!.mkdirs())
            assertTrue(malformed.createNewFile())
            assertThrows(IllegalArgumentException::class.java) { TakeExportPolicy.source(roots, malformed.path) }
        }
        val other = File(folder.newFolder("files2"), "karaoke/takes/$id/dry.wav")
        assertTrue(other.parentFile!!.mkdirs())
        assertTrue(other.createNewFile())
        assertThrows(IllegalStateException::class.java) { TakeExportPolicy.source(roots, other.path) }
    }

    @Test fun exportPreservesBytesAndRejectsChangedOrUnboundedFiles() {
        val bytes = ByteArray(150001) { it.toByte() }
        val result = ByteArrayOutputStream()
        TakeExportPolicy.copy(bytes.inputStream(), result, bytes.size.toLong())
        assertArrayEquals(bytes, result.toByteArray())
        for (length in listOf(150000L, 150002L)) {
            assertThrows(IllegalStateException::class.java) {
                TakeExportPolicy.copy(bytes.inputStream(), ByteArrayOutputStream(), length)
            }
        }
        for (length in listOf(0L, 43L, 2147483649L)) {
            assertThrows(IllegalArgumentException::class.java) {
                TakeExportPolicy.copy(bytes.inputStream(), ByteArrayOutputStream(), length)
            }
        }
    }
}
