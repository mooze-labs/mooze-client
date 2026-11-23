import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/domain/repositories/notified_tx_registry.dart';
import 'package:mooze_mobile/domain/repositories/transaction_store.dart';
import 'package:mooze_mobile/features/boot/domain/boot_orchestrator.dart';
import 'package:mooze_mobile/features/sync/domain/sync_orchestrator.dart';
import 'package:mooze_mobile/shared/analytics/analytics.dart';
import 'package:mooze_mobile/shared/analytics/posthog_sink.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/authentication/providers.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/infra/db/providers.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/authentication/fake_biometrics.dart';
import '../../shared/database_test_helpers.dart';

class _Consent implements ConsentStore {
  bool enabled = true;
  @override
  bool read() => enabled;
  @override
  Future<void> write(bool value) async => enabled = value;
}

class _MockCore extends Mock implements MoozeCore {}

class _MockSession extends Mock implements SessionManagerService {}

class _MockBoot extends Mock implements BootOrchestrator {}

class _MockSync extends Mock implements SyncOrchestrator {}

class _MockTransactions extends Mock implements TransactionStore {}

class _MockNotified extends Mock implements NotifiedTxRegistry {}

/// The native PostHog SDK: it keeps one anonymous id until it is reset.
class _NativeSdk {
  int _generation = 1;
  final calls = <String>[];

  String get distinctId => 'anonymous-$_generation';

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    switch (call.method) {
      case 'reset':
        _generation++;
      case 'distinctId':
        return distinctId;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('posthog_flutter');

  late _NativeSdk sdk;
  late _Consent consent;
  late AnalyticsController analytics;

  setUp(() async {
    sdk = _NativeSdk();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, sdk.handle);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    consent = _Consent();
    analytics = AnalyticsController(
      configured: true,
      store: consent,
      load: (allowed) => PosthogSink.start(
        token: 'phc_test',
        host: 'https://posthog.test',
        environment: 'test',
        version: '1.0.0',
        allowed: allowed,
      ),
    );
    await analytics.start();
  });

  test('turning collection off and on keeps the anonymous identity', () async {
    expect(analytics.enabled, isTrue);
    final before = await Posthog().getDistinctId();

    await analytics.setEnabled(false);
    await analytics.setEnabled(true);

    expect(analytics.enabled, isTrue);
    expect(await Posthog().getDistinctId(), before);
    expect(sdk.calls, isNot(contains('reset')));
    expect(sdk.calls, containsAllInOrder(['setup', 'close', 'setup']));
  });

  test('deleting the wallet keeps the anonymous identity', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = buildInMemoryDatabase();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        bootOrchestratorProvider.overrideWith((_) async => _MockBoot()),
        syncOrchestratorProvider.overrideWith((_) async => _MockSync()),
        transactionStoreProvider.overrideWith((_) async => _MockTransactions()),
        notifiedTxRegistryProvider.overrideWith((_) async => _MockNotified()),
        appDatabaseProvider.overrideWithValue(db),
        sharedPreferencesProvider.overrideWithValue(prefs),
        moozeCoreProvider.overrideWith((_) async => _MockCore()),
        sessionManagerServiceProvider.overrideWithValue(_MockSession()),
        biometricServiceProvider.overrideWithValue(
          FakeBiometrics(faceIdDevice),
        ),
        analyticsProvider.overrideWith((_) => analytics),
      ],
    );
    addTearDown(container.dispose);
    final before = await Posthog().getDistinctId();

    // Every cleanup step the delete runs, as it runs them.
    final delete = await container.read(deleteWalletUseCaseProvider.future);
    final steps = <Future<void> Function()>[
      delete.sessionCleanup!,
      delete.pixCleanup!,
      for (final step in delete.postDeleteHooks) step.call,
    ];
    for (final step in steps) {
      try {
        await step();
      } catch (_) {
        // The steps that need a platform fail here; the others still run.
      }
    }

    expect(await Posthog().getDistinctId(), before);
    expect(sdk.calls, isNot(contains('reset')));
    expect(analytics.enabled, isTrue);
  });
}
