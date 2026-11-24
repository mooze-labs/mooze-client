import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the app running while a transaction the user confirmed goes out.
///
/// iOS suspends an app a few seconds after it leaves the foreground. A
/// broadcast caught there stops halfway: signed and journaled, maybe sent,
/// with no outcome recorded. A background task (`BroadcastBackgroundTasks`
/// in `AppDelegate.swift`) asks iOS for the time to finish it. It starts
/// before the core signs and ends once the core answered, after the journal
/// update, on success and on error alike.
///
/// When iOS takes the time back first, the native side ends the task at
/// once, as iOS requires, and says so here. The broadcast goes on as long
/// as the app does, and the journal holds what happened either way.
///
/// Android needs nothing: a process in the background keeps running far
/// longer than a broadcast takes.
class BroadcastBackgroundTask {
  BroadcastBackgroundTask({
    MethodChannel channel = defaultChannel,
    TargetPlatform? platform,
  }) : _channel = channel,
       _platform = platform;

  static const defaultChannel = MethodChannel('com.mooze/background_task');

  /// The one every broadcast path uses: the native side answers a single
  /// handler per channel.
  static final BroadcastBackgroundTask instance = BroadcastBackgroundTask();

  final MethodChannel _channel;
  final TargetPlatform? _platform;

  /// Tasks begun and not yet ended, by their native id.
  final Set<int> _open = {};
  bool _listening = false;

  /// Tasks the native side ended because iOS took the time back.
  int get expired => _expired;
  int _expired = 0;

  /// Runs [body] inside a background task named [name], and returns or
  /// throws what [body] does. It never fails on its own: without a task,
  /// [body] runs all the same.
  Future<T> run<T>(String name, Future<T> Function() body) async {
    final id = await _begin(name);
    try {
      return await body();
    } finally {
      if (id != null) await _end(id);
    }
  }

  bool get _onIos =>
      !kIsWeb && (_platform ?? defaultTargetPlatform) == TargetPlatform.iOS;

  Future<int?> _begin(String name) async {
    if (!_onIos) return null;
    _listen();
    try {
      final id = await _channel.invokeMethod<int>('begin', name);
      if (id != null) _open.add(id);
      return id;
    } catch (_) {
      // No task (no time left, no plugin): the broadcast goes on.
      return null;
    }
  }

  Future<void> _end(int id) async {
    // A task iOS took back is already ended.
    if (!_open.remove(id)) return;
    try {
      await _channel.invokeMethod<void>('end', id);
    } catch (_) {
      // The native side ends a task once; nothing is left to do here.
    }
  }

  void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'expired') return null;
      final id = call.arguments;
      if (id is int && _open.remove(id)) _expired++;
      return null;
    });
  }
}
