import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:no_screenshot/no_screenshot.dart';

/// The platform did not confirm that screen protection is on: the plugin
/// failed, answered `false`, or did not answer in time.
class ScreenProtectionUnavailable implements Exception {
  const ScreenProtectionUnavailable([this.cause]);

  /// The error or timeout of the native call; null for a `false` answer.
  final Object? cause;

  @override
  String toString() => 'ScreenProtectionUnavailable($cause)';
}

/// Centralized, reference-counted controller for OS-level screenshot/screen-
/// recording protection (Android `FLAG_SECURE`, iOS secure-layer).
///
/// WHY this exists: the underlying `no_screenshot` plugin toggles a single
/// process-wide flag on the host Activity/Window — there is no per-route
/// scoping at the OS level, and it *persists* the secure state, re-applying it
/// on Activity re-attach. Calling `screenshotOff()/screenshotOn()` ad-hoc from
/// individual screens leaks that global flag across the whole app whenever an
/// exit path is missed (forward `push`, `pushReplacement`, `go`, `popUntil`,
/// deep links — none of which fire a back-only `PopScope`).
///
/// The fix is to treat protection as a *counted resource*: every visible
/// sensitive screen holds one claim. The OS flag is enabled when the first
/// claim is taken (0 → 1) and disabled only when the last claim is released
/// (1 → 0). This is correct under overlapping secure screens, double pushes,
/// and rapid navigation.
///
/// All plugin calls are funneled through a single serialized queue so the
/// async native round-trips can never interleave and land the OS in a state
/// that disagrees with the counter.
///
/// What the future of [enable] confirms: the plugin call ran on the platform
/// thread and answered `true`. That is as far as the plugin can tell:
///   - Android adds `FLAG_SECURE` to the activity window before it answers.
///     It answers `true` even with no activity attached, and the window
///     manager receives the flag on the next traversal of the window, after
///     the answer (`ProtectedContent` waits one more frame for it).
///   - iOS always answers `true`. It hosts the window in the layer of a
///     secure text field, bound to the window of the app delegate when the
///     plugin registers; whether that window existed is not reported.
///
/// This is the ONLY place in the app allowed to call the `no_screenshot`
/// plugin. Screens opt in by wrapping themselves in `SecureScreen`.
class ScreenSecurityController {
  ScreenSecurityController._();

  /// Process-wide singleton. The OS flag it guards is itself process-wide, so
  /// a single shared counter is the correct model.
  static final ScreenSecurityController instance = ScreenSecurityController._();

  /// Longest wait for the answer of one plugin call. A call that never
  /// answers fails its claim instead of holding the queue forever.
  static const Duration confirmationTimeout = Duration(seconds: 3);

  final NoScreenshot _noScreenshot = NoScreenshot.instance;

  /// Number of currently-visible secure screens. Protection is ON iff > 0.
  int _refCount = 0;

  /// The `screenshotOff` call of the current protection, shared by every
  /// claim taken while it runs or after it succeeded. Null while no claim is
  /// held, and after a failure, so that the next claim asks the platform
  /// again.
  Future<void>? _applied;

  /// Serializes native plugin calls. Each enable/disable/reset appends to this
  /// chain so a rapid enable→disable can't race into an inconsistent OS state.
  Future<void> _queue = Future<void>.value();

  /// Current number of active protection claims (exposed for tests/diagnostics).
  int get activeCount => _refCount;

  /// Whether OS-level protection should currently be active.
  bool get isProtected => _refCount > 0;

  /// Take a protection claim. Enables the OS flag on the first claim (0 → 1);
  /// subsequent claims share that call.
  ///
  /// Completes once the platform confirmed protection, and fails with
  /// [ScreenProtectionUnavailable] otherwise. A claim taken while the call is
  /// in flight waits for it rather than completing at once. The claim counts
  /// either way: release it with [disable].
  Future<void> enable() {
    _refCount++;
    _log('ENABLED');
    return _applied ??= _apply();
  }

  Future<void> _apply() {
    // screenshotOff() == "screenshots off" == protection ON (FLAG_SECURE set).
    final applied = _enqueue('screenshotOff', _noScreenshot.screenshotOff);
    // Also keeps a refusal from being an uncaught error when no claim waits
    // for the answer; the claims that wait still get it.
    applied.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_applied, applied)) _applied = null;
      },
    );
    return applied;
  }

  /// Release a protection claim. Disables the OS flag only when the last claim
  /// is released (1 → 0). An unbalanced release at zero is a no-op (defensive:
  /// the counter never goes negative and protection stays correctly off).
  Future<void> disable() {
    if (_refCount == 0) {
      _log('DISABLE_IGNORED_AT_ZERO');
      return Future<void>.value();
    }
    _refCount--;
    _log('DISABLED');
    if (_refCount == 0) {
      _applied = null;
      // screenshotOn() == "screenshots on" == protection OFF (FLAG_SECURE clear).
      return _enqueue(
        'screenshotOn',
        _noScreenshot.screenshotOn,
      ).catchError((Object _) {});
    }
    return Future<void>.value();
  }

  /// App-startup / hot-restart safety reset. Forces the counter to zero and
  /// clears any stale persisted `FLAG_SECURE` left by a previously leaked
  /// session (the plugin re-applies persisted state on Activity attach). Call
  /// this once early in `main()`.
  ///
  /// The reset starts a new queue: no call is in flight before the first
  /// screen claims protection, and the reset must not wait behind a chain
  /// that will never complete.
  Future<void> reset() {
    _refCount = 0;
    _applied = null;
    _queue = Future<void>.value();
    _log('RESET');
    return _enqueue(
      'screenshotOn',
      _noScreenshot.screenshotOn,
    ).catchError((Object _) {});
  }

  /// Runs [op] after the calls queued before it. The returned future fails
  /// with [ScreenProtectionUnavailable] unless the plugin answers `true` in
  /// time; the queue itself never fails.
  Future<void> _enqueue(String name, Future<bool> Function() op) {
    final outcome = Completer<void>();
    _queue = _queue.then((_) async {
      try {
        final confirmed = await op().timeout(confirmationTimeout);
        if (!confirmed) throw const ScreenProtectionUnavailable();
        outcome.complete();
      } catch (e) {
        // A failed native call must not break the chain or crash navigation;
        // the claims that wait for it hear about it.
        debugPrint('[ScreenSecurity] $name failed: $e');
        outcome.completeError(
          e is ScreenProtectionUnavailable ? e : ScreenProtectionUnavailable(e),
        );
      }
    });
    return outcome.future;
  }

  void _log(String transition) {
    debugPrint('[ScreenSecurity] $transition (count: $_refCount)');
  }
}
