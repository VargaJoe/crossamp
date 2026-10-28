package app.crossamp.streamproof

import android.os.Bundle
import android.test.InstrumentationTestRunner

@Suppress("DEPRECATION")
class ProofRunner : InstrumentationTestRunner() {
    override fun onCreate(arguments: Bundle) {
        System.setProperty("proof.port", arguments.getString("proofPort", "18795"))
        super.onCreate(arguments)
    }
}
