package design.codeux.exit_reasons

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.pm.PackageInfo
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
 * (`ActivityManager.getHistoricalProcessExitReasons`, API 30), keeps the set
 * of acknowledged exits, and writes the process state summary each record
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
            } catch (e: Throwable) {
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
     * Adds [keys] (`timestamp/pid`) to the acknowledged set, and drops what
     * Android no longer holds so the set never outgrows its buffer.
     *
     * The read, the merge and the write all happen here, on the one worker
     * thread every engine in the process shares, so two acknowledgements
     * cannot overwrite each other, and a history read queued after this one
     * sees its result. Another process of the same app does not see it:
     * SharedPreferences caches the file per process, so exits are read and
     * acknowledged from one process only.
     */
    private fun acknowledge(keys: List<String>) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return
        }
        val am = context.getSystemService(ActivityManager::class.java)
        val held = am.getHistoricalProcessExitReasons(null, 0, 0)
            .map { "${it.timestamp}/${it.pid}" }
            .toSet()
        val stored = prefs().getStringSet(KEY_ACKNOWLEDGED, null) ?: emptySet()
        val next = HashSet(mergeAcknowledged(stored, keys, held))
        // commit, not apply: the set has to be on disk before Dart goes on,
        // or a death right after would bring the records back.
        val ok = prefs().edit()
            .putStringSet(KEY_ACKNOWLEDGED, next)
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
 * The acknowledged set after [keys] are acknowledged: [stored] plus [keys],
 * less every key Android no longer [held].
 *
 * An empty [held] prunes nothing. Android returning no records at all is more
 * likely a list not loaded yet than a buffer that emptied, and pruning on it
 * would report every acknowledged exit again.
 */
internal fun mergeAcknowledged(
    stored: Set<String>,
    keys: Collection<String>,
    held: Set<String>,
): Set<String> {
    val all = stored + keys
    return if (held.isEmpty()) all else all.filterTo(HashSet()) { it in held }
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
        val info = packageInfo(context)
        val head = "$MARKER$SEPARATOR".toByteArray(Charsets.UTF_8)
        // The build number is kept whole: it is the part that tells builds
        // apart. A version name long enough to overflow the summary is
        // shortened instead, rather than losing the summary and the phase.
        val code = "+${info.longVersionCode}".toByteArray(Charsets.UTF_8)
        val tail = "$SEPARATOR${phase ?: ""}".toByteArray(Charsets.UTF_8)
        val room = MAX_BYTES - head.size - code.size - tail.size
        require(room >= 0) {
            "the phase leaves no room in Android's $MAX_BYTES-byte summary"
        }
        val name = fit(info.versionName ?: "", room)
        context.getSystemService(ActivityManager::class.java)
            .setProcessStateSummary(head + name + code + tail)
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

    private fun packageInfo(context: Context): PackageInfo {
        val pm = context.packageManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, 0)
        }
    }
}
