import 'package:flutter/foundation.dart';

/// Turns `debugPrint` into a no-op in release builds.
///
/// Its lines reach logcat and the device console, where other tools read
/// them, and many describe the state of the wallet. The app logger
/// (`AppLoggerService`) keeps what support needs. Call it first in `main`.
void silenceDebugPrintInRelease({bool release = kReleaseMode}) {
  if (!release) return;
  debugPrint = _discard;
}

void _discard(String? message, {int? wrapWidth}) {}
