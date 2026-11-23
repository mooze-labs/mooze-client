package com.mooze.mooze

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Tells Dart (`NativeCrashReports`) which earlier runs of the app ended in a
 * crash that Dart could not see: a Java or native crash, an ANR, a failure
 * to start. They come from the exit records Android keeps, from Android 11
 * on; older versions answer an empty list.
 *
 * Only the kind, the time and the system's short description go to Dart,
 * which redacts the description and keeps it in its log. Nothing leaves the
 * device.
 */
class CrashReportBridge(private val context: Context) {
    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "previousCrashes" -> {
                    val since = call.argument<Number>("since")?.toLong() ?: 0L
                    val crashes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        crashesSince(since)
                    } else {
                        emptyList()
                    }
                    result.success(crashes)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** The crashes of the runs that ended after [since], in epoch millis. */
    @RequiresApi(Build.VERSION_CODES.R)
    private fun crashesSince(since: Long): List<Map<String, Any?>> {
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            ?: return emptyList()
        val exits = try {
            manager.getHistoricalProcessExitReasons(null, 0, MAX_RECORDS)
        } catch (e: Exception) {
            return emptyList()
        }
        return exits.mapNotNull { exit ->
            val kind = kindOf(exit.reason) ?: return@mapNotNull null
            if (exit.timestamp <= since) return@mapNotNull null
            mapOf(
                "time" to exit.timestamp,
                "kind" to kind,
                "detail" to exit.description?.take(MAX_DETAIL),
            )
        }
    }

    /** The exits that are crashes. A kill for memory is not one. */
    @RequiresApi(Build.VERSION_CODES.R)
    private fun kindOf(reason: Int): String? = when (reason) {
        ApplicationExitInfo.REASON_CRASH -> "java_crash"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "native_crash"
        ApplicationExitInfo.REASON_ANR -> "anr"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "start_failure"
        else -> null
    }

    companion object {
        const val CHANNEL = "com.mooze/crash_reports"
        const val MAX_RECORDS = 16
        const val MAX_DETAIL = 500
    }
}
