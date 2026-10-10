package com.example.cross_amp

import android.content.Context

object NativeAudio {
    init { System.loadLibrary("rust_lib_cross_amp") }
    @JvmStatic external fun initialize(context: Context)
    @JvmStatic external fun pause()
}
