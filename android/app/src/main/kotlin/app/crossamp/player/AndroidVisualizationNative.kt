// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

import android.view.Surface

/** JNI calls belong exclusively to AndroidVisualizationBackend's render thread. */
internal object AndroidVisualizationNative {
    init { System.loadLibrary("crossamp_visualization") }

    external fun create(surface: Surface): Long
    external fun command(handle: Long, sequence: Long, op: Int, a: Int, b: Int, path: String)
    external fun foreground(handle: Long, value: Boolean)
    external fun frame(handle: Long)
    external fun state(handle: Long): String
    external fun destroy(handle: Long)
}
