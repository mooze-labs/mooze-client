import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/session_lock_controller.dart';
import 'package:mooze_mobile/app/session/session_lock_state.dart';
import 'package:mooze_mobile/features/settings/domain/entities/session_lock_timeout.dart';
import 'package:mooze_mobile/shared/clock/monotonic_clock.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_monotonic_clock.dart';

/// The time away is measured with the monotonic clock, checked against the
/// wall clock. Each test leaves the app, moves the two clocks as the device
/// would, and comes back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeClock wall;
  late FakeMonotonicClock monotonic;
  late AppAuthState auth;
  late ProviderContainer container;

  Future<SessionLockController> lockAfter(SessionLockTimeout timeout) async {
    SharedPreferences.setMockInitialValues({
      SessionLockTimeout.prefsKey: timeout.storageValue,
    });
    final prefs = await SharedPreferences.getInstance();
    wall = FakeClock();
    monotonic = FakeMonotonicClock();
    auth = AppAuthState()
      ..lock()
      ..authenticate();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appAuthStateProvider.overrideWithValue(auth),
        clockProvider.overrideWithValue(wall),
        monotonicClockProvider.overrideWithValue(monotonic),
      ],
    );
    addTearDown(container.dispose);
    return container.read(sessionLockControllerProvider.notifier);
  }

  /// Backgrounds the app, moves the clocks, and resumes it.
  SessionLockState away(
    SessionLockController lock, {
    required Duration monotonicTime,
    required Duration wallTime,
  }) {
    lock.onBackgrounded();
    monotonic.advance(monotonicTime);
    wall.set(wall.now().add(wallTime));
    lock.onResumed();
    return container.read(sessionLockControllerProvider);
  }

  group('the session lock measures the time away', () {
    test(
      'the clock set back 1 h while away past the timeout: locked',
      () async {
        final lock = await lockAfter(SessionLockTimeout.minute1);

        final state = away(
          lock,
          monotonicTime: const Duration(minutes: 2),
          wallTime: const Duration(minutes: 2) - const Duration(hours: 1),
        );

        expect(state, SessionLockState.locked);
        expect(auth.status, AuthStatus.locked);
      },
    );

    test('the monotonic time past the timeout locks, whatever the wall '
        'clock says', () async {
      final lock = await lockAfter(SessionLockTimeout.minute1);

      // The two clocks agree within the tolerance; only the monotonic one
      // has reached the minute.
      final state = away(
        lock,
        monotonicTime: const Duration(seconds: 60, milliseconds: 500),
        wallTime: const Duration(seconds: 59, milliseconds: 800),
      );

      expect(state, SessionLockState.locked);
    });

    test('a wall clock behind the monotonic one was set back: the time '
        'away is unknown, so it locks', () async {
      final lock = await lockAfter(SessionLockTimeout.minutes5);

      // An Android device asleep, then the clock set back: both clocks show
      // less than the timeout, but the wall clock shows less than the
      // monotonic one, which never runs ahead of real time.
      final state = away(
        lock,
        monotonicTime: const Duration(minutes: 2),
        wallTime: const Duration(seconds: 30),
      );

      expect(state, SessionLockState.locked);
    });

    test('a negative wall-clock time locks, even after a moment', () async {
      final lock = await lockAfter(SessionLockTimeout.minutes5);

      final state = away(
        lock,
        monotonicTime: const Duration(milliseconds: 500),
        wallTime: const Duration(milliseconds: -200),
      );

      expect(state, SessionLockState.locked);
    });

    test('a long wall-clock time with a short monotonic one locks: an '
        'Android device asleep', () async {
      final lock = await lockAfter(SessionLockTimeout.minutes5);

      // The monotonic clock of Dart stops while Android sleeps.
      final state = away(
        lock,
        monotonicTime: const Duration(seconds: 20),
        wallTime: const Duration(hours: 1),
      );

      expect(state, SessionLockState.locked);
    });

    test('a clock set forward during a short background locks too', () async {
      final lock = await lockAfter(SessionLockTimeout.minutes5);

      // Chosen on purpose: the app cannot tell this from the sleep above,
      // and a needless PIN is the safe mistake.
      final state = away(
        lock,
        monotonicTime: const Duration(seconds: 5),
        wallTime: const Duration(seconds: 5) + const Duration(hours: 1),
      );

      expect(state, SessionLockState.locked);
    });

    test('a short background with the clocks in step stays unlocked', () async {
      final lock = await lockAfter(SessionLockTimeout.minute1);

      final state = away(
        lock,
        monotonicTime: const Duration(seconds: 30),
        wallTime: const Duration(seconds: 30),
      );

      expect(state, SessionLockState.unlocked);
      expect(auth.status, AuthStatus.authenticated);
    });

    test('clocks apart by less than the tolerance stay unlocked', () async {
      final lock = await lockAfter(SessionLockTimeout.minute1);

      final state = away(
        lock,
        monotonicTime: const Duration(seconds: 30),
        wallTime: const Duration(seconds: 29, milliseconds: 500),
      );

      expect(state, SessionLockState.unlocked);
    });

    test('"immediately" locks on any background', () async {
      final lock = await lockAfter(SessionLockTimeout.immediate);

      final state = away(
        lock,
        monotonicTime: Duration.zero,
        wallTime: Duration.zero,
      );

      expect(state, SessionLockState.locked);
    });
  });

  group('with the real clocks', () {
    test('a background that began later by the wall clock locks: the '
        'clock was set back', () async {
      SharedPreferences.setMockInitialValues({
        SessionLockTimeout.prefsKey: SessionLockTimeout.minute1.storageValue,
      });
      final prefs = await SharedPreferences.getInstance();
      final real = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(real.dispose);
      final lock = real.read(sessionLockControllerProvider.notifier);

      // Away for 2 minutes, then the clock set back 1 hour.
      lock.debugSetBackgroundedAt(
        DateTime.now().add(const Duration(minutes: 58)),
      );
      lock.onResumed();

      expect(real.read(sessionLockControllerProvider), SessionLockState.locked);
    });

    test('the monotonic clock of the app is a stopwatch', () {
      final real = ProviderContainer();
      addTearDown(real.dispose);
      final clock = real.read(monotonicClockProvider);

      expect(clock, isA<StopwatchMonotonicClock>());
      final first = clock.elapsed();
      expect(clock.elapsed(), greaterThanOrEqualTo(first));
    });
  });
}
