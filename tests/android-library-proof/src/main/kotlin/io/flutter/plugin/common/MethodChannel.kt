package io.flutter.plugin.common

/** Transport-only stand-in. The Dart codec/channel is covered by Flutter tests. */
class MethodCall(val method: String, val arguments: Any?) {
    @Suppress("UNCHECKED_CAST")
    fun <T> argument(name: String): T? = (arguments as? Map<*, *>)?.get(name) as? T
}

class MethodChannel {
    interface Result {
        fun success(value: Any?)
        fun error(code: String, message: String?, details: Any?)
        fun notImplemented()
    }
    private var handler: ((MethodCall, Result) -> Unit)? = null
    fun setMethodCallHandler(value: (MethodCall, Result) -> Unit) { handler = value }
    fun dispatch(call: MethodCall, result: Result) = checkNotNull(handler)(call, result)
}
