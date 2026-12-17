package app.crossamp.libraryproof

import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Process
import android.provider.DocumentsContract
import android.test.InstrumentationTestCase
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class ChannelFailure(val code: String, message: String?) : RuntimeException("$code: $message")

@Suppress("DEPRECATION")
abstract class LibraryProofBase : InstrumentationTestCase() {
    protected lateinit var host: ProofActivity
    protected val target get() = instrumentation.targetContext
    protected open val resetFixture = true
    protected val fixture = Uri.parse("content://app.crossamp.libraryproof.test.control")

    override fun setUp() {
        super.setUp()
        if (resetFixture) {
            for (grant in target.contentResolver.persistedUriPermissions) {
                if (grant.uri.authority == FixtureDocumentsProvider.AUTHORITY && grant.isReadPermission) {
                    target.contentResolver.releasePersistableUriPermission(grant.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        (if (grant.isWritePermission) Intent.FLAG_GRANT_WRITE_URI_PERMISSION else 0))
                }
            }
            check(target.getSharedPreferences("media-library-roots", 0).edit().clear().commit())
            File(target.filesDir, "library-edit-recovery").deleteRecursively()
            control("reset")
        }
        host = instrumentation.startActivitySync(Intent(target, ProofActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) as ProofActivity
        instrumentation.waitForIdleSync()
    }

    override fun tearDown() {
        instrumentation.runOnMainSync { host.finish() }
        instrumentation.waitForIdleSync()
        super.tearDown()
    }

    protected fun control(method: String, argument: String? = null) =
        target.contentResolver.call(fixture, "proof.$method", argument, null)

    protected fun invoke(method: String, arguments: Map<String, Any> = emptyMap()): Any? {
        val done = CountDownLatch(1)
        var value: Any? = null
        var failure: ChannelFailure? = null
        instrumentation.runOnMainSync {
            host.channel.dispatch(MethodCall(method, arguments), object : MethodChannel.Result {
                override fun success(result: Any?) { value = result; done.countDown() }
                override fun error(code: String, message: String?, details: Any?) { failure = ChannelFailure(code, message); done.countDown() }
                override fun notImplemented() { failure = ChannelFailure("not_implemented", method); done.countDown() }
            })
        }
        assertTrue("Backend operation timed out: $method", done.await(30, TimeUnit.SECONDS))
        failure?.let { throw it }
        return value
    }

    @Suppress("UNCHECKED_CAST")
    protected fun pick(id: String = "library"): Map<String, Any> {
        instrumentation.runOnMainSync { host.nextTree = id }
        return invoke("pickRoot") as Map<String, Any>
    }
    @Suppress("UNCHECKED_CAST")
    protected fun scan(root: String): List<Map<String, Any>> = invoke("scan", mapOf("root" to root)) as List<Map<String, Any>>
    protected fun materialize(row: Map<String, Any>): File = File(invoke("materialize", mapOf("locator" to row["locator"]!!)) as String)
    protected fun release(id: String) { invoke("releaseRoot", mapOf("root" to id)) }
    protected fun expectFailure(code: String, action: () -> Unit) {
        try { action(); fail("Expected $code") }
        catch (error: ChannelFailure) { assertEquals(code, error.code) }
    }
    protected fun hash(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    protected fun audioFiles(): List<File> = File(target.filesDir, "library-audio").listFiles()?.filter { !it.name.startsWith('.') } ?: emptyList()
    protected fun tagged(rows: List<Map<String, Any>>) = rows.single { it["name"] == "opaque-track" }
}

class LibraryProofTest : LibraryProofBase() {
    @Suppress("UNCHECKED_CAST")
    private fun stage(locator: String) = invoke("prepareWrite", mapOf("locator" to locator)) as Map<String, String>
    private fun authorize(locator: String) { assertEquals(true, invoke("authorizeWrite", mapOf("locator" to locator))) }

    fun test91ReadGrantCannotWriteAndExactDocumentMustBeSelected() {
        val root = pick()["id"] as String
        val locator = tagged(scan(root))["locator"] as String
        val before = control("info")!!.getString("sha256")
        expectFailure("library_permission") { stage(locator) }
        instrumentation.runOnMainSync { host.nextWriteGrant = false }
        expectFailure("library_permission") { authorize(locator) }
        instrumentation.runOnMainSync { host.nextWriteGrant = true; host.nextDocument = "library/nested/tone" }
        expectFailure("library") { authorize(locator) }
        assertEquals(before, control("info")!!.getString("sha256"))
    }

    fun test92WriteCapabilityIsIndependentOfActualPersistedWriteGrant() {
        val root = pick()["id"] as String
        val locator = tagged(scan(root))["locator"] as String
        authorize(locator)
        assertTrue(target.contentResolver.persistedUriPermissions.any { it.isReadPermission && it.isWritePermission &&
            DocumentsContract.getDocumentId(it.uri) == "library/tagged" })
        control("mode", "no-write")
        expectFailure("library_write_unsupported") { stage(locator) }
        control("mode", "complete")
        val transaction = stage(locator)
        invoke("discardWrite", mapOf("token" to transaction["token"]!!))
    }

    fun test93VerifiedProviderWritePreservesAlreadyQueuedBytes() {
        val root = pick()["id"] as String
        val row = tagged(scan(root)); val locator = row["locator"] as String
        val queue = materialize(row); val queueHash = hash(queue.readBytes())
        authorize(locator)
        val transaction = stage(locator); val work = File(transaction["path"]!!)
        work.appendBytes(byteArrayOf(1, 2, 3, 4))
        val editedHash = hash(work.readBytes())
        invoke("commitWrite", mapOf("token" to transaction["token"]!!))
        invoke("discardWrite", mapOf("token" to transaction["token"]!!))
        assertEquals(editedHash, control("info")!!.getString("sha256"))
        assertEquals(queueHash, hash(queue.readBytes()))
        assertFalse(queue.path == materialize(tagged(scan(root))).path)
    }

    fun test94ConcurrentSourceChangeFailsBeforeAnyWrite() {
        val root = pick()["id"] as String; val locator = tagged(scan(root))["locator"] as String
        authorize(locator)
        val transaction = stage(locator)
        control("change"); val changedHash = control("info")!!.getString("sha256")
        expectFailure("library_write_conflict") { invoke("commitWrite", mapOf("token" to transaction["token"]!!)) }
        assertEquals(changedHash, control("info")!!.getString("sha256"))
        invoke("discardWrite", mapOf("token" to transaction["token"]!!))
    }

    fun test95ProviderFailureAfterTruncationRestoresOriginalExactly() {
        val root = pick()["id"] as String; val locator = tagged(scan(root))["locator"] as String
        val originalHash = control("info")!!.getString("sha256"); authorize(locator)
        val transaction = stage(locator)
        File(transaction["path"]!!).appendBytes(byteArrayOf(1, 2, 3))
        control("mode", "fail-write-once")
        expectFailure("library") { invoke("commitWrite", mapOf("token" to transaction["token"]!!)) }
        assertEquals(originalHash, control("info")!!.getString("sha256"))
        invoke("discardWrite", mapOf("token" to transaction["token"]!!))
    }

    fun test96FailedRollbackKeepsDurableOriginalForExplicitRecovery() {
        val root = pick()["id"] as String; val locator = tagged(scan(root))["locator"] as String
        val originalHash = control("info")!!.getString("sha256"); authorize(locator)
        val transaction = stage(locator)
        File(transaction["path"]!!).appendBytes(byteArrayOf(1, 2, 3))
        control("mode", "fail-write-always")
        expectFailure("library_write_recovery") { invoke("commitWrite", mapOf("token" to transaction["token"]!!)) }
        invoke("discardWrite", mapOf("token" to transaction["token"]!!))
        assertTrue(File(File(transaction["path"]!!).parentFile, "original.audio").isFile)
        expectFailure("library_write_recovery") { stage(locator) }
        control("mode", "complete")
        invoke("restoreWrite", mapOf("locator" to locator))
        assertEquals(originalHash, control("info")!!.getString("sha256"))
    }

    fun test97ActualWritePickerIntentAllowsSupportedFilesWithNonAudioMimeTypes() {
        val root = pick()["id"] as String
        for (mime in listOf("application/ogg", "application/octet-stream")) {
            control("mode", mime)
            val row = scan(root).single { it["name"] == "non-audio-type.mp3" }
            val locator = row["locator"] as String
            authorize(locator)
            // The proof redirects the chooser destination. Assert its original
            // production intent too, so that redirection cannot hide filtering.
            val picker = host.lastDocumentPickerIntent!!
            assertEquals(Intent.ACTION_OPEN_DOCUMENT, picker.action)
            assertEquals("*/*", picker.type)
            assertTrue(picker.hasCategory(Intent.CATEGORY_OPENABLE))
            assertFalse(picker.hasExtra(Intent.EXTRA_MIME_TYPES))
            val filter = IntentFilter(Intent.ACTION_OPEN_DOCUMENT, picker.type)
            assertTrue("Actual picker filter must include $mime", filter.matchData(mime, null, null) >= 0)
            val required = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            assertEquals(required, picker.flags and required)
            assertEquals(Uri.parse(locator), picker.getParcelableExtra<Uri>(DocumentsContract.EXTRA_INITIAL_URI))
            val transaction = stage(locator)
            invoke("discardWrite", mapOf("token" to transaction["token"]!!))
        }
    }

    fun test10RecursiveMetadataArtworkAndNoEagerAudioCopy() {
        assertTrue("Fixture provider must have a distinct UID", control("info")!!.getInt("providerUid") != Process.myUid())
        val before = audioFiles().map { it.name }.toSet()
        val root = pick()
        assertEquals("Proof Library", root["name"])
        val rows = scan(root["id"] as String)
        assertEquals(2, rows.size)
        val track = tagged(rows)
        assertEquals("Proof Tagged Title", track["title"])
        assertEquals("Proof Artist", track["artist"])
        assertEquals("Proof Album", track["album"])
        assertEquals("Proof Genre", track["genre"])
        assertEquals(2024, track["year"])
        assertTrue((track["durationMs"] as Number).toLong() > 0)
        assertTrue((track["size"] as Number).toLong() > 0)
        assertEquals(DocumentsContract.buildDocumentUri(FixtureDocumentsProvider.AUTHORITY, "library/tagged").toString(), track["id"])
        val artwork = File(track["artworkPath"] as String)
        assertTrue(artwork.isFile && artwork.length() in 1..(8L * 1024 * 1024))
        assertTrue(artwork.canonicalPath.startsWith(target.cacheDir.canonicalPath + File.separator))
        val fallback = rows.single { it["name"] == "fallback.wav" }
        assertEquals("fallback", fallback["title"])
        assertEquals("", fallback["artist"])
        assertEquals(before, audioFiles().map { it.name }.toSet())
    }

    fun test20ByteExactDurableCopySurvivesRootRelease() {
        val root = pick()["id"] as String
        val track = tagged(scan(root))
        val copy = materialize(track)
        assertTrue(copy.canonicalPath.startsWith(File(target.filesDir, "library-audio").canonicalPath + File.separator))
        assertEquals(control("info")!!.getString("sha256"), hash(copy.readBytes()))
        val before = hash(copy.readBytes())
        release(root)
        assertFalse(target.contentResolver.persistedUriPermissions.any { it.uri.toString() == root && it.isReadPermission })
        assertEquals(before, hash(copy.readBytes()))
        expectFailure("library_permission") { scan(root) }
        assertTrue("An immutable copy remains readable by a queued consumer", copy.inputStream().use { it.read() } >= 0)
    }

    fun test30RemovalPreservesAPreexistingPersistedGrant() {
        val granted = CountDownLatch(1)
        instrumentation.runOnMainSync { host.pregrant = granted; host.acquirePreexistingGrant() }
        assertTrue(granted.await(10, TimeUnit.SECONDS))
        val root = pick()["id"] as String
        assertTrue(target.contentResolver.persistedUriPermissions.any { it.uri.toString() == root && it.isReadPermission })
        release(root)
        assertTrue("An unrelated preexisting read grant must be retained",
            target.contentResolver.persistedUriPermissions.any { it.uri.toString() == root && it.isReadPermission })
        assertEquals(emptyList<Any>(), invoke("listRoots"))
    }

    fun test40ProviderRevocationIsAnExplicitPermissionFailure() {
        val root = pick()["id"] as String
        assertEquals(2, scan(root).size)
        control("revoke", "library")
        assertFalse(target.contentResolver.persistedUriPermissions.any { it.uri.toString() == root && it.isReadPermission })
        expectFailure("library_permission") { scan(root) }
        assertEquals(1, (invoke("listRoots") as List<*>).size)
    }

    fun test50PartialAndFailedNestedEnumerationNeverReturnAnEmptySnapshot() {
        val root = pick()["id"] as String
        val complete = scan(root)
        assertEquals(2, complete.size)
        for (mode in listOf("loading", "error")) {
            control("mode", mode)
            expectFailure("library_incomplete") { scan(root) }
        }
        control("mode", "complete")
        assertEquals(complete.map { it["id"] }.toSet(), scan(root).map { it["id"] }.toSet())
    }

    fun test60OverlappingRootsKeepCanonicalIdentityAndResolveOldLocators() {
        val parent = pick()["id"] as String
        val parentTrack = scan(parent).single { it["name"] == "fallback.wav" }
        val child = pick("library/nested")["id"] as String
        val childTrack = scan(child).single()
        assertEquals(parentTrack["id"], childTrack["id"])
        assertFalse(parentTrack["locator"] == childTrack["locator"])
        release(child)
        val first = materialize(childTrack)
        assertTrue(first.isFile)
        pick("library/nested")
        release(parent)
        val second = materialize(parentTrack)
        assertEquals(first.canonicalPath, second.canonicalPath)
        release(child)
        assertTrue(first.isFile)
    }

    fun test70ForgedOutsideTreeDocumentCannotBeMaterialized() {
        val root = pick()["id"] as String
        val before = audioFiles().map { it.name }.toSet()
        val outside = DocumentsContract.buildDocumentUriUsingTree(Uri.parse(root), "outside/track").toString()
        expectFailure("library_permission") { invoke("materialize", mapOf("locator" to outside)) }
        assertEquals(before, audioFiles().map { it.name }.toSet())
    }

    fun test80ProviderChangesInvalidateAndPublishAnotherImmutableVersion() {
        val root = pick()["id"] as String
        val original = materialize(tagged(scan(root)))
        val originalHash = hash(original.readBytes())
        instrumentation.waitForIdleSync()
        val before = (invoke("revision") as Number).toLong()
        control("change")
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        var revision: Long
        do { revision = (invoke("revision") as Number).toLong(); if (revision <= before) Thread.sleep(20) }
        while (revision <= before && System.nanoTime() < deadline)
        assertTrue("The registered ContentObserver must receive provider invalidation", revision > before)
        val updated = tagged(scan(root))
        assertEquals("Proof Updated Title", updated["title"])
        val replacement = materialize(updated)
        assertFalse(original.path == replacement.path)
        assertEquals(originalHash, hash(original.readBytes()))
        assertEquals(control("info")!!.getString("sha256"), hash(replacement.readBytes()))
    }

    fun test90ChooserCancellationRegistersNothing() {
        instrumentation.runOnMainSync { host.nextTree = "cancel" }
        assertNull(invoke("pickRoot"))
        assertEquals(emptyList<Any>(), invoke("listRoots"))
    }

    fun test99PreparePersistedRootAndAudioForASeparateProcessRestart() {
        val root = pick()["id"] as String
        val row = tagged(scan(root)); val locator = row["locator"] as String
        val copy = materialize(row)
        authorize(locator)
        val transaction = stage(locator)
        File(transaction["path"]!!).appendBytes(byteArrayOf(1, 2, 3))
        control("mode", "fail-write-always")
        expectFailure("library_write_recovery") { invoke("commitWrite", mapOf("token" to transaction["token"]!!)) }
        File(target.filesDir, "restart-proof.json").writeText(JSONObject().put("root", root).put("path", copy.path)
            .put("sha256", hash(copy.readBytes())).put("pid", Process.myPid()).put("locator", locator)
            .put("token", transaction["token"]).put("interruptedHash", control("info")!!.getString("sha256")).toString())
    }
}

/** Run only after the script force-stops the proof target, in another instrumentation process. */
class LibraryRestartProofTest : LibraryProofBase() {
    override val resetFixture = false
    fun testPersistedGrantRegistryAndCopySurviveProcessRestart() {
        val saved = JSONObject(File(target.filesDir, "restart-proof.json").readText())
        assertFalse("The runner must start a fresh target process", saved.getInt("pid") == Process.myPid())
        val root = saved.getString("root")
        assertTrue(target.contentResolver.persistedUriPermissions.any { it.uri.toString() == root && it.isReadPermission })
        assertTrue(target.contentResolver.persistedUriPermissions.any { it.isWritePermission })
        // Startup never rewrites a provider document, even with a recovery marker.
        assertEquals(saved.getString("interruptedHash"), control("info")!!.getString("sha256"))
        val original = File(target.filesDir, "library-edit-recovery/${saved.getString("token")}/original.audio")
        assertEquals(saved.getString("sha256"), hash(original.readBytes()))
        control("mode", "complete")
        invoke("restoreWrite", mapOf("locator" to saved.getString("locator")))
        assertEquals(saved.getString("sha256"), control("info")!!.getString("sha256"))
        assertEquals(1, (invoke("listRoots") as List<*>).size)
        val copy = materialize(tagged(scan(root)))
        assertEquals(saved.getString("path"), copy.path)
        assertEquals(saved.getString("sha256"), hash(copy.readBytes()))
        release(root)
        assertTrue(copy.isFile)
    }
}
