package app.crossamp.streamproof

/** Export exists only in Rust's opt-in Android proof feature; normal app builds omit it. */
object NativeProof {
    @JvmStatic external fun decode(url: String, live: Boolean, positionMs: Long, samples: Int): FloatArray
}
