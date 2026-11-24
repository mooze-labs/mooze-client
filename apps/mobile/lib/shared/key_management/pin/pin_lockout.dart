import 'dart:convert';

import '../../../services/app_logger_service.dart';
import '../../logging/caught_error_log.dart';

/// How long the PIN screen waits after [failures] wrong PINs in a row.
///
/// | Failures | Wait       |
/// |----------|------------|
/// | 1–4      | none       |
/// | 5        | 30 s       |
/// | 6        | 1 min      |
/// | 7        | 5 min      |
/// | 8        | 15 min     |
/// | 9        | 1 h        |
/// | 10+      | hard lock  |
Duration pinDelayAfter(int failures) => switch (failures) {
  < 5 => Duration.zero,
  5 => const Duration(seconds: 30),
  6 => const Duration(minutes: 1),
  7 => const Duration(minutes: 5),
  8 => const Duration(minutes: 15),
  _ => const Duration(hours: 1),
};

/// Wrong PINs in a row that lock the PIN until the recovery phrase is
/// confirmed.
const int pinHardLockFailures = 10;

/// The PIN lockout, kept in secure storage so a restart does not clear it.
class PinLockout {
  const PinLockout({
    this.failures = 0,
    this.lockedUntilMs = 0,
    this.lastSeenWallClockMs = 0,
    this.hardLocked = false,
  });

  static const PinLockout clear = PinLockout();

  final int failures;

  /// No PIN is checked before this wall-clock instant.
  final int lockedUntilMs;

  /// The latest wall-clock time the service saw. A clock set back behind
  /// it does not shorten the wait.
  final int lastSeenWallClockMs;

  /// Only the recovery phrase unlocks.
  final bool hardLocked;

  /// The lockout after one more wrong PIN, seen at [nowMs].
  PinLockout afterFailure(int nowMs) {
    final next = failures + 1;
    return PinLockout(
      failures: next,
      lockedUntilMs: nowMs + pinDelayAfter(next).inMilliseconds,
      lastSeenWallClockMs: nowMs,
      hardLocked: next >= pinHardLockFailures,
    );
  }

  /// This lockout seen at [nowMs]. When the clock went back behind
  /// [lastSeenWallClockMs], the wait left at that instant stays the wait
  /// left now.
  PinLockout seenAt(int nowMs) {
    if (nowMs >= lastSeenWallClockMs) {
      return PinLockout(
        failures: failures,
        lockedUntilMs: lockedUntilMs,
        lastSeenWallClockMs: nowMs,
        hardLocked: hardLocked,
      );
    }
    final waitLeft = lockedUntilMs - lastSeenWallClockMs;
    return PinLockout(
      failures: failures,
      lockedUntilMs: waitLeft > 0 ? nowMs + waitLeft : lockedUntilMs,
      lastSeenWallClockMs: nowMs,
      hardLocked: hardLocked,
    );
  }

  /// The status of this lockout at [nowMs].
  PinLockoutStatus statusAt(int nowMs) => PinLockoutStatus(
    failures: failures,
    wait: hardLocked || lockedUntilMs <= nowMs
        ? Duration.zero
        : Duration(milliseconds: lockedUntilMs - nowMs),
    hardLocked: hardLocked,
  );

  String encode() => jsonEncode({
    'failures': failures,
    'lockedUntilMs': lockedUntilMs,
    'lastSeenWallClockMs': lastSeenWallClockMs,
    'hardLocked': hardLocked,
  });

  /// Reads [text]. Unreadable text counts as a hard lock: a damaged record
  /// must never reopen the PIN to guessing.
  static PinLockout decode(String text) {
    try {
      final map = jsonDecode(text) as Map<String, dynamic>;
      return PinLockout(
        failures: map['failures'] as int,
        lockedUntilMs: map['lockedUntilMs'] as int,
        lastSeenWallClockMs: map['lastSeenWallClockMs'] as int,
        hardLocked: map['hardLocked'] as bool,
      );
    } catch (e, st) {
      AppLoggerService().caught(
        'PinLockout',
        'lockout record unreadable: hard lock',
        e,
        stackTrace: st,
      );
      return const PinLockout(failures: pinHardLockFailures, hardLocked: true);
    }
  }
}

/// What the PIN screen shows about the lockout.
class PinLockoutStatus {
  const PinLockoutStatus({
    required this.failures,
    required this.wait,
    required this.hardLocked,
  });

  static const PinLockoutStatus open = PinLockoutStatus(
    failures: 0,
    wait: Duration.zero,
    hardLocked: false,
  );

  final int failures;

  /// How long until the next PIN is checked.
  final Duration wait;

  /// Only the recovery phrase unlocks.
  final bool hardLocked;

  /// No PIN is checked now.
  bool get blocked => hardLocked || wait > Duration.zero;

  /// Wrong PINs left before the hard lock.
  int get attemptsLeft =>
      (pinHardLockFailures - failures).clamp(0, pinHardLockFailures);
}
