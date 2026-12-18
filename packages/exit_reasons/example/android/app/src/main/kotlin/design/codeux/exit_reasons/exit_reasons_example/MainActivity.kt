package design.codeux.exit_reasons.exit_reasons_example

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Offers the example's ways of ending: a Kotlin crash and a hang. */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "exit_reasons_example/endings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Thrown from a posted task, not from this handler: the
                    // channel would catch it and reply with an error. On
                    // the main looper it is uncaught, and Android records
                    // REASON_CRASH.
                    "crash" -> Handler(Looper.getMainLooper()).post {
                        throw IllegalStateException("exit_reasons example crash")
                    }
                    // Blocks the main thread; a tap after a few seconds
                    // brings up the ANR dialog, and closing the app from it
                    // records REASON_ANR.
                    "hang" -> {
                        Thread.sleep(60_000)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
