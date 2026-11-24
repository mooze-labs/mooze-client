import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../infra/core/core_test_fixtures.dart';

void main() {
  late MemoryLogger logger;
  late List<String> calls;

  setUp(() {
    logger = MemoryLogger();
    calls = [];
  });

  DeviceIntegrityProbe probe({
    bool rooted = false,
    bool realDevice = true,
    Object? rootedError,
    Object? realDeviceError,
  }) => DeviceIntegrityProbe(
    isRooted: () async {
      calls.add('rooted');
      if (rootedError != null) throw rootedError;
      return rooted;
    },
    isRealDevice: () async {
      calls.add('realDevice');
      if (realDeviceError != null) throw realDeviceError;
      return realDevice;
    },
  );

  Future<DeviceIntegrity> run(
    DeviceIntegrityProbe probe, {
    bool releaseMode = true,
  }) => DeviceIntegrityCheck(
    logger: logger,
    probe: probe,
    releaseMode: releaseMode,
  ).run();

  group('the check', () {
    test('a clean device has no issue', () async {
      final result = await run(probe());

      expect(result.issues, isEmpty);
      expect(result.flagged, isFalse);
      expect(logger.hasTag('device.integrity'), isTrue);
    });

    test('a rooted or jailbroken device is flagged as such', () async {
      final result = await run(probe(rooted: true));

      expect(result.issues, {DeviceIntegrityIssue.rooted});
      expect(result.flagged, isTrue);
    });

    test('an emulator is flagged as such', () async {
      final result = await run(probe(realDevice: false));

      expect(result.issues, {DeviceIntegrityIssue.emulator});
    });

    test('both reasons are kept, in a stable order', () async {
      final result = await run(probe(rooted: true, realDevice: false));

      expect(result.issues.toList(), [
        DeviceIntegrityIssue.rooted,
        DeviceIntegrityIssue.emulator,
      ]);
      expect(
        logger.logs.singleWhere((r) => r.tag == 'device.integrity').fields,
        {'issues': 'rooted,emulator'},
      );
    });

    test('a failed check counts as clean, and is logged', () async {
      final result = await run(
        probe(
          rootedError: StateError('no plugin'),
          realDeviceError: StateError('no plugin'),
        ),
      );

      expect(result.issues, isEmpty);
      expect(
        logger.logs.where((r) => r.tag == 'device.integrity.check_failed'),
        hasLength(2),
      );
    });

    test('a failed call does not hide what the other call found', () async {
      final rooted = await run(
        probe(rooted: true, realDeviceError: StateError('no plugin')),
      );
      final emulator = await run(
        probe(realDevice: false, rootedError: StateError('no plugin')),
      );

      expect(rooted.issues, {DeviceIntegrityIssue.rooted});
      expect(emulator.issues, {DeviceIntegrityIssue.emulator});
    });

    test('debug and profile builds count as clean without asking the '
        'plugin', () async {
      final result = await run(
        probe(rooted: true, realDevice: false),
        releaseMode: false,
      );

      expect(result.issues, isEmpty);
      expect(calls, isEmpty);
    });
  });

  group('the home notice', () {
    late SharedPreferences preferences;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
    });

    /// A launch of the app on the device [probe] answers for.
    ProviderContainer launch(DeviceIntegrityProbe probe) {
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          deviceIntegrityCheckProvider.overrideWithValue(
            DeviceIntegrityCheck(
              logger: logger,
              probe: probe,
              releaseMode: true,
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('names the reasons of a flagged device once the check ends', () async {
      final c = launch(probe(realDevice: false));
      expect(c.read(deviceIntegrityWarningProvider), isEmpty);

      await c.read(deviceIntegrityProvider.future);

      expect(c.read(deviceIntegrityWarningProvider), {
        DeviceIntegrityIssue.emulator,
      });
    });

    test('is empty on a clean device', () async {
      final c = launch(probe());

      await c.read(deviceIntegrityProvider.future);

      expect(c.read(deviceIntegrityWarningProvider), isEmpty);
    });

    test('is empty when the check fails', () async {
      final c = launch(probe(rootedError: StateError('no plugin')));

      await c.read(deviceIntegrityProvider.future);

      expect(c.read(deviceIntegrityWarningProvider), isEmpty);
    });

    test('shows on every launch until the user puts it away', () async {
      for (var i = 0; i < 2; i++) {
        final c = launch(probe(rooted: true));
        await c.read(deviceIntegrityProvider.future);
        expect(c.read(deviceIntegrityWarningProvider), {
          DeviceIntegrityIssue.rooted,
        });
      }
    });

    test('once put away, never shows again on this install, and the check '
        'does not run again in the launch', () async {
      final first = launch(probe(rooted: true));
      await first.read(deviceIntegrityProvider.future);

      await first
          .read(deviceIntegrityWarningDismissedProvider.notifier)
          .dismiss();

      expect(first.read(deviceIntegrityWarningProvider), isEmpty);
      expect(calls.where((call) => call == 'rooted'), hasLength(1));
      expect(
        preferences.getBool(DeviceIntegrityNoticeDismissed.preferenceKey),
        isTrue,
      );

      final next = launch(probe(rooted: true));
      await next.read(deviceIntegrityProvider.future);
      expect(next.read(deviceIntegrityWarningProvider), isEmpty);
    });
  });
}
