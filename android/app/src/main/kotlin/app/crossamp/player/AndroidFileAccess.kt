// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

package app.crossamp.player

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors

/** SAF content:// streams become byte-identical persistent app-owned files. */
class AndroidFileAccess(private val app: CrossAmpApplication) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var host: Activity? = null
    private var kind = "audio"
    private val request = 8714
    fun pick(activity: Activity, type: String, result: MethodChannel.Result) {
        check(pending == null) { "A file chooser is already open" }
        require(type in setOf("audio", "skin", "lyrics", "karaokePackage", "presets", "presetTree", "audioTree", "playlistTree"))
        kind = type
        val tree = type.endsWith("Tree")
        val intent = if (tree) Intent(Intent.ACTION_OPEN_DOCUMENT_TREE) else Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            this.type = if (type == "audio") "audio/*" else "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, type == "audio" || type == "presets")
        }
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        pending = result
        host = activity
        try { activity.startActivityForResult(intent, request) }
        catch (e: Exception) { pending = null; host = null; throw e }
    }
    fun detach(activity: Activity) {
        if (host !== activity) return
        pending?.error("picker_closed", "The chooser activity was closed; choose files again", null)
        pending = null
        host = null
    }
    fun result(code: Int, status: Int, data: Intent?): Boolean {
        if (code != request) return false
        val complete = pending ?: return true
        val selectedKind = kind
        pending = null
        host = null
        if (status != Activity.RESULT_OK || data == null) { complete.success(null); return true }
        val uris = data.clipData?.let { clip -> (0 until clip.itemCount).map { clip.getItemAt(it).uri } }
            ?: listOfNotNull(data.data)
        if (uris.isEmpty()) { complete.success(null); return true }
        worker.execute {
            // Normalize only the trusted application base. The newly copied
            // children are regular files; arbitrary provider paths are never
            // resolved or passed through to Rust/the visualization library.
            val root = File(app.filesDir.canonicalFile, "imports/${UUID.randomUUID()}")
            try {
                check(root.mkdirs()) { "Cannot create managed import" }
                val budget = Budget(when {
                    selectedKind == "lyrics" -> 1024L * 1024
                    selectedKind == "karaokePackage" -> 692266072L
                    selectedKind.startsWith("audio") || selectedKind == "playlistTree" -> 1024L * 1024 * 1024
                    else -> 64L * 1024 * 1024
                })
                val files = mutableListOf<Map<String, Any>>()
                if (selectedKind.endsWith("Tree")) {
                    val uri = uris.single()
                    val id = DocumentsContract.getTreeDocumentId(uri)
                    copyTree(uri, id, root, selectedKind, 0, budget, files)
                } else {
                    require(uris.size <= 512) { "Too many selected files" }
                    require(selectedKind != "karaokePackage" || uris.size == 1) { "Choose one package" }
                    for (uri in uris) {
                        val name = displayName(uri)
                        require(allowed(name, selectedKind)) { "Unsupported selected file: $name" }
                        files.add(copy(uri, File(root, name), selectedKind, budget))
                    }
                }
                require(files.isNotEmpty()) { "No supported files in the selection" }
                main.post { complete.success(mapOf("root" to root.path, "files" to files)) }
            } catch (e: Exception) {
                // Delete only this operation's fresh, app-private incomplete copy.
                root.deleteRecursively()
                main.post { complete.error("file_import", e.message, null) }
            }
        }
        return true
    }
    private class Budget(var remaining: Long, var entries: Int = 0)
    private fun safeName(name: String): String {
        require(name.isNotEmpty() && name != "." && name != ".." && name.length <= 240 &&
            name.none { it == '/' || it == '\\' || it.code < 32 || it.code == 127 }) { "Invalid document name" }
        return name
    }
    private fun displayName(uri: Uri): String {
        app.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) return safeName(it.getString(0))
        }
        throw IllegalArgumentException("Document provider omitted its filename")
    }
    private fun allowed(name: String, type: String): Boolean {
        val ext = name.substringAfterLast('.', "").lowercase()
        return when (type) {
            "audio", "audioTree" -> ext in setOf("mp3", "flac", "wav", "ogg")
            "skin" -> ext == "wsz"
            "lyrics" -> ext in setOf("lrc", "txt")
            "karaokePackage" -> ext == "zip"
            "presets" -> ext == "milk"
            "presetTree" -> ext in setOf("milk", "png", "jpg", "jpeg")
            "playlistTree" -> ext in setOf("m3u", "m3u8", "pls", "mp3", "flac", "wav", "ogg")
            else -> false
        }
    }
    private fun copyTree(tree: Uri, id: String, directory: File, type: String, depth: Int, budget: Budget,
                         files: MutableList<Map<String, Any>>) {
        require(depth <= 4) { "Document tree exceeds depth 4" }
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        val projection = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE)
        val cursor = app.contentResolver.query(children, projection, null, null, null)
            ?: throw IllegalArgumentException("Cannot read selected document tree")
        cursor.use {
            while (it.moveToNext()) {
                require(++budget.entries <= 4096) { "Document tree exceeds 4096 entries" }
                val childId = it.getString(0)
                val name = safeName(it.getString(1))
                val target = File(directory, name)
                if (it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                    require(!target.exists() && target.mkdir()) { "Duplicate document name" }
                    copyTree(tree, childId, target, type, depth + 1, budget, files)
                } else if (allowed(name, type)) {
                    require(files.size < 512) { "Too many imported files" }
                    files.add(copy(DocumentsContract.buildDocumentUriUsingTree(tree, childId), target, type, budget))
                }
            }
        }
    }
    private fun copy(uri: Uri, target: File, type: String, budget: Budget): Map<String, Any> {
        require(!target.exists()) { "Duplicate document name" }
        val ext = target.extension.lowercase()
        val limit = when {
            type == "lyrics" -> 1024L * 1024
            type == "karaokePackage" -> 692266072L
            ext == "milk" -> 1024L * 1024
            ext in setOf("png", "jpg", "jpeg") -> 4L * 1024 * 1024
            type == "skin" -> 16L * 1024 * 1024
            ext in setOf("m3u", "m3u8", "pls") -> 1024L * 1024
            else -> 512L * 1024 * 1024
        }
        val digest = MessageDigest.getInstance("SHA-256")
        val input = app.contentResolver.openInputStream(uri) ?: throw IllegalArgumentException("Cannot open selected document")
        var size = 0L
        input.use { source -> target.outputStream().use { out ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = source.read(buffer)
                if (count < 0) break
                size += count
                budget.remaining -= count
                require(size <= limit && budget.remaining >= 0) { "Selected files exceed managed-copy limit" }
                out.write(buffer, 0, count)
                digest.update(buffer, 0, count)
            }
            out.fd.sync()
        } }
        return mapOf("path" to target.path, "name" to target.name, "bytes" to size,
            "sha256" to digest.digest().joinToString("") { "%02x".format(it) })
    }
}
