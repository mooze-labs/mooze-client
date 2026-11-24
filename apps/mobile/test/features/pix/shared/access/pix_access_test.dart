import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../support/device_check_fakes.dart';
import '../../../../support/log_capture.dart';

void main() {
  late SharedPreferences preferences;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  ProviderContainer launch(
    DeviceIntegrityCheck check, {
    AppNetwork network = AppNetwork.mainnet,
  }) {
    final c = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        deviceCheckOverride(check),
        appNetworkProvider.overrideWithValue(network),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  for (final network in [AppNetwork.testnet, AppNetwork.regtest]) {
    test('a ${network.name} build closes Pix on a clean device, and the '
        'access says why, without the device check', () async {
      final asked = <String>[];
      final access = await launch(
        fakeDeviceCheck(asked: asked),
        network: network,
      ).read(pixAccessProvider.future);

      expect(access.allowed, isFalse);
      expect(access.testNetwork, isTrue);
      expect(access.blockedBy, isEmpty);
      expect(asked, isEmpty);
    });
  }

  test('a mainnet build leaves the test-network reason off', () async {
    final access = await launch(
      fakeDeviceCheck(rooted: true),
    ).read(pixAccessProvider.future);

    expect(access.testNetwork, isFalse);
    expect(access.allowed, isFalse);
    expect(PixAccess.open.testNetwork, isFalse);
  });

  test('the rule closes Pix on root, jailbreak and emulator only', () {
    expect(pixBlockingIssues, {
      DeviceIntegrityIssue.rooted,
      DeviceIntegrityIssue.emulator,
    });
  });

  for (final device in closedDevices) {
    test(
      'a device flagged as $device may not use Pix, and the access says why',
      () async {
        final access = await launch(
          device.check(),
        ).read(pixAccessProvider.future);

        expect(access.allowed, isFalse);
        expect(access.blockedBy, {
          device.rooted
              ? DeviceIntegrityIssue.rooted
              : DeviceIntegrityIssue.emulator,
        });
      },
    );
  }

  test('a rooted emulator gives both reasons', () async {
    final access = await launch(
      fakeDeviceCheck(rooted: true, realDevice: false),
    ).read(pixAccessProvider.future);

    expect(access.blockedBy, {
      DeviceIntegrityIssue.rooted,
      DeviceIntegrityIssue.emulator,
    });
  });

  test('a clean device may use Pix', () async {
    final access = await launch(
      fakeDeviceCheck(),
    ).read(pixAccessProvider.future);

    expect(access.allowed, isTrue);
    expect(access.blockedBy, isEmpty);
  });

  test('a check that fails leaves Pix open', () async {
    final access = await launch(
      fakeDeviceCheck(error: StateError('no plugin')),
    ).read(pixAccessProvider.future);

    expect(access.allowed, isTrue);
  });

  test('a check that cannot run leaves Pix open, and is logged', () async {
    final c = ProviderContainer(
      overrides: [
        deviceIntegrityProvider.overrideWith(
          (ref) => throw StateError('no check'),
        ),
      ],
    );
    addTearDown(c.dispose);
    final logs = LogCapture();

    final access = await c.read(pixAccessProvider.future);

    expect(access.allowed, isTrue);
    final [entry] = await logs.of('PixAccess', level: LogLevel.warning);
    expect(entry.message, 'device check failed, Pix stays open');
  });

  test('a debug or profile build never closes Pix, and does not ask the '
      'plugin', () async {
    final asked = <String>[];
    final access = await launch(
      fakeDeviceCheck(
        rooted: true,
        realDevice: false,
        releaseMode: false,
        asked: asked,
      ),
    ).read(pixAccessProvider.future);

    expect(access.allowed, isTrue);
    expect(asked, isEmpty);
  });

  test('putting the home notice away keeps Pix closed', () async {
    final c = launch(fakeDeviceCheck(rooted: true));
    await c.read(deviceIntegrityProvider.future);

    await c.read(deviceIntegrityWarningDismissedProvider.notifier).dismiss();

    expect(c.read(deviceIntegrityWarningProvider), isEmpty);
    expect((await c.read(pixAccessProvider.future)).allowed, isFalse);
  });

  test('Pix and the home notice share one run of the check', () async {
    final asked = <String>[];
    final c = launch(fakeDeviceCheck(rooted: true, asked: asked));

    await c.read(pixAccessProvider.future);
    await c.read(deviceIntegrityProvider.future);
    await c.read(pixAccessProvider.future);

    expect(asked, ['rooted', 'realDevice']);
  });
}
