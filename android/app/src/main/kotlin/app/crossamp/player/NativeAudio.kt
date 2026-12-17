// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

package app.crossamp.player

import android.content.Context

object NativeAudio {
    init { System.loadLibrary("rust_lib_cross_amp") }
    @JvmStatic external fun initialize(context: Context)
    @JvmStatic external fun pause()
}
