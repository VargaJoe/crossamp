// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

package app.crossamp.player

import android.content.Context

object NativeAudio {
    init { System.loadLibrary("rust_lib_cross_amp") }
    @JvmStatic external fun initialize(context: Context)
    @JvmStatic external fun pause()
    @JvmStatic external fun micInput(token: Long, buffer: java.nio.ByteBuffer, bytes: Int): Boolean
    @JvmStatic external fun micClosed(token: Long)
}
