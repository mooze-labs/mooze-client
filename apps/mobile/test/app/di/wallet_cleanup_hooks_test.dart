import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/di/wallet_cleanup_hooks.dart';
import 'package:mooze_mobile/database/database.dart';
import 'package:mooze_mobile/features/setup/presentation/providers/onboarding_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/log_config.dart';
import 'package:mooze_mobile/shared/analytics/analytics.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/authentication/providers.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/infra/db/providers.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

import '../../shared/authentication/fake_biometrics.dart';
import '../../shared/database_test_helpers.dart';
import '../../support/temp_log_storage.dart';

class _MockCore extends Mock implements MoozeCore {}

class _MockSession extends Mock implements SessionManagerService {}

class _Consent implements ConsentStore {
  @override
  bool read() => true;
  @override
  Future<void> write(bool enabled) async {}
}

class _Sink implements AnalyticsSink {
  int resets = 0;
  @override
  Future<void> capture(AnalyticsEvent event) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> reset() async => resets++;
}

/// Exposes a [Ref] so a test runs a hook as the delete and import do.
final _refProbe = Provider<Ref>((ref) => ref);

void main() {
  test(
    'after a wallet delete, the next launch shows the onboarding again',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final onboarding = container.read(onboardingServiceProvider);
      await onboarding.setOnboardingCompleted();

      final resetOnboarding = container.read(
        Provider((ref) => buildOnboardingResetHook(ref)),
      );
      await resetOnboarding();

      expect(await onboarding.isOnboardingCompleted(), isFalse);
    },
  );

  test('removing the wallet deletes its logs and support exports', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final device = TempLogDevice();
    addTearDown(device.dispose);
    final db = buildInMemoryDatabase();
    addTearDown(db.close);
    final logger = AppLoggerService()..storageForTesting = device.storage();
    await logger.initialize(db, config: LogConfig.production);
    logger.warning('Send', 'a line about the wallet');
    await logger.flushForTesting();
    File('${device.exportsDir.path}/mooze_logs_x.zip')
      ..createSync(recursive: true)
      ..writeAsStringSync('zip');
    expect(device.logFile.existsSync(), isTrue);

    for (final hook in buildLegacyCleanupHooks()) {
      try {
        await hook();
      } catch (_) {
        // Other hooks clear the secure storage, which has no platform
        // here. Each hook is independent.
      }
    }

    expect(device.filesIn(device.root), isEmpty);
    expect(await db.getAllLogs(), isEmpty);
  });

  group('steps', () {
    late AppDatabase db;
    late _MockCore core;
    late _MockSession session;
    late FakeBiometrics biometrics;
    late _Sink sink;
    late ProviderContainer container;
    late Ref ref;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      db = buildInMemoryDatabase();
      core = _MockCore();
      session = _MockSession();
      biometrics = FakeBiometrics(faceIdDevice, enabled: true);
      sink = _Sink();
      final analytics = AnalyticsController(
        configured: true,
        store: _Consent(),
        load: (_) async => sink,
      );
      await analytics.start();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          sharedPreferencesProvider.overrideWithValue(prefs),
          moozeCoreProvider.overrideWith((_) async => core),
          sessionManagerServiceProvider.overrideWithValue(session),
          biometricServiceProvider.overrideWithValue(biometrics),
          analyticsProvider.overrideWith((_) => analytics),
        ],
      );
      ref = container.read(_refProbe);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('every step has its own name, so a report names one step', () {
      final names = [
        for (final step in buildWalletCleanupHooks(ref)) step.name,
      ];
      expect(names.toSet(), hasLength(names.length));
      expect(
        names,
        containsAll([
          'session',
          'pix',
          'core_data',
          'app_database',
          'pending_swaps',
          'biometric_unlock',
          'analytics',
          'pin',
          'logs',
        ]),
      );
      expect(names.last, 'logs');
    });

    test('the core step makes the core forget the wallet, and reports a '
        'core that could not', () async {
      when(() => core.walletForget()).thenAnswer((_) async => 12);
      await buildCoreWalletCleanupHook(ref)();
      verify(() => core.walletForget()).called(1);

      when(() => core.walletForget()).thenThrow(
        CoreError(
          kind: CoreErrorKind.storage,
          message: 'could not delete ops/',
        ),
      );
      await expectLater(
        buildCoreWalletCleanupHook(ref)(),
        throwsA(isA<CoreError>()),
      );
    });

    test('the database step wipes the swap and peg audit and the legacy '
        'sync, and keeps the merchant catalog', () async {
      await db.insertSwap(
        SwapsCompanion.insert(
          sendAsset: 'LBTC',
          receiveAsset: 'USDT',
          sendAmount: BigInt.from(1000),
          receiveAmount: BigInt.from(650),
          walletId: const Value('wallet-A'),
        ),
      );
      await db.insertPeg(
        PegsCompanion.insert(
          orderId: 'peg-1',
          pegIn: true,
          sideswapAddress: 'addr-ss',
          payoutAddress: 'addr-pay',
          amount: 50000,
          walletId: const Value('wallet-A'),
        ),
      );
      await db.insertTransactionsBatch([
        TransactionsCompanion.insert(
          id: 'btc-1',
          assetId: 'btc',
          amount: BigInt.from(50000),
          type: 'receive',
          status: 'confirmed',
          createdAt: DateTime(2026),
          blockchain: 'bitcoin',
        ),
      ]);
      await db.updateSyncMetadata(
        datasource: 'bdk',
        lastSyncTime: DateTime(2026),
        transactionCount: 1,
        syncStatus: 'completed',
      );
      await db
          .into(db.products)
          .insert(ProductsCompanion.insert(name: 'Café', price: 7.5));

      await buildAppDatabaseCleanupHook(ref)();

      expect(await db.getAllSwaps(walletId: 'wallet-A'), isEmpty);
      expect(await db.getAllPegs(walletId: 'wallet-A'), isEmpty);
      expect(await db.getAllTransactions(), isEmpty);
      expect(await db.getAllSyncMetadata(), isEmpty);
      expect(await db.select(db.products).get(), hasLength(1));
    });

    test(
      'the pending swaps step forgets the saved swaps, in memory too',
      () async {
        container
            .read(pendingSwapsProvider.notifier)
            .start(
              fromAsset: Asset.lbtc,
              toAsset: Asset.usdt,
              sentAmount: BigInt.from(1000),
              estimatedReceivedAmount: BigInt.from(650),
            );
        final prefs = container.read(sharedPreferencesProvider);
        expect(prefs.containsKey('pending_swaps_v1'), isTrue);

        await buildPendingSwapsCleanupHook(ref)();

        expect(prefs.containsKey('pending_swaps_v1'), isFalse);
        expect(container.read(pendingSwapsProvider), isEmpty);
      },
    );

    test('the session step reports a session it could not delete', () async {
      when(() => session.deleteSession()).thenReturn(TaskEither.left('locked'));
      when(() => session.resetIdentity()).thenReturn(TaskEither.right(unit));
      await expectLater(buildSessionCleanupHook(ref)(), throwsStateError);

      when(() => session.deleteSession()).thenReturn(TaskEither.right(unit));
      await buildSessionCleanupHook(ref)();
      verify(() => session.resetIdentity()).called(1);
    });

    test('the biometric step turns the biometric unlock off, and reports a '
        'flag it could not save', () async {
      await buildBiometricResetHook(ref)();
      expect(biometrics.saved, [false]);

      biometrics.saveFails = true;
      await expectLater(buildBiometricResetHook(ref)(), throwsStateError);
    });

    test('the analytics step starts a new identity', () async {
      await buildAnalyticsResetHook(ref)();
      expect(sink.resets, 1);
    });

    test('the PIN step ends the unlock session, and reports a PIN it could '
        'not delete', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('lastAuthTime', 1);
      // No secure storage on the test host: the delete fails.
      final pin = buildLegacyCleanupHooks().singleWhere((s) => s.name == 'pin');
      await expectLater(pin(), throwsStateError);
      expect(prefs.containsKey('lastAuthTime'), isFalse);
    });
  });
}
