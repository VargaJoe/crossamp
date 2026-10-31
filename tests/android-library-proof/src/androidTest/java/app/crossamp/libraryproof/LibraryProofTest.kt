package app.crossamp.libraryproof

import android.content.Intent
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
                    target.contentResolver.releasePersistableUriPermission(grant.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
            check(target.getSharedPreferences("media-library-roots", 0).edit().clear().commit())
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
        val copy = materialize(tagged(scan(root)))
        File(target.filesDir, "restart-proof.json").writeText(JSONObject().put("root", root).put("path", copy.path)
            .put("sha256", hash(copy.readBytes())).put("pid", Process.myPid()).toString())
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
        assertEquals(1, (invoke("listRoots") as List<*>).size)
        val copy = materialize(tagged(scan(root)))
        assertEquals(saved.getString("path"), copy.path)
        assertEquals(saved.getString("sha256"), hash(copy.readBytes()))
        release(root)
        assertTrue(copy.isFile)
    }
}
