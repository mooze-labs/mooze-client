import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller.dart';
import 'package:mooze_mobile/features/sync/data/sync_supervisor.dart';
import 'package:mooze_mobile/features/sync/domain/sync_orchestrator.dart';
import 'package:mooze_mobile/features/sync/presentation/providers/sync_supervisor_provider.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';

import '../../support/fake_mooze_core.dart';
import 'sync_harness.dart';

final _online = StateProvider<bool>((ref) => true);

/// The app of [h] under Riverpod, as the app wires the supervisor.
ProviderContainer _container(SyncHarness h) => ProviderContainer(
  overrides: [
    appLifecycleControllerProvider.overrideWith((ref) async => h.app),
    syncOrchestratorProvider.overrideWith((ref) async => h.sync),
    secureCredentialStoreProvider.overrideWithValue(h.credentials),
    loggerProvider.overrideWithValue(h.logger),
    clockProvider.overrideWithValue(h.clock),
    isOnlineProvider.overrideWith((ref) => ref.watch(_online)),
  ],
);

/// Walks the lifecycle through [states], as the platform reports them.
void _lifecycle(List<AppLifecycleState> states) {
  for (final state in states) {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('there is one supervisor once the app exists; it reconnects when the '
      'device is back online, and stops in the background', () async {
    _lifecycle(const [AppLifecycleState.resumed]);
    final core = FakeMoozeCore();
    core.fails(#liquidConnect, CoreErrorKind.storage);
    final h = SyncHarness(core: core);
    addTearDown(h.dispose);
    final opened = h.app.start();
    await settle();
    await opened;
    final container = _container(h);
    final sub = container.listen(syncSupervisorProvider, (_, _) {});
    await settle();

    final supervisor = sub.read();
    expect(supervisor, isNotNull);
    expect(supervisor!.isScheduled, isTrue);
    expect(container.read(syncSupervisorProvider), same(supervisor));

    // Offline, then online again: a check at once.
    container.read(_online.notifier).state = false;
    await settle();
    expect(core.count(#liquidConnect), 1);
    container.read(_online.notifier).state = true;
    await settle();
    expect(core.count(#liquidConnect), 2);

    // To the background: no check.
    _lifecycle(const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    expect(supervisor.isScheduled, isFalse);

    // Back. Inactive alone (a Face ID prompt) is not the foreground yet.
    _lifecycle(const [AppLifecycleState.hidden, AppLifecycleState.inactive]);
    await settle();
    expect(core.count(#liquidConnect), 2);
    expect(supervisor.isScheduled, isFalse);
    _lifecycle(const [AppLifecycleState.resumed]);
    await settle();
    expect(core.count(#liquidConnect), 3);
    expect(supervisor.isScheduled, isTrue);

    sub.close();
    container.dispose();
    expect(supervisor.isScheduled, isFalse, reason: 'disposed with the app');
  });

  test('before the app exists there is no supervisor', () {
    final container = ProviderContainer(
      overrides: [
        appLifecycleControllerProvider.overrideWith(
          (ref) => Completer<AppLifecycleController>().future,
        ),
        syncOrchestratorProvider.overrideWith(
          (ref) => Completer<SyncOrchestrator>().future,
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(syncSupervisorProvider), isNull);
  });

  test('the wait between checks starts at a minute and stops at 5 min', () {
    expect(SyncSupervisor.defaultInterval, const Duration(minutes: 1));
    expect(SyncSupervisor.defaultMaxInterval, const Duration(minutes: 5));
  });
}
