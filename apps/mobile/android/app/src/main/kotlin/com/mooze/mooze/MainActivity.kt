package com.mooze.mooze

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.mooze.deviceinfo/boot_time"
    private val PRIVACY_COVER_CHANNEL = "com.mooze/privacy_cover"
    private val KEEP_AWAKE_CHANNEL = "com.mooze/keep_awake"

    private lateinit var credentialBridge: CredentialAuthBridge

    private val paymentLinks = PaymentLinkBridge()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A recreated activity gets its old intent again: its link was
        // already handled.
        if (savedInstanceState == null) {
            paymentLinks.onIntent(intent)
        }
        // The recent apps show the app blank, not the wallet. The privacy
        // shield of Flutter needs a new frame, which Android may not wait
        // for before it takes the picture of the recent apps. Screenshots
        // stay allowed. Before Android 13, the shield of Flutter covers it.
        // Blank until Flutter tells whether the app is covered at all.
        coverInRecents(true)
    }

    // Keeps the app blank in the recent apps while covered, from Android 13.
    // Flutter turns it off when the user protects neither the app switcher
    // nor the app with a lock.
    private fun coverInRecents(covered: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!covered)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getBootTime") {
                val bootTime = getBootTime()
                result.success(bootTime)
            } else {
                result.notImplemented()
            }
        }

        credentialBridge = CredentialAuthBridge(this)
        credentialBridge.register(flutterEngine)

        paymentLinks.register(flutterEngine)

        CrashReportBridge(applicationContext).register(flutterEngine)

        // Answers NativePrivacyCoverBridge: only whether the app is covered.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PRIVACY_COVER_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "setEnabled") {
                    coverInRecents(call.arguments as? Boolean ?: true)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }

        // Answers KeepAwake: the screen stays on during a long import.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, KEEP_AWAKE_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "set") {
                    if (call.arguments as? Boolean == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    // Payment links come through PaymentLinkBridge only. The activity is
    // exported, so any app can start it with any intent: none of what the
    // intent carries may pick a route or an engine.

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        paymentLinks.onIntent(intent)
    }

    /** Also off in the manifest (`flutter_deeplinking_enabled`). */
    override fun shouldHandleDeeplinking(): Boolean = false

    /** Ignores the `route` extra: boot always starts at the splash. */
    override fun getInitialRoute(): String = "/"

    /** Ignores the `cached_engine_id` extra: an unknown id would crash. */
    override fun getCachedEngineId(): String? = null

    /** Ignores the `cached_engine_group_id` extra, for the same reason. */
    override fun getCachedEngineGroupId(): String? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (::credentialBridge.isInitialized) {
            credentialBridge.onActivityResult(requestCode, resultCode)
        }
    }

    private fun getBootTime(): Long {
        // SystemClock.elapsedRealtime() returns time since boot
        // System.currentTimeMillis() returns current time
        // Subtracting one from the other gives us the boot timestamp
        return System.currentTimeMillis() - SystemClock.elapsedRealtime()
    }
}
