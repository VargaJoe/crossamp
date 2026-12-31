// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

package app.crossamp.player

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.Executors

internal class AndroidTakeExport(private val app: CrossAmpApplication) {
    private companion object { const val REQUEST = 8718 }
    private data class Choice(val host: Activity, val path: String, val reply: MethodChannel.Result)
    private val worker = Executors.newSingleThreadExecutor()
    private var choice: Choice? = null
    private var writing = false
    private val roots = listOf(app.filesDir, File(app.dataDir, "app_flutter"))

    fun choose(host: Activity, path: String, name: String, reply: MethodChannel.Result) {
        check(host.hasWindowFocus() && choice == null && !writing) { "Open CrossAmp to export one take" }
        require(name.endsWith(".wav") && name.length in 5..200 && name.none { it in "/\\" || it.isISOControl() })
        TakeExportPolicy.source(roots, path)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "audio/wav"
            putExtra(Intent.EXTRA_TITLE, name)
        }
        choice = Choice(host, path, reply)
        try { host.startActivityForResult(intent, REQUEST) }
        catch (e: Exception) { choice = null; throw e }
    }

    fun detach(host: Activity) {
        if (choice?.host === host) {
            choice?.reply?.success(false)
            choice = null
        }
    }

    fun result(host: Activity, code: Int, status: Int, data: Intent?): Boolean {
        if (code != REQUEST) return false
        val request = choice?.takeIf { it.host === host } ?: return true
        choice = null
        val uri = data?.data
        if (status != Activity.RESULT_OK) {
            request.reply.success(false)
        } else if (uri == null || uri.scheme != "content") {
            request.reply.error("mic_export", "Invalid destination", null)
        } else {
            writing = true
            worker.execute {
                val outcome = runCatching {
                    // Revalidate after the picker. The take may have been discarded meanwhile.
                    val file = TakeExportPolicy.source(roots, request.path)
                    file.inputStream().use { input ->
                        checkNotNull(app.contentResolver.openOutputStream(uri, "wt")).use { output ->
                            TakeExportPolicy.copy(input, output, input.channel.size())
                        }
                    }
                }
                app.mainExecutor.execute {
                    writing = false
                    if (outcome.isSuccess) request.reply.success(true)
                    else request.reply.error("mic_export", "Could not write the WAV file", null)
                }
            }
        }
        return true
    }
}

internal object TakeExportPolicy {
    private val relative = Regex("""karaoke/takes/[0-9]{13}-[0-9a-f]{16}/(dry|mix)\.wav""")

    fun source(roots: List<File>, path: String): File {
        val file = File(path)
        val root = roots.singleOrNull { path.startsWith(it.absolutePath + File.separator) }
            ?: error("Unknown take location")
        val suffix = path.substring(root.absolutePath.length + 1)
        require(relative.matches(suffix.replace(File.separatorChar, '/')))
        require(file.canonicalFile == File(root.canonicalFile, suffix) && file.isFile)
        return file
    }

    fun copy(input: InputStream, output: OutputStream, length: Long) {
        require(length in 44L..(2L * 1024 * 1024 * 1024))
        val buffer = ByteArray(64 * 1024)
        var remaining = length
        while (remaining > 0) {
            val read = input.read(buffer, 0, minOf(remaining, buffer.size.toLong()).toInt())
            check(read > 0)
            output.write(buffer, 0, read)
            remaining -= read
        }
        check(input.read() == -1)
    }
}
