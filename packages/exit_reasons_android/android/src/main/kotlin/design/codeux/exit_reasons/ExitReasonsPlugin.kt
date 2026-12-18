package design.codeux.exit_reasons

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Hands Dart the process exits Android recorded for this app
 * (`ActivityManager.getHistoricalProcessExitReasons`, API 30), keeps the
 * acknowledged watermark, and writes the process state summary each record
 * carries back.
 *
 * Everything that interprets a record lives in Dart, where it is tested; this
 * class only reads and stores.
 */
class ExitReasonsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
        // Every run records its build, even one that never sets a phase.
        // A second engine in the same process leaves a phase already set.
        io.execute {
            try {
                StateSummary.writeOnce(context)
            } catch (e: Exception) {
                Log.w(TAG, "could not write the process state summary", e)
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "history" -> background(result) { history() }
            "trace" -> background(result) {
                trace(call.argument<Number>("timestamp")!!.toLong(), call.argument<Int>("pid")!!)
            }
            "acknowledge" -> background(result) {
                acknowledge(call.argument<List<String>>("keys")!!)
                null
            }
            "setPhase" -> background(result) {
                StateSummary.write(context, call.argument<String>("phase"))
                null
            }
            else -> result.notImplemented()
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            // Throwable, not Exception: an OutOfMemoryError while buffering a
            // trace would otherwise end the process, and the next launch
            // would read the same trace again.
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Throwable) {
                main.post { result.error(e.javaClass.simpleName, e.message, null) }
            }
        }
    }

    private fun history(): Map<String, Any?> {
        val sdk = Build.VERSION.SDK_INT
        if (sdk < Build.VERSION_CODES.R) {
            return mapOf("sdk" to sdk, "records" to emptyList<Any>())
        }
        val am = context.getSystemService(ActivityManager::class.java)
        val records = am.getHistoricalProcessExitReasons(null, 0, 0).map { it.toMap() }
        val acknowledged = prefs().getStringSet(KEY_ACKNOWLEDGED, null)?.toList() ?: emptyList()
        return mapOf(
            "sdk" to sdk,
            "lowMemoryKillReportSupported" to ActivityManager.isLowMemoryKillReportSupported(),
            "acknowledged" to acknowledged,
            "records" to records,
        )
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun ApplicationExitInfo.toMap(): Map<String, Any?> = mapOf(
        "timestamp" to timestamp,
        "pid" to pid,
        "reason" to reason,
        "status" to status,
        "importance" to importance,
        "processName" to processName,
        "description" to description,
        "summary" to processStateSummary,
    )

    private fun trace(timestamp: Long, pid: Int): ByteArray? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return null
        }
        val am = context.getSystemService(ActivityManager::class.java)
        val info = am.getHistoricalProcessExitReasons(null, pid, 0)
            .firstOrNull { it.timestamp == timestamp } ?: return null
        val stream = info.traceInputStream ?: return null
        return stream.use { input ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                out.write(buffer, 0, n)
                if (out.size() > MAX_TRACE_BYTES) {
                    Log.w(TAG, "trace for pid $pid is over $MAX_TRACE_BYTES bytes; skipped")
                    return null
                }
            }
            out.toByteArray()
        }
    }

    /**
     * Replaces the acknowledged set with [keys] (`timestamp/pid`), which the
     * Dart side computed from the current history.
     */
    private fun acknowledge(keys: List<String>) {
        // commit, not apply: the set has to be on disk before Dart goes on,
        // or a death right after would bring the records back.
        val ok = prefs().edit()
            .putStringSet(KEY_ACKNOWLEDGED, HashSet(keys))
            .commit()
        if (!ok) {
            throw IllegalStateException("could not store the acknowledged exits")
        }
    }

    private fun prefs() = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private companion object {
        const val TAG = "exit_reasons"
        const val CHANNEL = "design.codeux.exit_reasons/android"
        const val PREFS = "design.codeux.exit_reasons"
        const val KEY_ACKNOWLEDGED = "acknowledged"
        const val MAX_TRACE_BYTES = 8 * 1024 * 1024
        val io = Executors.newSingleThreadExecutor()
    }
}

/**
 * The process state summary: `er1`, the build and the phase, separated by
 * U+001F. The Dart side reads it back from each record and owns the format's
 * documentation.
 */
internal object StateSummary {
    private const val MARKER = "er1"
    private const val SEPARATOR = "\u001f"
    private const val MAX_BYTES = 128
    private var written = false

    @Synchronized
    fun writeOnce(context: Context) {
        if (!written) {
            write(context, null)
        }
    }

    @Synchronized
    fun write(context: Context, phase: String?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            written = true
            return
        }
        val tail = "$SEPARATOR${phase ?: ""}".toByteArray(Charsets.UTF_8)
        val head = "$MARKER$SEPARATOR".toByteArray(Charsets.UTF_8)
        require(head.size + tail.size <= MAX_BYTES) {
            "the phase leaves no room in Android's $MAX_BYTES-byte summary"
        }
        // A version name long enough to overflow the summary is shortened
        // rather than losing the summary, and the phase with it.
        val build = fit(build(context), MAX_BYTES - head.size - tail.size)
        context.getSystemService(ActivityManager::class.java)
            .setProcessStateSummary(head + build + tail)
        written = true
    }

    /** [text] in UTF-8, cut at a character boundary to at most [max] bytes. */
    private fun fit(text: String, max: Int): ByteArray {
        var s = text
        while (s.toByteArray(Charsets.UTF_8).size > max) {
            s = s.substring(0, s.offsetByCodePoints(s.length, -1))
        }
        return s.toByteArray(Charsets.UTF_8)
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun build(context: Context): String {
        val pm = context.packageManager
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, 0)
        }
        return "${info.versionName ?: ""}+${info.longVersionCode}"
    }
}
