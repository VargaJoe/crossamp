// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

package app.crossamp.player

import io.flutter.embedding.android.FlutterActivity
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.CaptureActivity
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private companion object { const val SCAN_REQUEST = 8720 }
    private var scan: MethodChannel.Result? = null
    private var multicast: WifiManager.MulticastLock? = null

    fun scanInvitation(reply: MethodChannel.Result) {
        check(hasWindowFocus() && scan == null)
        // Keep the pairing secret inside this app, including on devices with other scanners.
        val intent = Intent(this, CaptureActivity::class.java).apply {
            action = Intents.Scan.ACTION
            putExtra(Intents.Scan.FORMATS, "QR_CODE")
            putExtra(Intents.Scan.BEEP_ENABLED, false)
            putExtra(Intents.Scan.PROMPT_MESSAGE, "Scan the other device’s CrossAmp invitation")
        }
        scan = reply
        try { startActivityForResult(intent, SCAN_REQUEST) }
        catch (e: Exception) { scan = null; throw e }
    }

    fun discoveryLock(enabled: Boolean) {
        if (!enabled) {
            multicast?.let { if (it.isHeld) it.release() }
            multicast = null
        } else if (multicast == null) {
            check(hasWindowFocus())
            val wifi = applicationContext.getSystemService(WifiManager::class.java)
            multicast = checkNotNull(wifi).createMulticastLock("CrossAmp:device-search").apply {
                acquire()
            }
        }
    }

    private val app get() = application as CrossAmpApplication
    override fun provideFlutterEngine(context: Context): FlutterEngine = app.engine
    override fun shouldDestroyEngineWithHost(): Boolean = false
    override fun onResume() {
        super.onResume()
        app.activity = this
        app.microphone.resume(this)
        app.library.onResume()
        app.visualization.setForeground(true)
    }
    override fun onPause() {
        app.microphone.pause(this)
        app.visualization.setForeground(false)
        super.onPause()
    }
    override fun onStop() {
        discoveryLock(false)
        app.microphone.background(this)
        super.onStop()
    }
    override fun onDestroy() {
        scan?.success(null)
        scan = null
        if (app.activity === this) app.activity = null
        app.files.detach(this)
        app.library.detach(this)
        app.microphone.detach(this)
        app.takes.detach(this)
        super.onDestroy()
    }
    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        if (!app.microphone.permission(this, code, permissions, results)) {
            super.onRequestPermissionsResult(code, permissions, results)
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == SCAN_REQUEST) {
            val reply = scan
            scan = null
            val value = data?.getStringExtra(Intents.Scan.RESULT)
            when {
                data?.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false) == true ->
                    reply?.error("camera", "Camera permission is required for scanning", null)
                resultCode != RESULT_OK -> reply?.success(null)
                value == null || value.length > 2048 -> reply?.error("qr", "Invalid invitation", null)
                else -> reply?.success(value)
            }
            return
        }
        if (!app.files.result(requestCode, resultCode, data) && !app.library.result(requestCode, resultCode, data)
            && !app.takes.result(this, requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
