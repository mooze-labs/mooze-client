import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the screen on while the first sync of a wallet reads a long
/// history.
///
/// The phone locks itself after a moment without a touch, and iOS then
/// suspends the app: the connection drops, and the sync starts over. The
/// user still may lock the phone or leave the app.
class KeepAwake {
  KeepAwake({MethodChannel channel = defaultChannel}) : _channel = channel;

  static const defaultChannel = MethodChannel('com.mooze/keep_awake');

  /// The one of the app: the native side holds a single switch.
  static final KeepAwake instance = KeepAwake();

  final MethodChannel _channel;

  /// Who asked for the screen to stay on, and did not let go yet.
  int _held = 0;

  /// Keeps the screen on until as many calls to [release].
  Future<void> hold() async {
    if (++_held == 1) await _set(true);
  }

  Future<void> release() async {
    if (_held > 0 && --_held == 0) await _set(false);
  }

  Future<void> _set(bool on) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('set', on);
    } catch (_) {
      // Without it the phone locks as usual, and the sync goes on later.
    }
  }
}
