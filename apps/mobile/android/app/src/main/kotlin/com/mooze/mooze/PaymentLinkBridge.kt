package com.mooze.mooze

import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Forwards the payment links the app is opened with to Dart
 * (`PaymentLinkChannel`).
 *
 * Flutter deep linking is off, so the engine no longer turns `bitcoin:`,
 * `liquidnetwork:` and `liquid:` links into router locations: a link is data,
 * never a route. The launch link waits here until Dart asks for it with
 * `getInitialLink`; links that arrive after that go out as `onLink`.
 *
 * Only payment schemes pass, and only up to [MAX_LENGTH] characters, the
 * cap Dart applies too. Anything else another app sends is dropped here.
 */
class PaymentLinkBridge {
    private var channel: MethodChannel? = null
    private var pending: String? = null
    private var dartListening = false

    fun register(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialLink" -> {
                        // Dart set its handler before asking, so from now on
                        // links can go straight to it.
                        dartListening = true
                        result.success(pending)
                        pending = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Takes the link of a `VIEW` intent, if it is a payment link. */
    fun onIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val raw = intent.dataString ?: return
        if (raw.length > MAX_LENGTH) return
        val scheme = intent.data?.scheme?.lowercase() ?: return
        if (scheme !in SCHEMES) return
        val target = channel
        if (dartListening && target != null) {
            target.invokeMethod("onLink", raw)
        } else {
            // Before Dart listens, the newest link wins: it is the one the
            // user just opened.
            pending = raw
        }
    }

    companion object {
        const val CHANNEL = "com.mooze/payment_links"
        const val MAX_LENGTH = 4096
        private val SCHEMES = setOf("bitcoin", "liquidnetwork", "liquid")
    }
}
