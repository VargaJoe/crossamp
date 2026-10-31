package app.crossamp.player

import android.app.Activity
import android.content.Intent
import android.content.Context
import android.database.ContentObserver
import android.database.Cursor
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/** Read-only SAF catalog. Only explicit enqueue copies audio into durable app storage. */
class AndroidLibraryAccess(private val app: Context, private val activity: () -> Activity?) {
    private val resolver get() = app.contentResolver
    private val prefs = app.getSharedPreferences("media-library-roots", 0)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val changed = AtomicLong(0)
    private var pending: MethodChannel.Result? = null
    private var host: Activity? = null
    private val observers = mutableMapOf<String, ContentObserver>()
    private val request = 8715

    private data class Root(val id: String, val name: String, val ownsGrant: Boolean) {
        fun result() = mapOf("id" to id, "name" to name)
        fun json() = JSONObject().put("id", id).put("name", name).put("ownsGrant", ownsGrant)
    }

    fun bind(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "pickRoot" -> pick(activity() ?: error("Open CrossAmp to choose a folder"), result)
                    "revision" -> result.success(changed.get())
                    "listRoots" -> background(result) { roots().map { it.result() } }
                    "scan" -> background(result) { scan(call.argument<String>("root") ?: error("Missing root")) }
                    "materialize" -> background(result) {
                        materialize(call.argument<String>("locator") ?: error("Missing locator"))
                    }
                    "releaseRoot" -> background(result) {
                        release(call.argument<String>("root") ?: error("Missing root")); null
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { fail(result, e) }
        }
        worker.execute { refreshObserversSafely() }
    }

    private fun background(result: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            try { val value = action(); main.post { result.success(value) } }
            catch (e: Exception) { main.post { fail(result, e) } }
        }
    }

    private fun fail(result: MethodChannel.Result, error: Exception) {
        result.error(when (error) {
            is SecurityException -> "library_permission"
            is IncompleteScan -> "library_incomplete"
            is FileNotFoundException -> "library_unavailable"
            else -> "library"
        }, error.message ?: "Cannot read the media library", null)
    }

    private class IncompleteScan(message: String) : IllegalStateException(message)

    private fun roots(): List<Root> {
        val saved = JSONArray(prefs.getString("roots", "[]") ?: "[]")
        return (0 until saved.length()).map { index -> saved.getJSONObject(index).let {
            Root(it.getString("id"), it.getString("name"), it.optBoolean("ownsGrant", false))
        } }
    }

    private fun save(roots: List<Root>) {
        val saved = JSONArray()
        roots.forEach { saved.put(it.json()) }
        check(prefs.edit().putString("roots", saved.toString()).commit()) { "Cannot save library folders" }
        changed.incrementAndGet()
        refreshObserversSafely()
    }

    private fun readGrant(uri: Uri) = resolver.persistedUriPermissions.any {
        it.uri == uri && it.isReadPermission
    }

    private fun root(id: String): Root {
        val root = roots().firstOrNull { it.id == id }
            ?: throw SecurityException("This folder is not registered in the library")
        if (!readGrant(Uri.parse(root.id))) throw SecurityException("Folder permission was revoked. Choose the folder again.")
        return root
    }

    private fun pick(activity: Activity, result: MethodChannel.Result) {
        check(pending == null) { "A library folder chooser is already open" }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        pending = result
        host = activity
        try { activity.startActivityForResult(intent, request) }
        catch (e: Exception) { pending = null; host = null; throw e }
    }

    fun detach(activity: Activity) {
        if (host !== activity) return
        pending?.error("picker_closed", "The folder chooser closed. Choose the folder again.", null)
        pending = null
        host = null
    }

    fun result(code: Int, status: Int, data: Intent?): Boolean {
        if (code != request) return false
        val complete = pending ?: return true
        pending = null
        host = null
        val selected = data?.data
        if (status != Activity.RESULT_OK || selected == null) { complete.success(null); return true }
        background(complete) {
            require(selected.scheme == "content" && DocumentsContract.isTreeUri(selected)) { "Choose a document folder" }
            val old = roots()
            val previous = old.firstOrNull { it.id == selected.toString() }
            val alreadyGranted = readGrant(selected)
            resolver.takePersistableUriPermission(selected, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            try {
                val rootDocument = DocumentsContract.buildDocumentUriUsingTree(selected, DocumentsContract.getTreeDocumentId(selected))
                val info = document(rootDocument)
                require(info.mime == DocumentsContract.Document.MIME_TYPE_DIR) { "Choose a folder" }
                val added = Root(selected.toString(), info.name, previous?.ownsGrant ?: !alreadyGranted)
                save(old.filterNot { it.id == added.id } + added)
                added.result()
            } catch (e: Exception) {
                if (!alreadyGranted) resolver.releasePersistableUriPermission(selected, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                throw e
            }
        }
        return true
    }

    private fun release(id: String) {
        val registered = roots()
        val removing = registered.firstOrNull { it.id == id } ?: return
        // Never release a persisted permission that another feature acquired first.
        // The older one-shot importer currently acquires no persisted grants.
        if (removing.ownsGrant && readGrant(Uri.parse(id))) {
            resolver.releasePersistableUriPermission(Uri.parse(id), Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        save(registered.filterNot { it.id == id })
        // Durable queue audio is intentionally retained, even after root removal.
    }

    /** A provider observer is a hint; resume also invalidates for providers without notifications. */
    fun onResume() {
        changed.incrementAndGet()
        worker.execute { refreshObserversSafely() }
    }

    private fun refreshObserversSafely() {
        try { refreshObservers() }
        catch (_: Exception) {
            // Observation is optional. A broken/revoked provider or registry must
            // surface from list/scan, never crash application startup/resume.
        }
    }

    private fun refreshObservers() {
        val active = roots().filter { readGrant(Uri.parse(it.id)) }.map { it.id }.toSet()
        for (id in observers.keys.toList()) if (id !in active) {
            resolver.unregisterContentObserver(observers.remove(id)!!)
        }
        for (id in active) if (id !in observers) {
            val observer = object : ContentObserver(main) {
                override fun onChange(selfChange: Boolean) { changed.incrementAndGet() }
            }
            try {
                val tree = Uri.parse(id)
                val documentId = DocumentsContract.getTreeDocumentId(tree)
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, documentId)
                resolver.registerContentObserver(tree, true, observer)
                resolver.registerContentObserver(children, true, observer)
                // Providers commonly notify canonical document URIs, whose opaque
                // IDs need not share a path prefix with this granted tree. The
                // authority observer receives invalidation hints only; all reads
                // still prove membership in an explicitly granted root.
                for (canonical in listOf(
                    DocumentsContract.buildChildDocumentsUri(tree.authority, documentId),
                    Uri.Builder().scheme("content").authority(tree.authority).build())) {
                    try { resolver.registerContentObserver(canonical, true, observer) }
                    catch (_: RuntimeException) { /* Tree hints/resume/Refresh remain available. */ }
                }
                observers[id] = observer
            } catch (_: RuntimeException) {
                resolver.unregisterContentObserver(observer)
                // Resume and explicit Refresh remain available without observer support.
            }
        }
    }

    private data class Document(val id: String, val name: String, val mime: String, val size: Long, val modified: Long)
    private val projection = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
        DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE,
        DocumentsContract.Document.COLUMN_SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED)

    private fun row(cursor: Cursor): Document {
        val id = cursor.getString(0) ?: throw IncompleteScan("Document provider omitted an ID")
        val name = cursor.getString(1) ?: throw IncompleteScan("Document provider omitted a filename")
        val mime = cursor.getString(2) ?: throw IncompleteScan("Document provider omitted a content type")
        return Document(id, name, mime, if (cursor.isNull(3)) 0 else cursor.getLong(3),
            if (cursor.isNull(4)) 0 else cursor.getLong(4))
    }

    private fun complete(cursor: Cursor) {
        if (cursor.extras.getBoolean(DocumentsContract.EXTRA_LOADING, false)) {
            throw IncompleteScan("The document provider is still loading this folder. Refresh when it is ready.")
        }
        val error = cursor.extras.getString(DocumentsContract.EXTRA_ERROR)
        if (!error.isNullOrBlank()) throw IncompleteScan("Document provider error: $error")
    }

    private fun document(uri: Uri): Document {
        val cursor = resolver.query(uri, projection, null, null, null)
            ?: throw FileNotFoundException("The document provider could not read this item")
        cursor.use {
            complete(it)
            if (!it.moveToFirst()) throw FileNotFoundException("This library item is no longer available")
            return row(it)
        }
    }

    private class Budget(var entries: Int = 0, var audio: Int = 0, val seen: MutableSet<String> = mutableSetOf())

    private fun walk(tree: Uri, id: String, depth: Int, budget: Budget, visit: (Document, Uri) -> Boolean): Boolean {
        if (depth > AndroidLibraryPolicy.MAX_DEPTH) throw IncompleteScan("Folder nesting exceeds the library depth limit")
        // Providers may expose the same document in multiple directories. A
        // previously enumerated folder needs no second visit (and cannot loop).
        if (!budget.seen.add(id)) return false
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        val cursor = resolver.query(children, projection, null, null, null)
            ?: throw IncompleteScan("The document provider could not enumerate a folder")
        // Close each cursor before descending; providers may limit open cursors.
        val folders = mutableListOf<Document>()
        cursor.use {
            complete(it)
            while (it.moveToNext()) {
                if (++budget.entries > AndroidLibraryPolicy.MAX_ENTRIES) throw IncompleteScan("Folder exceeds 100000 entries")
                val entry = row(it)
                if (entry.mime == DocumentsContract.Document.MIME_TYPE_DIR) folders.add(entry)
                else if (AndroidLibraryPolicy.audioExtension(entry.name, entry.mime) != null) {
                    if (++budget.audio > AndroidLibraryPolicy.MAX_AUDIO) throw IncompleteScan("Folder exceeds 25000 audio files")
                    if (visit(entry, DocumentsContract.buildDocumentUriUsingTree(tree, entry.id))) return true
                }
            }
            complete(it)
        }
        for (folder in folders) if (walk(tree, folder.id, depth + 1, budget, visit)) return true
        return false
    }

    private fun scan(id: String): List<Map<String, Any>> {
        val tree = Uri.parse(root(id).id)
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        document(DocumentsContract.buildDocumentUriUsingTree(tree, rootId))
        val snapshot = mutableListOf<Map<String, Any>>()
        val documents = mutableSetOf<String>()
        walk(tree, rootId, 0, Budget()) { entry, uri ->
            if (documents.add(entry.id)) snapshot.add(metadata(entry, uri))
            false
        }
        // Never report a partial scan as authoritative after a mid-scan revocation.
        root(id)
        return snapshot
    }

    private fun metadata(entry: Document, uri: Uri): Map<String, Any> {
        val canonicalId = DocumentsContract.buildDocumentUri(uri.authority, entry.id).toString()
        val fields = mutableMapOf<String, Any>("id" to canonicalId, "locator" to uri.toString(),
            "name" to entry.name, "title" to entry.name.substringBeforeLast('.', entry.name),
            "artist" to "", "album" to "", "genre" to "", "year" to 0,
            "durationMs" to 0L, "size" to entry.size, "modifiedMs" to entry.modified)
        val retriever = MediaMetadataRetriever()
        try {
            // Opening the source separately makes a disappeared/unreadable document
            // fail the snapshot, while an unsupported tag format may use fallbacks.
            val input = resolver.openAssetFileDescriptor(uri, "r")
                ?: throw FileNotFoundException("Cannot open ${entry.name}")
            input.use { source ->
                try {
                    if (source.declaredLength >= 0) retriever.setDataSource(source.fileDescriptor, source.startOffset, source.declaredLength)
                    else retriever.setDataSource(source.fileDescriptor)
                    for ((key, tag) in mapOf("title" to MediaMetadataRetriever.METADATA_KEY_TITLE,
                        "artist" to MediaMetadataRetriever.METADATA_KEY_ARTIST, "album" to MediaMetadataRetriever.METADATA_KEY_ALBUM,
                        "genre" to MediaMetadataRetriever.METADATA_KEY_GENRE)) {
                        retriever.extractMetadata(tag)?.trim()?.takeIf { it.isNotEmpty() }?.let { fields[key] = it }
                    }
                    fields["year"] = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_YEAR)?.take(4)?.toIntOrNull() ?: 0
                    fields["durationMs"] = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.coerceAtLeast(0) ?: 0L
                    retriever.embeddedPicture?.let { art ->
                        try { cacheArtwork(art)?.let { fields["artworkPath"] = it } }
                        catch (_: java.io.IOException) { /* Artwork is an optional cache. */ }
                    }
                } catch (e: SecurityException) { throw e }
                catch (_: RuntimeException) { /* Unsupported/corrupt tags retain filename metadata. */ }
            }
        } finally { try { retriever.release() } catch (_: RuntimeException) { } }
        return fields
    }

    private fun cacheArtwork(bytes: ByteArray): String? {
        if (bytes.isEmpty() || bytes.size > AndroidLibraryPolicy.MAX_ART_BYTES) return null
        val directory = File(app.cacheDir, "library-art")
        check(directory.isDirectory || directory.mkdirs()) { "Cannot create library artwork cache" }
        val target = File(directory, "${AndroidLibraryPolicy.hash(bytes)}.img")
        if (target.isFile) return target.path
        // Refuse additional cache writes once full; never allocate an unbounded art cache.
        if ((directory.listFiles()?.sumOf { it.length() } ?: 0L) + bytes.size > 128L * 1024 * 1024) return null
        val temporary = File(directory, ".${UUID.randomUUID()}.tmp")
        try {
            temporary.outputStream().use { it.write(bytes); it.fd.sync() }
            check(temporary.renameTo(target)) { "Cannot publish library artwork" }
        } finally { temporary.delete() }
        return target.path
    }

    private fun resolveDocument(locator: String): Pair<Root, Uri> {
        val requested = Uri.parse(locator)
        require(requested.scheme == "content" && DocumentsContract.isDocumentUri(app, requested)) {
            "Library locator must be a document URI"
        }
        val wanted = DocumentsContract.getDocumentId(requested)
        val preferred = if (DocumentsContract.isTreeUri(requested)) DocumentsContract.getTreeDocumentId(requested) else null
        val candidates = roots().filter { Uri.parse(it.id).authority == requested.authority && readGrant(Uri.parse(it.id)) }
            .sortedBy { if (DocumentsContract.getTreeDocumentId(Uri.parse(it.id)) == preferred) 0 else 1 }
        var failure: Exception? = null
        for (registered in candidates) {
            val tree = Uri.parse(registered.id)
            val rootId = DocumentsContract.getTreeDocumentId(tree)
            val parent = DocumentsContract.buildDocumentUriUsingTree(tree, rootId)
            val uri = DocumentsContract.buildDocumentUriUsingTree(tree, wanted)
            try {
                val direct = try { DocumentsContract.isChildDocument(resolver, parent, uri) }
                    catch (_: UnsupportedOperationException) { false }
                // Some providers return false when isChildDocument is unsupported.
                // A bounded traversal proves membership without trusting URI prefixes.
                val belongs = direct || walk(tree, rootId, 0, Budget()) { entry, _ -> entry.id == wanted }
                if (belongs) return registered to uri
            } catch (e: Exception) { failure = e }
        }
        failure?.let { throw it }
        throw SecurityException("No registered library folder currently grants access to this item. Choose its folder again.")
    }

    private fun materialize(locator: String): String {
        // Resolve via any remaining registered tree: overlapping roots may outlive
        // the tree URI stored by an earlier scan, even after that root is removed.
        val (registered, uri) = resolveDocument(locator)
        val entry = document(uri)
        val extension = AndroidLibraryPolicy.audioExtension(entry.name, entry.mime)
            ?: throw IllegalArgumentException("Unsupported library audio format")
        val directory = File(app.filesDir, "library-audio")
        check(directory.isDirectory || directory.mkdirs()) { "Cannot create durable library audio storage" }
        val canonicalId = DocumentsContract.buildDocumentUri(uri.authority, entry.id).toString()
        val key = AndroidLibraryPolicy.copyKey(canonicalId, entry.size, entry.modified)
        // Providers with no version evidence must be read afresh on every enqueue.
        if (entry.modified > 0) directory.listFiles()?.firstOrNull {
            it.isFile && it.name.startsWith("$key-") && it.extension == extension &&
                (entry.size <= 0 || it.length() == entry.size)
        }?.let { return it.path }
        val temporary = File(directory, ".${UUID.randomUUID()}.tmp")
        try {
            val input = resolver.openInputStream(uri) ?: throw FileNotFoundException("Cannot open ${entry.name}")
            var copied = 0L
            val digest = MessageDigest.getInstance("SHA-256")
            input.use { source -> temporary.outputStream().use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = source.read(buffer)
                    if (count < 0) break
                    copied += count
                    require(copied <= AndroidLibraryPolicy.MAX_AUDIO_BYTES) { "Audio item exceeds the 2 GiB managed-copy limit" }
                    out.write(buffer, 0, count)
                    digest.update(buffer, 0, count)
                }
                out.fd.sync()
            } }
            if (entry.size > 0 && copied != entry.size) throw IncompleteScan("Audio document changed while copying. Refresh and retry.")
            val after = document(uri)
            if (after.size != entry.size || after.modified != entry.modified) throw IncompleteScan("Audio document changed while copying. Refresh and retry.")
            root(registered.id)
            val contentHash = digest.digest().joinToString("") { "%02x".format(it) }
            val target = File(directory, "$key-$contentHash.$extension")
            // Content-version names keep queue copies immutable. Publishing is
            // atomic within this directory; no older queued file is deleted.
            if (!target.isFile) check(temporary.renameTo(target)) { "Cannot publish durable library audio" }
            return target.path
        } finally { temporary.delete() }
    }
}

/** Pure policy boundaries are unit-testable without a document provider or personal media. */
internal object AndroidLibraryPolicy {
    const val MAX_DEPTH = 32
    const val MAX_ENTRIES = 100000
    const val MAX_AUDIO = 25000
    const val MAX_ART_BYTES = 8 * 1024 * 1024
    const val MAX_AUDIO_BYTES = 2L * 1024 * 1024 * 1024
    private val extensions = setOf("mp3", "flac", "wav", "ogg")
    fun audioExtension(name: String, mime: String): String? {
        val extension = name.substringAfterLast('.', "").lowercase(java.util.Locale.ROOT)
        if (extension in extensions) return extension
        return when (mime.lowercase(java.util.Locale.ROOT)) {
            "audio/mpeg", "audio/mp3", "audio/x-mp3" -> "mp3"
            "audio/flac", "audio/x-flac" -> "flac"
            "audio/wav", "audio/x-wav", "audio/wave", "audio/vnd.wave" -> "wav"
            "audio/ogg", "audio/vorbis", "application/ogg" -> "ogg"
            else -> null
        }
    }
    fun hash(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(bytes)
        .joinToString("") { "%02x".format(it) }
    fun copyKey(locator: String, size: Long, modified: Long): String = hash("$locator\u0000$size\u0000$modified".toByteArray(Charsets.UTF_8))
}
