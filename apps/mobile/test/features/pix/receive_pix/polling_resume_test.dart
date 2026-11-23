import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/data/repositories/core_pix_repository.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_status_listener.dart';
import 'package:mooze_mobile/shared/analytics/product_flows.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';

import '../../../support/fake_mooze_core.dart';

/// A new run of the app. The core polls nothing until it resumes: its store
/// holds one deposit that waits for the server, and the server now says
/// it was paid.
FakeMoozeCore _restartedCore() => FakeMoozeCore()
  ..returns<int>(#pixResumePolls, 1)
  ..returns<List<PixStatusEventDto>>(#pixPollTick, [
    PixStatusEventDto(
      depositId: 'dep-1',
      status: DepositStatusDto.depixSent,
      blockchainTxid: 'tx-1',
      assetAmount: BigInt.from(4800),
    ),
  ], once: true)
  ..returns<List<PixStatusEventDto>>(#pixPollTick, const [])
  ..returns<int>(#pixActivePolls, 1)
  ..returns<PixDepositDto?>(#pixGetDeposit, null)
  ..answer<void>(#pixCancelPolls, (_) {});

void main() {
  late FakeMoozeCore core;
  late StreamController<AppState> appState;
  late ProviderContainer container;
  late List<CorePixRepository> repositories;
  late List<PixStatusEvent> events;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> mount(WidgetTester tester) async {
    core = _restartedCore();
    appState = StreamController<AppState>.broadcast();
    repositories = [];
    events = [];
    container = ProviderContainer(
      overrides: [
        pixRepositoryProvider.overrideWith((ref) {
          // The poll timer never fires in these tests: every tick seen is
          // the one a resume runs at once.
          final repository = CorePixRepository(
            core: Future.value(core),
            pollInterval: const Duration(hours: 1),
          );
          ref.onDispose(repository.dispose);
          repository.statusUpdates.listen(events.add);
          repositories.add(repository);
          return repository;
        }),
        appStateProvider.overrideWith((ref) => appState.stream),
        pixAnalyticsProvider.overrideWithValue(
          PixStatusTracker(allowed: () => false, track: (_) {}),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PixStatusListener(child: SizedBox()),
      ),
    );
    await settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await appState.close();
    // The listener reads a paid deposit after a short delay.
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> phase(WidgetTester tester, AppPhase phase) async {
    appState.add(AppState(phase: phase));
    await settle(tester);
  }

  Future<void> lifecycle(
    WidgetTester tester,
    List<AppLifecycleState> states,
  ) async {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
  }

  testWidgets('a restart with a deposit waiting for the server polls it '
      'again once the wallet is ready', (tester) async {
    await mount(tester);
    await phase(tester, AppPhase.booting);
    expect(core.count(#pixResumePolls), 0, reason: 'the wallet is not open');

    await phase(tester, AppPhase.ready);

    expect(core.count(#pixResumePolls), 1);
    expect(core.count(#pixPollTick), 1, reason: 'checked now, not later');
    expect(events.single.depositId, 'dep-1');
    expect(events.single.status, DepositStatus.depixSent);
    expect(repositories.single.isPolling, isTrue);

    await unmount(tester);
  });

  testWidgets('coming back from the background checks the deposits again', (
    tester,
  ) async {
    await mount(tester);
    await phase(tester, AppPhase.ready);
    expect(core.count(#pixResumePolls), 1);

    // A Face ID prompt or a system sheet never leaves the app.
    await lifecycle(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(core.count(#pixResumePolls), 1);

    // The payer went to the bank app and came back.
    await lifecycle(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    expect(core.count(#pixResumePolls), 1);
    await lifecycle(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(core.count(#pixResumePolls), 2);
    expect(core.count(#pixPollTick), 2);

    await unmount(tester);
  });

  testWidgets('nothing resumes while the wallet is not ready', (tester) async {
    await mount(tester);
    await lifecycle(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(core.count(#pixResumePolls), 0);

    // A wallet reset: the app is set up again, then ready again.
    await phase(tester, AppPhase.ready);
    await phase(tester, AppPhase.uninitialized);
    await phase(tester, AppPhase.ready);
    expect(core.count(#pixResumePolls), 2);

    await unmount(tester);
  });

  testWidgets('a new repository polls the waiting deposits again', (
    tester,
  ) async {
    await mount(tester);
    await phase(tester, AppPhase.ready);
    expect(core.count(#pixResumePolls), 1);

    // A wallet import replaces the repository; its polls start empty.
    container.invalidate(pixRepositoryProvider);
    await settle(tester);

    expect(repositories, hasLength(2));
    expect(core.count(#pixResumePolls), 2);
    expect(repositories.last.isPolling, isTrue);

    await unmount(tester);
  });
}
