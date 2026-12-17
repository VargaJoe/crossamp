// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

import io.flutter.embedding.android.FlutterActivity
import android.content.Context
import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val app get() = application as CrossAmpApplication
    override fun provideFlutterEngine(context: Context): FlutterEngine = app.engine
    override fun shouldDestroyEngineWithHost(): Boolean = false
    override fun onResume() {
        super.onResume()
        app.activity = this
        app.library.onResume()
        app.visualization.setForeground(true)
    }
    override fun onPause() {
        app.visualization.setForeground(false)
        super.onPause()
    }
    override fun onDestroy() {
        if (app.activity === this) app.activity = null
        app.files.detach(this)
        app.library.detach(this)
        super.onDestroy()
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!app.files.result(requestCode, resultCode, data) && !app.library.result(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
