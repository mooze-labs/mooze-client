import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';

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
    bool externalStorage = false,
    Object? error,
  }) => DeviceIntegrityProbe(
    isRooted: () async {
      calls.add('rooted');
      if (error != null) throw error;
      return rooted;
    },
    isRealDevice: () async {
      calls.add('realDevice');
      return realDevice;
    },
    isOnExternalStorage: () async {
      calls.add('externalStorage');
      return externalStorage;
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

    test('an app on external storage is flagged as such', () async {
      final result = await run(probe(externalStorage: true));

      expect(result.issues, {DeviceIntegrityIssue.externalStorage});
    });

    test('every reason is kept, in a stable order', () async {
      final result = await run(
        probe(rooted: true, realDevice: false, externalStorage: true),
      );

      expect(result.issues.toList(), [
        DeviceIntegrityIssue.rooted,
        DeviceIntegrityIssue.emulator,
        DeviceIntegrityIssue.externalStorage,
      ]);
      expect(
        logger.logs.singleWhere((r) => r.tag == 'device.integrity').fields,
        {'issues': 'rooted,emulator,externalStorage'},
      );
    });

    test('a failed check is a reason of its own, and is logged', () async {
      final result = await run(probe(error: StateError('no plugin')));

      expect(result.issues, {DeviceIntegrityIssue.checkFailed});
      expect(logger.hasTag('device.integrity.check_failed'), isTrue);
    });

    test('debug and profile builds count as clean without asking the '
        'plugin', () async {
      final result = await run(probe(rooted: true), releaseMode: false);

      expect(result.issues, isEmpty);
      expect(calls, isEmpty);
    });
  });

  group('the warning', () {
    ProviderContainer container(DeviceIntegrityProbe probe) {
      final c = ProviderContainer(
        overrides: [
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
      final c = container(probe(realDevice: false));
      expect(c.read(deviceIntegrityWarningProvider), isEmpty);

      await c.read(deviceIntegrityProvider.future);

      expect(c.read(deviceIntegrityWarningProvider), {
        DeviceIntegrityIssue.emulator,
      });
    });

    test('is empty on a clean device', () async {
      final c = container(probe());

      await c.read(deviceIntegrityProvider.future);

      expect(c.read(deviceIntegrityWarningProvider), isEmpty);
    });

    test('is empty once the user put it away, and the check does not run '
        'again', () async {
      final c = container(probe(rooted: true));
      await c.read(deviceIntegrityProvider.future);

      c.read(deviceIntegrityWarningDismissedProvider.notifier).state = true;

      expect(c.read(deviceIntegrityWarningProvider), isEmpty);
      expect(calls.where((call) => call == 'rooted'), hasLength(1));
    });
  });
}
