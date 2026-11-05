package app.crossamp.libraryproof

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import android.provider.DocumentsContract
import app.crossamp.player.AndroidLibraryAccess
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch

/** Production picker launches normally; only the system chooser destination is replaced. */
class ProofActivity : Activity() {
    companion object { @Volatile var current: ProofActivity? = null }
    val channel = MethodChannel()
    lateinit var library: AndroidLibraryAccess
    var nextTree = "library"
    var nextDocument = "library/tagged"
    var nextWriteGrant = true
    var lastDocumentPickerIntent: Intent? = null
    var pregrant: CountDownLatch? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        current = this
        library = AndroidLibraryAccess(applicationContext) { this }
        library.bind(channel)
    }
    override fun onResume() { super.onResume(); library.onResume() }
    override fun onDestroy() { library.detach(this); if (current === this) current = null; super.onDestroy() }
    override fun startActivityForResult(intent: Intent, requestCode: Int) {
        if (intent.action == Intent.ACTION_OPEN_DOCUMENT) lastDocumentPickerIntent = Intent(intent)
        val actual = if (intent.action == Intent.ACTION_OPEN_DOCUMENT_TREE) Intent(intent).apply {
            component = ComponentName("app.crossamp.libraryproof.test", "app.crossamp.libraryproof.GrantActivity")
            putExtra("tree", nextTree)
        } else if (intent.action == Intent.ACTION_OPEN_DOCUMENT) Intent(intent).apply {
            component = ComponentName("app.crossamp.libraryproof.test", "app.crossamp.libraryproof.GrantActivity")
            putExtra("document", nextDocument)
            putExtra("write", nextWriteGrant)
        } else intent
        super.startActivityForResult(actual, requestCode)
    }
    @Deprecated("Activity result is intentionally the production legacy picker contract")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 3991) {
            if (resultCode == RESULT_OK) contentResolver.takePersistableUriPermission(data!!.data!!, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            pregrant?.countDown()
        } else if (!library.result(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
    }
    fun acquirePreexistingGrant() {
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), 3991)
    }
}
