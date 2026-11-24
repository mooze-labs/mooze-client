import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_payment_link.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_withdrawal_record.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_hub_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_send_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/screens/pix_hub_screen.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/screens/send/pix_send_method_screen.dart';
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/pix_deposit_controller_provider.dart';
import 'package:mooze_mobile/features/pix/routes.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access_gate.dart';
import 'package:mooze_mobile/features/pix/shared/data/services/pix_onboarding_service.dart';
import 'package:mooze_mobile/features/pix/shared/di/providers/pix_onboarding_service_provider.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/screens/pix_fees_screen.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/session_manager_service_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';
import 'package:mooze_mobile/shared/security/device_integrity_warning.dart';
import 'package:mooze_mobile/shared/user/providers/levels_provider.dart';

import '../../../../shared/fake_core_sync_helpers.dart';
import '../../../../support/device_check_fakes.dart';
import '../../../../support/pump_app.dart';

/// Overrides that record every Pix request the app could send: the core,
/// the deposit, withdrawal and payment-link APIs, the session, the levels.
/// A screen that never builds touches none of them.
List<Override> _tripwires(List<String> touched) {
  Never trip(String name) {
    touched.add(name);
    throw StateError('$name touched');
  }

  return [
    v2.moozeCoreProvider.overrideWith((ref) async => trip('core')),
    pixRepositoryProvider.overrideWith((ref) => trip('deposits')),
    pixDepositControllerProvider.overrideWith(
      (ref) async => trip('deposit controller'),
    ),
    pixWithdrawalRepositoryProvider.overrideWith((ref) => trip('withdrawals')),
    pixPaymentLinkRepositoryProvider.overrideWith((ref) => trip('links')),
    sessionManagerServiceProvider.overrideWith((ref) => trip('session')),
    levelsProvider.overrideWith((ref) async => trip('levels')),
  ];
}

final _link = PixPaymentLink(
  id: 'link-1',
  url: 'https://pay.mooze.app/pay/tok_abc123def456ghi',
  reference: '',
  status: PixPaymentLinkStatus.pending,
  createdAt: DateTime(2026, 11, 23),
  singleUse: true,
  amountInCents: 4590,
  asset: Asset.depix,
);

/// Where each Pix route opens in these tests, and what it carries.
(String, Object?) _target(String path) => switch (path) {
  '/pix/payment/:transaction_id' => ('/pix/payment/deposit-1', null),
  '/pix/links/detail' => (path, _link),
  _ => (path, null),
};

/// The paths of every Pix route the app registers.
final _pixPaths = [for (final route in pixRoutes.cast<GoRoute>()) route.path];

/// The deposit routes, the hub routes and the human verification: every
/// Pix route but the fee table.
final _gatedPaths = [
  for (final path in _pixPaths)
    if (path != '/pix/fees') path,
];

/// The first-access notices of the hub, which record that they were asked.
class _Onboarding implements PixOnboardingService {
  int asked = 0;

  @override
  Future<bool> hasSeenFirstTimeDialog() async {
    asked++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The deposits of mooze-core, as the shell around the tabs follows them.
class _QuietDeposits extends Fake implements PixRepository {
  @override
  Stream<PixStatusEvent> get statusUpdates => const Stream.empty();
}

void main() {
  useCoreSyncHelpers();
  final t = lookupAppLocalizations(const Locale('pt'));

  /// Opens the Pix route [path] over a stub home, on a device whose check
  /// is [check].
  Future<TestApp> openRoute(
    WidgetTester tester,
    String path, {
    required DeviceIntegrityCheck check,
    List<String>? touched,
    Locale locale = const Locale('pt'),
    AppNetwork network = AppNetwork.mainnet,
  }) async {
    final app = await pumpApp(
      tester,
      routes: pixRoutes,
      stubs: const ['/home'],
      initialLocation: '/home',
      locale: locale,
      overrides: [
        deviceCheckOverride(check),
        appNetworkProvider.overrideWithValue(network),
        if (touched != null) ..._tripwires(touched),
      ],
    );
    final (location, extra) = _target(path);
    unawaited(app.router.push(location, extra: extra));
    await app.settle(tester);
    return app;
  }

  group('every Pix route', () {
    test('the gated routes are the Pix routes but the fee table', () {
      expect(_gatedPaths, hasLength(_pixPaths.length - 1));
      expect(
        _gatedPaths,
        containsAll([
          '/pix/send',
          '/pix/receive',
          '/pix/deposit',
          '/pix/confirm',
          '/pix/payment/:transaction_id',
          '/pix/links/new',
          '/human-verification',
        ]),
      );
    });

    for (final device in closedDevices) {
      testWidgets(
        'a device flagged as $device sees why Pix is closed in place of each '
        'screen, and no request leaves',
        (tester) async {
          for (final path in _gatedPaths) {
            final touched = <String>[];
            final app = await openRoute(
              tester,
              path,
              check: device.check(),
              touched: touched,
            );

            expect(
              find.byType(PixUnavailableScreen),
              findsOneWidget,
              reason: path,
            );
            expect(find.text(t.pix_unavailable_title), findsOneWidget);
            expect(find.text(device.reason(t)), findsOneWidget);
            expect(find.text(t.pix_unavailable_body), findsOneWidget);
            final gate = tester.widget<PixGate>(find.byType(PixGate));
            expect(find.byWidget(gate.child), findsNothing, reason: path);
            expect(touched, isEmpty, reason: path);
            await app.close(tester);
          }
        },
        variant: TargetPlatformVariant.only(device.platform),
      );
    }

    testWidgets('a test-network build says Pix is closed on the test network '
        'in place of each screen, on a clean device, and no request leaves', (
      tester,
    ) async {
      for (final path in _gatedPaths) {
        final touched = <String>[];
        final app = await openRoute(
          tester,
          path,
          check: fakeDeviceCheck(),
          touched: touched,
          network: AppNetwork.testnet,
        );

        expect(find.byType(PixUnavailableScreen), findsOneWidget, reason: path);
        expect(find.text(t.pix_unavailable_test_network_title), findsOneWidget);
        expect(find.text(t.pix_unavailable_test_network_body), findsOneWidget);
        // Not the device notice: this device is fine.
        expect(find.text(t.pix_unavailable_title), findsNothing);
        expect(find.byType(DeviceIntegrityReasons), findsNothing);
        expect(touched, isEmpty, reason: path);
        await app.close(tester);
      }
    });

    testWidgets('the fee table stays open on a rooted device: it only '
        'informs', (tester) async {
      final app = await openRoute(
        tester,
        '/pix/fees',
        check: closedDevices.first.check(),
      );

      expect(find.byType(PixFeesScreen), findsOneWidget);
      expect(find.byType(PixUnavailableScreen), findsNothing);
      await app.close(tester);
    });

    testWidgets('a clean device opens the Pix screen', (tester) async {
      final app = await openRoute(
        tester,
        '/pix/send',
        check: fakeDeviceCheck(),
      );

      expect(find.byType(PixSendMethodScreen), findsOneWidget);
      expect(find.byType(PixUnavailableScreen), findsNothing);
      await app.close(tester);
    });

    testWidgets('a debug or profile build opens the Pix screen on a rooted '
        'emulator', (tester) async {
      final app = await openRoute(
        tester,
        '/pix/send',
        check: fakeDeviceCheck(
          rooted: true,
          realDevice: false,
          releaseMode: false,
        ),
      );

      expect(find.byType(PixSendMethodScreen), findsOneWidget);
      expect(find.byType(PixUnavailableScreen), findsNothing);
      await app.close(tester);
    });

    testWidgets('a check that fails opens the Pix screen', (tester) async {
      final app = await openRoute(
        tester,
        '/pix/send',
        check: fakeDeviceCheck(error: StateError('no plugin')),
      );

      expect(find.byType(PixSendMethodScreen), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a rooted emulator names both reasons', (tester) async {
      final app = await openRoute(
        tester,
        '/pix/receive',
        check: fakeDeviceCheck(rooted: true, realDevice: false),
      );

      expect(find.text(t.device_integrity_rooted), findsOneWidget);
      expect(find.text(t.device_integrity_emulator), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('the screen leads back to the wallet', (tester) async {
      final app = await openRoute(
        tester,
        '/pix/send',
        check: closedDevices.first.check(),
      );

      await tester.tap(find.text(t.pix_unavailable_action));
      await app.settle(tester);

      expect(find.text('stub /home'), findsOneWidget);
      expect(find.byType(PixUnavailableScreen), findsNothing);
      await app.close(tester);
    });

    for (final language in ['en', 'es']) {
      testWidgets('$language: the screen is translated', (tester) async {
        final tl = lookupAppLocalizations(Locale(language));
        final app = await openRoute(
          tester,
          '/pix/deposit',
          check: closedDevices.last.check(),
          locale: Locale(language),
        );

        expect(find.text(tl.pix_unavailable_title), findsOneWidget);
        expect(find.text(tl.pix_unavailable_body), findsOneWidget);
        expect(find.text(tl.device_integrity_emulator), findsOneWidget);
        expect(find.text(tl.pix_unavailable_action), findsOneWidget);
        expect(tl.pix_unavailable_title, isNot(t.pix_unavailable_title));
        await app.close(tester);
      });
    }
  });

  group('the Pix tab', () {
    final record = PixWithdrawalRecord(
      id: 'w-1',
      createdAt: DateTime.utc(2026, 10, 24, 12),
      payoutAmountInCents: 4590,
      depositAmountInCents: 4689,
      depositAmountSats: 4689000000,
      depositAddress: 'lq1qqdeposit',
      expiresAt: DateTime.utc(2026, 10, 24, 12, 30),
      maskedKey: 'a***@exemplo.com.br',
      fundingStatus: PixFundingStatus.uncertain,
    );

    /// Opens `/pix` in the real tabs of the app, with a Pix send that waits
    /// for its status: the hub reads it from the API when it opens.
    Future<(TestApp, _Onboarding, List<String>)> openTab(
      WidgetTester tester,
      DeviceIntegrityCheck check,
    ) async {
      final onboarding = _Onboarding();
      final statusReads = <String>[];
      final app = await pumpApp(
        tester,
        routes: buildWalletRoutes(devRoutesEnabled: false),
        initialLocation: '/pix',
        overrides: [
          deviceCheckOverride(check),
          pixRepositoryProvider.overrideWithValue(_QuietDeposits()),
          v2.syncStateProvider.overrideWith((ref) => const Stream.empty()),
          pixOnboardingServiceProvider.overrideWithValue(onboarding),
          pixPendingWithdrawalSyncProvider.overrideWith(
            (ref) async => statusReads.add('w-1'),
          ),
          pixPendingWithdrawalsProvider.overrideWith((ref) {
            ref.watch(pixPendingWithdrawalSyncProvider);
            return [record];
          }),
        ],
      );
      await app.settle(tester);
      return (app, onboarding, statusReads);
    }

    for (final device in closedDevices) {
      testWidgets(
        'a device flagged as $device sees why Pix is closed, and the hub '
        'asks nothing',
        (tester) async {
          final (app, onboarding, statusReads) = await openTab(
            tester,
            device.check(),
          );

          expect(find.byType(PixUnavailableScreen), findsOneWidget);
          expect(find.text(t.pix_unavailable_title), findsOneWidget);
          expect(find.text(device.reason(t)), findsOneWidget);
          expect(find.byType(PixHubScreen), findsNothing);
          expect(statusReads, isEmpty);
          expect(onboarding.asked, 0);
          // The tab is no pushed page: there is nothing to go back to.
          expect(find.byType(BackButton), findsNothing);
          await app.close(tester);
        },
        variant: TargetPlatformVariant.only(device.platform),
      );
    }

    testWidgets('a clean device opens the hub, which reads the pending '
        'sends', (tester) async {
      final (app, onboarding, statusReads) = await openTab(
        tester,
        fakeDeviceCheck(),
      );

      expect(find.byType(PixHubScreen), findsOneWidget);
      expect(find.byType(PixUnavailableScreen), findsNothing);
      expect(statusReads, isNotEmpty);
      expect(onboarding.asked, 1);
      await app.close(tester);
    });
  });

  group('a Pix flow that starts outside Pix', () {
    /// A button that asks [ensurePixAccess] and records the answer.
    Future<(TestApp, List<bool>)> openButton(
      WidgetTester tester,
      DeviceIntegrityCheck check, {
      Locale locale = const Locale('pt'),
      AppNetwork network = AppNetwork.mainnet,
    }) async {
      final answers = <bool>[];
      final app = await pumpApp(
        tester,
        locale: locale,
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    answers.add(await ensurePixAccess(context, ref)),
                child: const Text('charge'),
              ),
            ),
          ),
        ),
        overrides: [
          deviceCheckOverride(check),
          appNetworkProvider.overrideWithValue(network),
        ],
      );
      await tester.tap(find.text('charge'));
      await app.settle(tester);
      return (app, answers);
    }

    testWidgets('a test-network build shows the sheet of the test network, '
        'and the flow stops', (tester) async {
      final (app, answers) = await openButton(
        tester,
        fakeDeviceCheck(),
        network: AppNetwork.regtest,
      );

      expect(find.byType(PixUnavailableSheet), findsOneWidget);
      expect(find.text(t.pix_unavailable_test_network_title), findsOneWidget);
      expect(find.text(t.pix_unavailable_test_network_body), findsOneWidget);
      expect(find.byType(DeviceIntegrityReasons), findsNothing);

      await tester.tap(find.text(t.common_understood));
      await app.settle(tester);

      expect(answers, [false]);
      await app.close(tester);
    });

    for (final device in closedDevices) {
      testWidgets(
        'a device flagged as $device sees the sheet, and the flow stops',
        (tester) async {
          final (app, answers) = await openButton(tester, device.check());

          expect(find.byType(PixUnavailableSheet), findsOneWidget);
          expect(find.text(t.pix_unavailable_title), findsOneWidget);
          expect(find.text(device.reason(t)), findsOneWidget);
          expect(find.text(t.pix_unavailable_body), findsOneWidget);

          await tester.tap(find.text(t.common_understood));
          await app.settle(tester);

          expect(find.byType(PixUnavailableSheet), findsNothing);
          expect(answers, [false]);
          await app.close(tester);
        },
        variant: TargetPlatformVariant.only(device.platform),
      );
    }

    testWidgets('a clean device goes on without a sheet', (tester) async {
      final (app, answers) = await openButton(tester, fakeDeviceCheck());

      expect(find.byType(PixUnavailableSheet), findsNothing);
      expect(answers, [true]);
      await app.close(tester);
    });

    testWidgets('a debug build goes on without a sheet on a rooted device', (
      tester,
    ) async {
      final (app, answers) = await openButton(
        tester,
        fakeDeviceCheck(rooted: true, releaseMode: false),
      );

      expect(find.byType(PixUnavailableSheet), findsNothing);
      expect(answers, [true]);
      await app.close(tester);
    });

    for (final language in ['en', 'es']) {
      testWidgets('$language: the sheet is translated', (tester) async {
        final tl = lookupAppLocalizations(Locale(language));
        final (app, _) = await openButton(
          tester,
          closedDevices.first.check(),
          locale: Locale(language),
        );

        expect(find.text(tl.pix_unavailable_title), findsOneWidget);
        expect(find.text(tl.pix_unavailable_body), findsOneWidget);
        expect(find.text(tl.device_integrity_rooted), findsOneWidget);
        expect(find.text(tl.common_understood), findsOneWidget);
        await app.close(tester);
      });
    }
  });
}
