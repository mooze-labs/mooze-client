import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pending_payment_link.dart';

/// Receives the payment links (`bitcoin:`, `liquidnetwork:`, `liquid:`) the
/// app is opened with.
///
/// Flutter deep linking is off on both platforms, so the engine no longer
/// hands these links to the router as locations: a link is data, never a
/// route. The native side (`PaymentLinkBridge` on Android and iOS) forwards
/// the raw URI here instead. The launch link waits there until Dart asks for
/// it with `getInitialLink`; later links arrive as `onLink` calls.
///
/// A link is only captured into [PendingPaymentLink]. Opening the send flow
/// is up to `PendingPaymentLinkConsumer`, once the wallet is unlocked.
class PaymentLinkChannel {
  PaymentLinkChannel._();

  static const MethodChannel channel = MethodChannel('com.mooze/payment_links');

  /// Longest link accepted. A real payment request is far shorter; the cap
  /// bounds what another app can make the wallet parse. The native side
  /// applies the same cap.
  static const int maxLength = 4096;

  static bool _installed = false;

  /// Listens for links, then asks for the launch link. Call once, before
  /// `runApp`. Completes once the launch link, if any, is captured.
  ///
  /// The handler is set before the question, so a link that arrives while
  /// Dart is asking goes through `onLink` instead of being lost.
  static Future<void> install() async {
    if (_installed) return;
    _installed = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') handleRaw(call.arguments);
    });
    try {
      handleRaw(await channel.invokeMethod<Object?>('getInitialLink'));
    } on MissingPluginException {
      // No native side (tests, desktop): there is no launch link to read.
    } on PlatformException {
      // A broken launch link must not stop the boot.
    }
  }

  @visibleForTesting
  static void uninstall() {
    _installed = false;
    channel.setMethodCallHandler(null);
  }

  /// Captures [raw] when it is a payment link. Returns whether it did.
  ///
  /// Empty, oversized and malformed input, and every other scheme, are
  /// dropped without a trace.
  @visibleForTesting
  static bool handleRaw(Object? raw) {
    if (raw is! String) return false;
    final link = raw.trim();
    if (link.isEmpty || link.length > maxLength) return false;
    final uri = Uri.tryParse(link);
    if (uri == null) return false;
    return PendingPaymentLink.tryCapture(uri);
  }
}
